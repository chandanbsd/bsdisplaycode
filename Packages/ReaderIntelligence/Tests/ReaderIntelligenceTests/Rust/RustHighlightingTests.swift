import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("RustHighlighting")
struct RustHighlightingTests {
    private func roles(_ source: String) -> [String] {
        let text = source as NSString
        return RustLanguageProvider().highlight(source).map {
            "\(text.substring(with: NSRange(location: $0.offset, length: $0.length))):\($0.role.rawValue)\($0.isLink ? "*" : "")"
        }
    }

    @Test("Colors declarations, types, calls, macros and attributes by their role")
    func roles() {
        let spans = roles("""
        #[tokio::main]
        async fn main() -> Result<(), Error> {
            let limit: usize = 10;
            println!("{}", Order::new(limit).total);
            if limit > MAX { return Ok(()) }
        }
        """)
        for expected in [
            "#:directive", "tokio:directive*", "main:directive*", "async:keyword", "fn:keyword", "main:method*",
            "Result:type*", "Error:type*", "let:keyword", "limit:identifier*", "usize:type", "10:number",
            "println:method*", "Order:type*", "new:method*", "total:identifier*", "if:controlKeyword",
            "MAX:identifier*", "return:controlKeyword", "Ok:type*",
        ] {
            #expect(spans.contains(expected), "\(expected) in \(spans)")
        }
    }

    @Test("Tells lifetimes from characters and reads every kind of literal", arguments: [
        ("&'a str", ["'a:type", "str:type"]),
        ("'x' '\\n' b'z' '\u{1F600}'", ["'x':string", "'\\n':string", "b'z':string", "'\u{1F600}':string"]),
        ("r\"a\\\" 1", ["r\"a\\\":string", "1:number"]),
        ("r#\"a \"b\" c\"# x", ["r#\"a \"b\" c\"#:string", "x:identifier*"]),
        ("br##\"q\"# \"## 2", ["br##\"q\"# \"##:string", "2:number"]),
        ("c\"text\" 1_000u32 0xFFu8 1.5e-3 2.max(3)", ["c\"text\":string", "1_000u32:number", "0xFFu8:number", "1.5e-3:number", "2:number", "max:method*", "3:number"]),
        ("pair.0.1", ["pair:identifier*", "0:number", "1:number"]),
        ("0..10", ["0:number", "10:number"]),
        ("/* a /* b */ c */ r#type", ["/* a /* b */ c */:comment", "r#type:identifier*"]),
    ])
    func literals(source: String, expected: [String]) {
        #expect(roles(source) == expected)
    }

    @Test("Every truncation of a file is colored in order and inside the text")
    func truncations() {
        let source = """
        #![allow(dead_code)]
        /// Doc
        pub struct Page<'a, T: Clone> { items: &'a [T], raw: r#"x"# }
        impl<'a, T> Page<'a, T> where T: Clone { fn f(&self) -> Option<&T> { self.items.iter().map(|x| x).next() } }
        """
        let units = Array(source.utf16)
        for length in 0...units.count {
            let text = String(decoding: units[..<length], as: UTF16.self)
            let spans = RustLanguageProvider().highlight(text)
            var end = 0
            for span in spans {
                #expect(span.offset >= end)
                end = span.offset + span.length
            }
            #expect(end <= length)
            _ = RustLanguageProvider().index(source: text, path: "a.rs", contentHash: "")
        }
    }
}
