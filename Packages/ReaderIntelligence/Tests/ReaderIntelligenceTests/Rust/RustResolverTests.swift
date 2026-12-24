import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("RustResolver")
struct RustResolverTests {
    private static let shop: [String: String] = [
        "Cargo.toml": """
        [package]
        name = "order-shop"
        version = "0.1.0"
        [dependencies]
        serde = "1"
        tracing = { version = "0.1", package = "tracing-core" }
        shared = { path = "crates/shared" }
        """,
        "crates/shared/Cargo.toml": "[package]\nname = \"shared\"\nversion = \"0.1.0\"\n",
        "crates/shared/src/lib.rs": """
        pub mod money;
        pub use money::Money;
        #[macro_export]
        macro_rules! cents { ($x:expr) => { $x }; }
        """,
        "crates/shared/src/money.rs": "pub struct Money { pub cents: u64 }\nimpl Money { pub fn zero() -> Self { Money { cents: 0 } } }\n",
        "src/main.rs": """
        use order_shop::store::Store;
        fn main() { let store = Store::open(); store.find(1); }
        """,
        "src/lib.rs": """
        pub mod model;
        pub mod store;
        mod util;
        pub use crate::model::{Order, Status as State};
        """,
        "src/util.rs": "pub(crate) fn round(x: f64) -> f64 { x }\nfn hidden() {}\n",
        "src/model/mod.rs": """
        use serde::{Deserialize, Serialize};
        use shared::Money;
        #[derive(Serialize, Deserialize, Clone)]
        pub struct Order { pub id: u64, pub total: Money, pub lines: Vec<Line> }
        pub struct Line { pub name: String, pub price: Option<Money> }
        pub enum Status { Open, Closed(Order), Moved { to: Line } }
        impl Order {
            pub const LIMIT: usize = 3;
            pub fn new(id: u64) -> Self { Self { id, total: Money::zero(), lines: Vec::new() } }
            pub fn first(&self) -> Option<&Line> { self.lines.iter().next() }
            pub fn total(&self) -> &Money { &self.total }
        }
        """,
        "src/store.rs": """
        use std::collections::HashMap;
        use std::sync::{Arc, Mutex};
        use super::model::*;
        use crate::util;

        pub trait Load { fn load(&self, id: u64) -> Option<Order>; fn twice(&self) -> u8 { 2 } }

        pub struct Store { orders: HashMap<u64, Order>, cache: Arc<Mutex<Vec<Order>>> }

        impl Store {
            pub fn open() -> Store { todo!() }
            pub fn find(&self, id: u64) -> Option<&Order> {
                let order = self.orders.get(&id)?;
                order.total().cents;
                let limit = Order::LIMIT;
                for line in &order.lines { line.name.len(); }
                if let Some(line) = order.first() { line.price; }
                self.cache.lock().unwrap().iter().map(|cached| cached.id);
                util::round(1.0);
                Some(order)
            }
            fn state(&self, status: Status) {
                match status {
                    Status::Closed(done) => { done.lines; }
                    Status::Moved { to } => { to.name; }
                    Status::Open => {}
                }
            }
        }

        impl Load for Store {
            fn load(&self, id: u64) -> Option<Order> { self.find(id).cloned() }
        }

        pub fn run<L: Load>(loader: L, other: &dyn Load) {
            loader.load(1);
            other.twice();
            let order = loader.load(2).unwrap();
            order.id;
            mystery().id;
            shared::cents!(3);
        }

        #[cfg(test)]
        mod tests {
            use super::*;
            #[test]
            fn finds() { let store = Store::open(); store.twice(); let round = 1; round; }
        }
        """,
    ]

    @Test("Follows names through modules, imports, crates and re-exports", arguments: [
        ("Store", "store::Store", "src/main.rs", "src/store.rs:8"),
        ("store", "::store::Store", "src/main.rs", "src/store.rs:1"),
        ("open", "Store::open", "src/main.rs", "src/store.rs:11"),
        ("find", "store.find", "src/main.rs", "src/store.rs:12"),
        ("model", "mod model", "src/lib.rs", "src/model/mod.rs:1"),
        ("Order", "{Order", "src/lib.rs", "src/model/mod.rs:4"),
        ("Status", "Status as", "src/lib.rs", "src/model/mod.rs:6"),
        ("Money", "shared::Money", "src/model/mod.rs", "crates/shared/src/money.rs:1"),
        ("shared", "use shared", "src/model/mod.rs", "crates/shared/src/lib.rs:1"),
        ("zero", "Money::zero", "src/model/mod.rs", "crates/shared/src/money.rs:2"),
        ("Order", "HashMap<u64, Order>", "src/store.rs", "src/model/mod.rs:4"),
        ("round", "util::round", "src/store.rs", "src/util.rs:1"),
        ("util", "util::round", "src/store.rs", "src/util.rs:1"),
        ("cents", "shared::cents!", "src/store.rs", "crates/shared/src/lib.rs:4"),
        ("Store", "let store = Store::open", "src/store.rs", "src/store.rs:8"),
    ])
    func paths(name: String, snippet: String, path: String, expected: String) async {
        let shop = await SourceFixture(Self.shop)
        #expect(await shop.follow(name, in: snippet, path) == expected)
    }

    @Test("Follows members through the types the code writes down", arguments: [
        ("orders", "self.orders.get", "src/store.rs:8"),
        ("total", "order.total()", "src/model/mod.rs:11"),
        ("cents", "order.total().cents", "crates/shared/src/money.rs:1"),
        ("LIMIT", "Order::LIMIT", "src/model/mod.rs:8"),
        ("lines", "&order.lines", "src/model/mod.rs:4"),
        ("name", "line.name.len", "src/model/mod.rs:5"),
        ("first", "order.first()", "src/model/mod.rs:10"),
        ("price", "line.price", "src/model/mod.rs:5"),
        ("id", "cached.id", "src/model/mod.rs:4"),
        ("lines", "done.lines", "src/model/mod.rs:4"),
        ("name", "to.name", "src/model/mod.rs:5"),
        ("Closed", "Status::Closed(done)", "src/model/mod.rs:6"),
        ("to", "Moved { to }", "src/model/mod.rs:6"),
        ("load", ".load(1)", "src/store.rs:6"),
        ("twice", "other.twice()", "src/store.rs:6"),
        ("id", "order.id", "src/model/mod.rs:4"),
        ("twice", "store.twice()", "src/store.rs:6"),
        ("find", "self.find(id)", "src/store.rs:12"),
        ("order", "Some(order)", "src/store.rs:13"),
        ("round", "round;", "src/store.rs:48"),
    ])
    func members(name: String, snippet: String, expected: String) async {
        let shop = await SourceFixture(Self.shop)
        let destination = await shop.follow(name, in: snippet, "src/store.rs")
        #expect(destination == expected)
    }

    @Test("Names the crate and path of what is outside the workspace", arguments: [
        ("Serialize", "Serialize};", "src/model/mod.rs", "external serde::Serialize"),
        ("Clone", "Clone)]", "src/model/mod.rs", "external std::clone::Clone"),
        ("Vec", "Vec<Line>", "src/model/mod.rs", "external std::vec::Vec"),
        ("new", "Vec::new", "src/model/mod.rs", "external std::vec::Vec::new"),
        ("HashMap", "orders: HashMap", "src/store.rs", "external std::collections::HashMap"),
        ("get", "orders.get(&id)", "src/store.rs", "external std::collections::HashMap::get"),
        ("len", "name.len()", "src/store.rs", "external std::string::String::len"),
        ("iter", "unwrap().iter()", "src/store.rs", "external std::vec::Vec::iter"),
        ("todo", "todo!()", "src/store.rs", "external std::todo"),
        ("Some", "Some(order)", "src/store.rs", "external std::option::Option::Some"),
    ])
    func external(name: String, snippet: String, path: String, expected: String) async {
        let shop = await SourceFixture(Self.shop)
        #expect(await shop.follow(name, in: snippet, path) == expected)
    }

    @Test("Offers candidates when a type is unknown, and never picks one")
    func candidates() async {
        let shop = await SourceFixture(Self.shop)
        #expect(await shop.follow("id", in: "mystery().id", "src/store.rs") == "candidates src/model/mod.rs:4")
        #expect(await shop.follow("mystery", in: "mystery()", "src/store.rs") == "unresolved")
    }

    @Test("Keeps every branch of conditional compilation")
    func conditional() async {
        let fixture = await SourceFixture(["src/lib.rs": """
        #[cfg(unix)] fn open() {}
        #[cfg(windows)] fn open() {}
        fn run() { open(); }
        """])
        #expect(await fixture.follow("open", in: "open();", "src/lib.rs") == "candidates src/lib.rs:1 src/lib.rs:2")
    }

    @Test("Substitutes type arguments, and follows aliases, Deref, bounds and extension traits")
    func generics() async {
        let fixture = await SourceFixture(["src/lib.rs": """
        use std::ops::Deref;
        struct Item { size: u8 }
        struct Page<T> { rows: Vec<T>, next: Option<Box<Page<T>>> }
        impl<R> Page<R> { fn head(&self) -> &R { &self.rows[0] } }
        type Items = Page<Item>;
        struct Guard { page: Items }
        impl Deref for Guard { type Target = Items; fn deref(&self) -> &Items { &self.page } }
        trait Twice { fn twice(&self) -> Item; }
        impl Twice for str { fn twice(&self) -> Item { Item { size: 1 } } }
        trait Named { fn name(&self); }
        impl<T> Named for T { fn name(&self) {} }
        fn run(page: Page<Item>, items: &Items, guard: Guard, any: impl Iterator<Item = Item>) {
            page.head().size;
            items.rows[1].size;
            guard.head();
            page.next.unwrap().head();
            for item in any { item.size; }
            "a".twice().size;
            page.name();
            let (first, second) = pair(); second.size;
            <Item as Named>::name(&first);
            let sized = |item: &Item| item.size;
        }
        fn pair() -> (u8, Item) { todo!() }
        """])
        for (name, snippet, line) in [
            ("size", "head().size", 2), ("size", "rows[1].size", 2), ("head", "guard.head", 4), ("head", "unwrap().head", 4),
            ("size", "item.size; }", 2), ("twice", "\"a\".twice", 8), ("size", "twice().size", 2), ("name", "page.name", 10),
            ("size", "second.size", 2), ("name", "Named>::name", 10), ("size", "| item.size", 2),
        ] {
            #expect(await fixture.follow(name, in: snippet, "src/lib.rs") == "src/lib.rs:\(line)", "\(snippet)")
        }
    }

    @Test("Finds references, implementations, callers and callees")
    func hierarchies() async throws {
        let shop = await SourceFixture(Self.shop)
        let load = try #require(await shop.declaration("Load", "src/store.rs", kind: .protocol))
        let store = try #require(await shop.declaration("Store", "src/store.rs", kind: .struct))
        #expect(await shop.index.typeHierarchy(for: load).subtypes.map(\.line) == [31])
        #expect(await shop.index.typeHierarchy(for: store).supertypes.map(\.title) == ["Load"])

        let find = try #require(await shop.declaration("Store::find", "src/store.rs"))
        let calls = await shop.index.callHierarchy(for: find)
        #expect(calls.callers.map(\.title) == ["main", "Store::load"])
        #expect(calls.callees.map(\.title) == ["total", "first", "round"])
        #expect(await shop.index.references(to: find).map { "\($0.filePath):\($0.line)" } == ["src/main.rs:2", "src/store.rs:32"])
    }

    @Test("Finds modules by path attributes, nested folders and inline modules, without a manifest too")
    func modules() async {
        let fixture = await SourceFixture([
            "main.rs": "mod a;\n#[path = \"other/file.rs\"] mod b;\nmod c { pub mod d; }\nfn f() { a::inner::go(); b::go(); c::d::go(); }\n",
            "a.rs": "pub mod inner;\n", "a/inner.rs": "pub fn go() { super::super::f(); crate::b::go(); }\n",
            "other/file.rs": "pub fn go() {}\n", "c/d.rs": "\npub fn go() {}\n", "orphan.rs": "fn alone() { alone(); }\n",
        ])
        #expect(await fixture.follow("go", in: "inner::go", "main.rs") == "a/inner.rs:1")
        #expect(await fixture.follow("go", in: "b::go", "main.rs") == "other/file.rs:1")
        #expect(await fixture.follow("go", in: "d::go", "main.rs") == "c/d.rs:2")
        #expect(await fixture.follow("f", in: "super::f", "a/inner.rs") == "main.rs:4")
        #expect(await fixture.follow("alone", in: "alone();", "orphan.rs") == "orphan.rs:1")
    }

    @Test("A macro without parameters gives its items to the module that calls it")
    func parameterlessMacros() async throws {
        let fixture = await SourceFixture([
            "src/lib.rs": "#[macro_use]\nmod root;\nroot!();\nmake!(get);\nfn f(o: Order) { ser::go(); o.id; get(); }\n",
            "src/root.rs": "macro_rules! root {\n    () => {\n        pub mod ser;\n        pub use ser::Order;\n        fn local() { f(); }\n    };\n}\n",
            "src/ser.rs": "pub fn go() {}\npub struct Order { id: u8 }\n",
        ])
        #expect(await fixture.follow("go", in: "ser::go", "src/lib.rs") == "src/ser.rs:1")
        #expect(await fixture.follow("id", in: "o.id", "src/lib.rs") == "src/ser.rs:2")
        #expect(await fixture.follow("f", in: "f();", "src/root.rs") == "src/lib.rs:5")
        let get = try #require(await fixture.index.resolveReference(at: fixture.offset(of: "get", in: "get();", "src/lib.rs"), in: "src/lib.rs"))
        guard case .unresolved(let reason) = get.outcome else { Issue.record("\(get)"); return }
        #expect(reason.contains("macro"))
    }

    @Test("Imports that name each other end")
    func cycles() async {
        let fixture = await SourceFixture([
            "src/lib.rs": "pub mod a;\npub mod b;\nuse a::*;\nfn f() { ghost(); Ghost::x(); }\n",
            "src/a.rs": "pub use crate::b::*;\npub use crate::b::Ghost;\n",
            "src/b.rs": "pub use crate::a::*;\npub use crate::a::Ghost;\npub struct S(S);\ntype T = T;\nfn g(t: T, s: S) { t.x; s.0.0.y; }\n",
        ])
        #expect(await fixture.follow("ghost", in: "ghost()", "src/lib.rs") == "unresolved")
        #expect(await fixture.follow("Ghost", in: "Ghost::x", "src/lib.rs") == "unresolved")
        #expect(await fixture.follow("x", in: "t.x", "src/b.rs") == "unresolved")
    }

    @Test("Many modules and traits that all name each other are searched in bounded time", .timeLimit(.minutes(1)))
    func denseCycles() async {
        let names = (0..<14).map { "m\($0)" }
        var files = ["src/lib.rs": names.map { "pub mod \($0);" }.joined() + "\nfn f(x: m0::T0) { ghost(); x.ghost(); }\n"]
        for name in names {
            let globs = names.filter { $0 != name }.map { "pub use crate::\($0)::*;" }.joined()
            let traits = name.dropFirst()
            files["src/\(name).rs"] = globs + "\npub trait T\(traits): \(names.map { "T\($0.dropFirst())" }.joined(separator: " + ")) {}\n"
        }
        let fixture = await SourceFixture(files)
        let started = Date()
        #expect(await fixture.follow("ghost", in: "ghost();", "src/lib.rs") == "unresolved")
        #expect(await fixture.follow("ghost", in: "x.ghost();", "src/lib.rs") == "unresolved")
        #expect(Date().timeIntervalSince(started) < 5)
    }
}
