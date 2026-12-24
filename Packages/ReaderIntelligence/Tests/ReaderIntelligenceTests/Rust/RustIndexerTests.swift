import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("RustIndexer")
struct RustIndexerTests {
    private func index(_ source: String) -> FileIndexSnapshot {
        RustLanguageProvider().index(source: source, path: "src/lib.rs", contentHash: "h")
    }

    private func outline(_ source: String) -> [String] {
        index(source).declarations.map { "\($0.kind.rawValue) \($0.qualifiedName)" }
    }

    @Test("Declares every kind of item, with members under their type")
    func declarations() {
        #expect(outline("""
        pub mod api;
        mod tests { fn check() {} }
        pub struct Order<T> { pub id: u64, items: Vec<T> }
        struct Meters(f64);
        enum Event { Created(Order), Closed { at: u64 }, Empty }
        union Bits { a: u32 }
        pub trait Store: Send { type Key; const LIMIT: usize = 5; fn load(&self) -> u8; }
        impl<T> Store for Order<T> { type Key = u64; fn load(&self) -> u8 { 0 } }
        type Orders = Vec<Order>;
        const MAX: usize = 3;
        static mut COUNT: u32 = 0;
        async unsafe fn run<F: Fn(u8) -> u8>(f: F) where F: Send { fn inner() {} }
        macro_rules! order { ($x:ident) => { fn ignored() {} } }
        extern "C" { fn puts(s: *const u8) -> i32; }
        """) == [
            "module api", "module tests", "function tests::check", "struct Order", "property Order::id",
            "property Order::items", "struct Meters", "enum Event", "enumCase Event::Created", "enumCase Event::Closed",
            "property Event::Closed::at", "enumCase Event::Empty", "struct Bits", "property Bits::a", "protocol Store",
            "typeAlias Store::Key", "property Store::LIMIT", "method Store::load", "extension Order",
            "typeAlias Order::Key", "method Order::load", "typeAlias Orders", "variable MAX", "variable COUNT",
            "function run", "function run::inner", "macro order", "function puts",
        ])
    }

    @Test("Keeps documentation, signatures, attributes and derives")
    func documentation() {
        let file = index("""
        /// An order.
        ///
        ///     code
        #[derive(Debug, serde::Serialize)]
        #[doc = "More."]
        pub struct Order;

        /**
         * Makes one.
         */
        #[inline]
        pub(crate) fn make(
            id: u64,
        ) -> Order { Order }
        """)
        let order = file.declarations[0]
        #expect(order.documentation == "An order.\n\n    code\nMore.")
        #expect(order.conformances == ["Debug", "serde::Serialize"])
        let make = file.declarations[1]
        #expect(make.documentation == "Makes one.")
        #expect(make.signature == "fn make( id: u64, ) -> Order")
        #expect(make.modifiers == ["#[inline]", "pub"])
    }

    @Test("Lists each impl block by what it implements")
    func listTitles() {
        let titles = index("struct A; impl A {} impl<T> From<T> for A where T: Copy {} fn f() {}").declarations.map(\.listTitle)
        #expect(titles == ["A", "impl A", "impl<T> From<T> for A where T: Copy", "f"])
    }

    @Test("Items inside item macros and conditional blocks are declared")
    func macros() {
        #expect(outline("""
        lazy_static! { static ref CACHE: Mutex<Vec<u8>> = Mutex::new(vec![]); }
        cfg_if::cfg_if! { if #[cfg(unix)] { fn open() {} } else { fn open() {} } }
        #[cfg(windows)] fn close() {}
        #[cfg(unix)] fn close() {}
        #[proc_macro_derive(Row, attributes(row))] pub fn derive_row(input: TokenStream) -> TokenStream { input }
        """) == [
            "variable CACHE", "function open", "function open", "function close", "function close", "macro Row",
            "function derive_row",
        ])
    }

    @Test("Records imports by path, with groups, aliases, globs and self")
    func imports() {
        let uses = index("use a::{self, b::{C as D, *}}; pub use ::serde::Serialize; use super::x as _; extern crate log as logger;")
            .rust!.uses.map { "\($0.path.joined(separator: "::")) as \($0.name ?? "*")\($0.isPublic ? " pub" : "")" }
        #expect(uses == ["a as a", "a::b::C as D", "a::b as *", "::serde::Serialize as Serialize pub", "super::x as _", "::log as logger"])
        #expect(index("use a::b; use ::serde::X; use crate::c; use super::d;").imports == ["a", "serde"])
    }

    @Test("Reads calls and attributes for framework rules")
    func callSites() {
        let sites = index("""
        fn app() {
            Router::new().route("/orders", get(list).post(orders::create)).route("/x", get(|| async {}));
            web::resource("/items").route(web::get().to(items)).route(web::post().to(add));
        }
        #[get("/orders/{id}", name = "order")]
        async fn order() {}
        struct Row { #[serde(with = "stamps", default)] at: u64 }
        """).rust!.callSites
        func describe(_ site: CallSite) -> String {
            let arguments = site.arguments.map { "\($0.index)\($0.label.map { ":\($0)" } ?? "")=\($0.value)\($0.wrappers.isEmpty ? "" : "@\($0.wrappers.joined(separator: "."))")" }
            return "\(site.callee)(\(arguments.joined(separator: " ")))\(site.decorates.map { " on \($0)" } ?? "")\(site.chainedOn == nil ? "" : " chained")"
        }
        #expect(sites.map(describe) == [
            "route(0=/orders 1=list@get 1=orders::create@get.post)", "route(0=/x) chained", "web::resource(0=/items)",
            "route(0=items@get.to) chained", "route(0=add@post.to) chained",
            "get(0=/orders/{id} 1:name=order) on order", "serde(0:with=stamps) on Row::at",
        ])
    }

    @Test("Malformed source still gives what can be read")
    func malformed() {
        #expect(outline("fn a( { struct B { x: } fn c() {} } }}} fn d() {}").contains("function d"))
        #expect(outline("impl for { fn x() {} } enum E { A( } struct S;").contains("enum E"))
    }

    @Test("A macro can list functions with commas between them")
    func commaSeparatedFunctions() {
        #expect(outline("""
        RIDL! {interface IUnknown(IUnknownVtbl) {
            fn QueryInterface(riid: REFIID,) -> Result<HRESULT, Error>,
            fn AddRef() -> ULONG,
            fn Release() -> ULONG,
        }}
        fn after<A, B>() -> Map<A, B> where A: Copy, B: Copy { Map }
        """) == ["function QueryInterface", "function AddRef", "function Release", "function after"])
    }

    /// Far deeper than the stack is, so a reader that calls itself for each level has to stop by itself.
    @Test("What is nested without end is left out, and the rest of the file is read", arguments: [
        ("type T = ", "(", "u8", ",)", ";"), ("type T = ", "Vec<", "u8", ">", ";"), ("type T = ", "[", "u8", "; 1]", ";"),
        ("type T = ", "fn(", "u8", ")", ";"), ("type T = ", "fn() -> ", "u8", "", ";"),
        ("const A: u8 = ", "(", "1", ")", ";"), ("const A: u8 = ", "f(", "1", ")", ";"), ("const A: u8 = ", "[", "1", "]", ";"),
        ("const A: u8 = ", "|a| ", "1", "", ";"), ("const A: u8 = ", "S { a: ", "1", " }", ";"),
        ("const A: u8 = ", "m!(", "1", ")", ";"), ("const A: u8 = ", "x[", "1", "]", ";"),
        ("const A: u8 = ", "<A as ", "B", ">::C", ";"), ("fn f() { ", "{ ", "1", " }", " }"),
        ("fn f() { ", "if a { ", "1", " }", " }"), ("fn f() { ", "if a { } else ", "{ }", "", " }"),
        ("fn f() { ", "match a { b => ", "1", " }", " }"), ("fn f() { let ", "(", "a", ")", " = b; }"),
        ("fn f() { let ", "Some(", "a", ")", " = b; }"), ("fn f() { r(\"/\", ", "get(", "a", ")", "); }"),
        ("", "mod a { ", "", " }", ""), ("use ", "a::{", "b", "}", ";"), ("#[", "unsafe(", "a", ")", "] struct S;"),
    ])
    func endlessNesting(start: String, open: String, core: String, close: String, end: String) {
        let depth = 2_000
        let nested = String(repeating: open, count: depth) + core + String(repeating: close, count: depth)
        #expect(outline("\(start)\(nested)\(end)\nfn after() {}").last == "function after")
    }

    @Test("Facts survive being saved")
    func coding() throws {
        let file = index("struct A<T>(T); impl<T> A<T> { fn b(&self, c: Vec<T>) -> T { let d = c.first(); d } } use x::y;")
        let restored = try JSONDecoder().decode(FileIndexSnapshot.self, from: JSONEncoder().encode(file))
        #expect(restored == file)
    }
}
