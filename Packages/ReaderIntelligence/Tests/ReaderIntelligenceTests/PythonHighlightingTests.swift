import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("PythonHighlighting")
struct PythonHighlightingTests {
    private let provider = PythonLanguageProvider()

    private func kinds(of snippet: String, in source: String, spans: [SourceHighlightSpan]) -> [String] {
        let range = (source as NSString).range(of: snippet)
        return spans.filter { $0.offset == range.location && $0.length == range.length }.map(\.kind)
    }

    @Test("Registers Python files and finds them by extension in Files and Git workspaces")
    func registersPython() {
        let registry = LanguageRegistry.builtIn
        #expect(registry.descriptor(forPath: "app/main.py")?.id == .python)
        #expect(registry.descriptor(forPath: "stubs/os.pyi")?.id == .python)
        #expect(registry.shouldExport(relativePath: "pkg/__init__.py"))
        #expect(registry.provider(for: .python) != nil)
    }

    @Test("Highlights keywords, control keywords, types, methods, strings, numbers, comments and decorators")
    func highlightsCoreConstructs() {
        let source = """
        import os

        # Greets people.
        @register
        class Greeter(Base):
            count = 42

            def message(self, name: str) -> str:
                return "hello"
        """
        let spans = provider.highlight(source: source, path: "greeter.py")
        #expect(kinds(of: "import", in: source, spans: spans) == ["keyword"])
        #expect(kinds(of: "# Greets people.", in: source, spans: spans) == ["comment"])
        #expect(kinds(of: "register", in: source, spans: spans) == ["directive"])
        #expect(kinds(of: "class", in: source, spans: spans) == ["keyword"])
        #expect(kinds(of: "Greeter", in: source, spans: spans) == ["type"])
        #expect(kinds(of: "42", in: source, spans: spans) == ["number"])
        #expect(kinds(of: "message", in: source, spans: spans) == ["method"])
        #expect(kinds(of: "return", in: source, spans: spans) == ["controlKeyword"])
        #expect(kinds(of: "\"hello\"", in: source, spans: spans) == ["string"])
        #expect(kinds(of: "self", in: source, spans: spans) == ["keyword"])
    }

    @Test("Colors a dotted decorator name and leaves its arguments alone")
    func dottedDecorator() {
        let source = "@app.route(\"/orders\", methods=[\"GET\"])\ndef orders():\n    pass\n"
        let spans = provider.highlight(source: source)
        #expect(kinds(of: "app", in: source, spans: spans) == ["directive"])
        #expect(kinds(of: "route", in: source, spans: spans) == ["directive"])
        #expect(kinds(of: "methods", in: source, spans: spans) == ["identifier"])
    }

    @Test("Reads triple-quoted, raw and prefixed strings as single strings")
    func strings() {
        let source = "a = '''one\n\"two\" 'three'\n'''\nb = r\"C:\\path\\\" \nc = rb'\\d+' + b\"x\" + u'y'\n"
        let tokens = PythonLexer.tokenize(source).filter { $0.kind == .string }
        #expect(tokens.count == 5)
        #expect(tokens[0].text.hasPrefix("'''") && tokens[0].text.hasSuffix("'''"))
        #expect(tokens[1].text.hasPrefix("r\"") )
        #expect(tokens[2].text == "rb'\\d+'")
    }

    @Test("Lexes f-strings with nested quotes, format specs, conversions and nested fields")
    func fStrings() {
        let source = #"""
        msg = f"{user["name"]!r:>{width}} owes {total:,.2f} and {{literal}} {x=}"
        """#
        let tokens = PythonLexer.tokenize(source)
        let names = tokens.filter { $0.kind == .identifier }.map(\.text)
        #expect(names.contains("user"))
        #expect(names.contains("width"))
        #expect(names.contains("total"))
        #expect(names.contains("x"))
        #expect(!names.contains("literal"))
        #expect(!names.contains("owes"))
        // The line is one logical line.
        #expect(tokens.filter { $0.kind == .newline }.isEmpty)
        #expect(tokens.filter { $0.isInterpolated }.allSatisfy { $0.kind == .string })
        #expect(tokens.filter(\.isLineStart).count == 1)
    }

    @Test("Highlights expressions inside f-string fields as code")
    func fStringExpressionsAreCode() {
        let source = "s = f\"total {price * 2} done\"\n"
        let spans = provider.highlight(source: source)
        #expect(kinds(of: "price", in: source, spans: spans) == ["identifier"])
        #expect(kinds(of: "2", in: source, spans: spans) == ["number"])
    }

    @Test("Recovers from unterminated and malformed f-strings without swallowing later lines")
    func malformedFStrings() {
        let source = "a = f\"{oops\nb = 1\nc = f'{x!'\nd = 2\n"
        let tokens = PythonLexer.tokenize(source)
        let names = tokens.filter { $0.kind == .identifier }.map(\.text)
        #expect(names.contains("b"))
        #expect(names.contains("c"))
        #expect(names.contains("d"))
    }

    @Test("Handles t-strings, walrus, matrix multiply, ellipsis and complex numbers")
    func modernSyntax() {
        let source = "t = t\"hi {name}\"\nif (n := len(a)) > 1: x = a @ b ; y = ...; z = 3j + 0x_ff + 1_000.5e-3\n"
        let tokens = PythonLexer.tokenize(source)
        #expect(tokens.contains { $0.text == ":=" })
        #expect(tokens.contains { $0.text == "@" })
        #expect(tokens.contains { $0.text == "..." })
        #expect(tokens.contains { $0.kind == .number && $0.text == "3j" })
        #expect(tokens.contains { $0.kind == .number && $0.text == "1_000.5e-3" })
        #expect(tokens.contains { $0.kind == .identifier && $0.text == "name" })
    }

    @Test("Treats match, case and type as keywords only where the line shape says so")
    func softKeywords() {
        let source = """
        match command:
            case "go":
                pass
        match = re.match(p, s)
        type Alias = int
        type = 3
        case.x = 1
        """
        let tokens = PythonLexer.tokenize(source)
        func firstKind(_ text: String, line: Int) -> PythonToken.Kind? {
            tokens.first { $0.text == text && $0.line == line }?.kind
        }
        #expect(firstKind("match", line: 1) == .controlKeyword)
        #expect(firstKind("case", line: 2) == .controlKeyword)
        #expect(firstKind("match", line: 4) == .identifier)
        #expect(firstKind("type", line: 5) == .keyword)
        #expect(firstKind("type", line: 6) == .identifier)
        #expect(firstKind("case", line: 7) == .identifier)
    }

    @Test("Reports one logical line and indentation across brackets, backslashes and comments")
    func logicalLines() {
        let source = """
        def f(a,
              b):  # trailing
            total = a + \\
                b
            # only a comment

            return total
        """
        let tokens = PythonLexer.tokenize(source)
        let starts = tokens.filter(\.isLineStart)
        #expect(starts.map(\.text) == ["def", "total", "return"])
        #expect(starts.map(\.indent) == [0, 4, 4])
        #expect(tokens.filter { $0.kind == .newline }.count == 2)
    }

    @Test("Counts tabs as advancing to the next multiple of eight")
    func tabIndent() {
        let tokens = PythonLexer.tokenize("if x:\n\ty = 1\n  \tz = 2\n").filter(\.isLineStart)
        #expect(tokens.map(\.indent) == [0, 8, 8])
    }

    @Test("Handles CRLF line endings and form feeds")
    func crlf() {
        let tokens = PythonLexer.tokenize("a = 1\r\nb = 2\r\n").filter(\.isLineStart)
        #expect(tokens.map(\.text) == ["a", "b"])
        #expect(tokens.map(\.line) == [1, 2])
    }

    @Test("Reports UTF-16 offsets for non-ASCII source")
    func utf16Offsets() {
        let source = "名前 = \"😀\"\nvalue = 1\n"
        let spans = provider.highlight(source: source)
        let ns = source as NSString
        let range = ns.range(of: "value")
        #expect(spans.contains { $0.offset == range.location && $0.length == range.length })
        let emoji = ns.range(of: "\"😀\"")
        #expect(spans.contains { $0.offset == emoji.location && $0.length == emoji.length && $0.kind == "string" })
    }

    @Test("Tokenizes every truncation of a realistic file without crashing and keeps tokens in order")
    func truncationSweep() {
        let source = #"""
        from __future__ import annotations
        import os, sys as system
        @decorator(arg="x")
        class A(B, metaclass=M):
            """Doc "quoted" """
            x: int = 3
            async def run(self, *args, **kw) -> "A":
                async with ctx() as c, other() as d:
                    print(f"{self.x!r:>{10}} {kw['a']}", end='')
                    match args:
                        case [1, *rest] if rest: return rest
                lam = lambda q, r=1: (q, r)
        """#
        let utf16 = Array(source.utf16)
        for cut in 0...utf16.count {
            let piece = String(decoding: utf16[0..<cut], as: UTF16.self)
            let tokens = PythonLexer.tokenize(piece)
            var previousEnd = 0
            for token in tokens {
                #expect(token.offset >= previousEnd)
                #expect(token.offset + token.length <= cut)
                previousEnd = token.offset + token.length
            }
            _ = provider.highlight(source: piece)
        }
    }

    @Test("Never produces overlapping highlight spans")
    func noOverlap() {
        let source = "x = f\"{a}{b!r}\" + 'c' # tail\n"
        let spans = provider.highlight(source: source).sorted { $0.offset < $1.offset }
        for (a, b) in zip(spans, spans.dropFirst()) {
            #expect(a.offset + a.length <= b.offset)
        }
    }
}
