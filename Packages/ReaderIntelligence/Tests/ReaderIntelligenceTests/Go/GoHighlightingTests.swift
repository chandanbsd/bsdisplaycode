import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("GoHighlighting")
struct GoHighlightingTests {
    private func roles(_ source: String) -> [String] {
        let text = source as NSString
        return GoLanguageProvider().highlight(source).map {
            "\(text.substring(with: NSRange(location: $0.offset, length: $0.length))):\($0.role.rawValue)\($0.isLink ? "*" : "")"
        }
    }

    @Test("Colors declarations, types, calls and imports by their role")
    func roles() {
        let spans = roles("""
        package main
        import "net/http"
        //go:build linux
        // Order is one.
        type Order struct { ID int }
        func (o *Order) Total() (int, error) {
            if o == nil { return 0, nil }
            mux.HandleFunc("GET /orders", list)
            return len(o.Items), &Order{}
        }
        """)
        for expected in [
            "package:keyword", "\"net/http\":string*", "//go:build linux:directive", "// Order is one.:comment", "type:keyword",
            "Order:type*", "int:type*", "func:keyword", "Total:method*", "error:type*", "if:controlKeyword", "nil:keyword*",
            "0:number", "HandleFunc:method*", "\"GET /orders\":string*", "Items:identifier*", "len:method*",
        ] {
            #expect(spans.contains(expected), "\(expected) in \(spans)")
        }
    }

    @Test("Reads every kind of literal", arguments: [
        ("\"a\\\"b\" 'x' '\\n'", ["\"a\\\"b\":string", "'x':string", "'\\n':string"]),
        ("`raw\n\"x\"` 1", ["`raw\n\"x\"`:string", "1:number"]),
        ("0x1F 1_000 1.5e-3 .5 0x1p-2 3i", ["0x1F:number", "1_000:number", "1.5e-3:number", ".5:number", "0x1p-2:number", "3i:number"]),
        ("/* a\nb */ x", ["/* a\nb */:comment", "x:identifier*"]),
        ("\"open\nx", ["\"open:string", "x:identifier*"]),
    ])
    func literals(source: String, expected: [String]) {
        #expect(roles(source) == expected)
    }

    @Test("Links field tags with options, and colors go.mod")
    func tagsAndManifests() {
        #expect(roles("type A struct {\nB C `gorm:\"foreignKey:ID\"`\nD E `json:\"d\"`\n}").filter { $0.contains("`") } == [
            "`gorm:\"foreignKey:ID\"`:string*", "`json:\"d\"`:string",
        ])
        let source = "module example.com/shop\n\ngo 1.22.3 // oldest\nrequire (\n\tgithub.com/gin-gonic/gin v1.10.0 // indirect\n)\n"
        let spans = LanguageRegistry.builtIn.highlight(source, as: .goModule).sorted { $0.offset < $1.offset }.map {
            "\((source as NSString).substring(with: NSRange(location: $0.offset, length: $0.length))):\($0.role.rawValue)"
        }
        #expect(spans == [
            "module:keyword", "go:keyword", "1.22.3:number", "// oldest:comment", "require:keyword", "v1.10.0:number",
            "// indirect:comment",
        ])
    }

    @Test("Every truncation of a file is colored in order and inside the text")
    func truncations() {
        let source = """
        package a
        import ("fmt"; x "y/z")
        type Page[T any] struct { Items []T; *Base; m map[string]func(int) (a, b error) `gorm:"k:v"` }
        func (p *Page[T]) Do(ctx fmt.Stringer, n ...int) (r T, err error) {
            for i, v := range p.Items { switch w := any(v).(type) { case int: _ = w; default: } ; _ = i }
            return Page[T]{Items: []T{{A: 1}}}.Do(func() { select { case <-c: } })
        }
        """
        let units = Array(source.utf16)
        for length in 0...units.count {
            let text = String(decoding: units[..<length], as: UTF16.self)
            var end = 0
            for span in GoLanguageProvider().highlight(text) {
                #expect(span.offset >= end)
                end = span.offset + span.length
            }
            #expect(end <= length)
            _ = GoLanguageProvider().index(source: text, path: "a.go", contentHash: "")
        }
    }
}
