import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("SwiftHighlighting")
struct SwiftHighlightingTests {
    private let provider = SwiftLanguageProvider()

    @Test("Highlights keywords, control keywords, types, methods, strings, numbers, comments, and directives")
    func highlightsCoreConstructs() {
        let source = """
        #if os(iOS)
        import SwiftUI

        /// Renders a greeting.
        @MainActor
        struct GreetingView: View {
            let count = 42
            func message() -> String {
                return "hello \\(count)"
            }
        }
        #endif
        """
        let spans = provider.highlight(source: source, path: "GreetingView.swift")
        let ns = source as NSString

        func kinds(for snippet: String) -> [String] {
            let range = ns.range(of: snippet)
            return spans
                .filter { $0.offset == range.location && $0.length == range.length }
                .map(\.kind)
        }

        #expect(kinds(for: "#if") == ["directive"])
        #expect(kinds(for: "/// Renders a greeting.") == ["comment"])
        #expect(kinds(for: "@MainActor") == ["directive"])
        #expect(kinds(for: "struct") == ["keyword"])
        #expect(kinds(for: "GreetingView") == ["type"])
        #expect(kinds(for: "42") == ["number"])
        #expect(kinds(for: "message") == ["method"])
        #expect(kinds(for: "return") == ["controlKeyword"])
        #expect(kinds(for: "count").contains("identifier"))
    }

    @Test("Handles nested block comments without breaking following code")
    func nestedBlockComments() {
        let source = "/* outer /* inner */ still comment */ let value = 1"
        let spans = provider.highlight(source: source)
        #expect(spans.first?.kind == "comment")
        #expect(spans.first?.length == ("/* outer /* inner */ still comment */" as NSString).length)
        #expect(spans.contains { $0.kind == "keyword" })
        #expect(spans.contains { $0.kind == "number" })
    }

    @Test("Handles raw and multiline strings plus macros")
    func rawStringsAndMacros() {
        let source = """
        #Preview {
            let raw = #"quote "inside" raw"#
            let multi = \"\"\"
            line one
            line two
            \"\"\"
        }
        """
        let spans = provider.highlight(source: source)
        #expect(spans.contains { $0.kind == "directive" && $0.link == true })
        #expect(spans.filter { $0.kind == "string" }.count == 2)
    }

    @Test("Produces valid UTF-16 ranges for Unicode source")
    func unicodeOffsets() {
        let source = "let café = \"☕️\" // done\nfunc greet() {}"
        let ns = source as NSString
        let spans = provider.highlight(source: source)
        for span in spans {
            #expect(span.offset >= 0)
            #expect(span.length > 0)
            #expect(span.offset + span.length <= ns.length)
        }
    }

    @Test("Handles multiple, nested, multiline, and raw string interpolations without crashing")
    func stringInterpolations() {
        let source = ##"""
        let multiple = "a \(x) b \(y) c \(z)"
        let nested = "outer \(wrap("inner \(val) done")) end"
        let multi = """
        first \(a)
        second \(b)
        """
        let raw = #"raw \#(p) and \#(q)"#
        let trailing = 123
        """##
        let spans = provider.highlight(source: source)
        #expect(spans.contains { $0.kind == "number" })
        #expect(spans.contains { $0.kind == "string" })
    }
}
