import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("FrameworkSchema")
struct FrameworkSchemaTests {
    private func issues(_ body: String, version: Int = 3) -> String {
        var engine = FrameworkRuleEngine(packs: [])
        do {
            _ = try engine.importPack(from: Data("""
            {"schemaVersion": \(version), "id": "p", "displayName": "P", \(body)}
            """.utf8))
            return ""
        } catch {
            return error.message
        }
    }

    private func relation(_ extra: String, kind: String = "route", callee: String = "x.y") -> String {
        """
        "relations": [{"id": "a", "description": "d", "kind": "\(kind)", "callees": ["\(callee)"], "argument": {"index": 0}\(extra)}]
        """
    }

    @Test("Version 3 reads Rust and Go names, wrapped handlers and result types")
    func versionThree() {
        #expect(issues(relation(#","language": "rust""#, callee: "axum::Router::route")).isEmpty)
        #expect(issues(relation(#","language": "go""#, callee: "github.com/gin-gonic/gin.RouterGroup.GET")).isEmpty)
        #expect(issues(relation(#","language": "go""#, kind: "field", callee: "tag:gorm")).isEmpty)
        #expect(issues(relation(#","language": "rust","handlerArgument": {"index": -1},"handlerWrappers": ["get"]"#, callee: "a::b")).isEmpty)
        #expect(issues(relation("") + #", "results": [{"language": "rust", "callees": ["axum::Router::new"], "type": "axum::Router"}]"#).isEmpty)
    }

    @Test("Packs for an earlier version cannot use what version 3 added")
    func earlierVersions() {
        let needed = "schema version 3"
        #expect(issues(relation(#","language": "rust""#, callee: "a::b"), version: 2).contains(needed))
        #expect(issues(relation("", kind: "field"), version: 2).contains(needed))
        #expect(issues(relation(#","handlerArgument": {"index": -1}"#), version: 2).contains(needed))
        #expect(issues(relation(#","handlerWrappers": ["get"]"#), version: 2).contains(needed))
        #expect(issues(relation(#","transforms": ["plural"]"#), version: 2).contains(needed))
        #expect(issues(relation("") + #", "results": [{"language": "go", "callees": ["a.b"], "type": "a.C"}]"#, version: 2).contains(needed))
        #expect(issues(relation(""), version: 2).isEmpty)
        let rule = { (transform: String) in
            """
            "rules": [{"id": "r", "description": "d", "languages": ["java"], "callName": "render", "targetPatterns": ["{value}.html"],
                       "transforms": ["\(transform)"], "destinationKind": "resource"}]
            """
        }
        #expect(issues(rule("plural"), version: 1).contains(needed))
        #expect(issues(rule("snakeCase"), version: 2).contains(needed))
        #expect(issues(rule("plural")).isEmpty && issues(rule("lowercase"), version: 1).isEmpty)
    }

    @Test("Version 4 reads Elixir and Lua, labels, members of modules, actions, imports and scopes")
    func versionFour() {
        let cases = [
            relation(#","language": "elixir""#, callee: "Phoenix.Router.get"), relation(#","language": "lua""#, callee: "lapis.Application.get"),
            relation(#","language": "elixir","labelCallees": ["def:handle_event"]"#, kind: "label", callee: "attribute:phx-click"),
            relation(#","handlerArgument": {"index": 1},"handlerMember": {"index": 2}"#),
            relation(#","handlerArgument": {"index": -2}"#), relation(#","actions": [{"name": "index", "method": "GET", "path": ""}]"#),
            relation(#","targetPatterns": ["**/{module}_html/{value}.heex"],"moduleSuffix": "Controller""#, kind: "resource"),
            relation("") + #", "imports": [{"language": "elixir", "module": "Phoenix.Router", "imports": ["Phoenix.Router"]}]"#,
            relation("") + #", "scopes": [{"language": "elixir", "callees": ["Phoenix.Router.scope"], "path": {"index": 0}}]"#,
        ]
        for body in cases {
            #expect(issues(body, version: 4).isEmpty, "\(body)")
            #expect(issues(body, version: 3).contains("schema version 4"), "\(body)")
        }
        #expect(issues(relation("", kind: "label"), version: 4).contains("labelCallee"))
        #expect(issues(relation(#","actions": [{"name": "a b", "method": "GET", "path": ""}]"#), version: 4).contains("actions"))
        #expect(issues(relation(#","moduleSuffix": "../x""#), version: 4).contains("moduleSuffix"))
        #expect(issues(relation("") + #", "scopes": [{"language": "elixir", "callees": ["a.b"]}]"#, version: 4).contains("scope"))
        #expect(issues(relation("") + #", "imports": [{"language": "elixir", "module": "A", "imports": []}]"#, version: 4).contains("Import"))
    }

    @Test("Names are checked in the spelling of the rule's language")
    func namesPerLanguage() {
        #expect(issues(relation("", callee: "axum::Router")).contains("callee"))
        #expect(issues(relation(#","language": "rust""#, callee: "axum.Router")).contains("callee"))
        #expect(issues(relation(#","language": "go""#, callee: "gin GET")).contains("callee"))
        #expect(issues(relation(#","language": "java""#)).contains("cannot read"))
        #expect(issues(relation(#","handlerWrappers": ["get()"]"#)).contains("must be a name"))
        #expect(issues(relation("") + #", "results": [{"language": "rust", "callees": [], "type": "a::B"}]"#).contains("Result"))
        #expect(issues(relation("") + #", "results": [{"language": "rust", "callees": ["a::B::*"], "type": "a::B"}]"#).contains("Result"))
    }

    @Test("Results are known for the listed functions of a language only")
    func results() {
        let results = FrameworkResults([
            FrameworkResultRule(language: .rust, callees: ["axum::Router::new"], type: "axum::Router"),
            FrameworkResultRule(language: .go, callees: ["gorm.io/gorm.DB.Where"], type: "gorm.io/gorm.DB"),
        ])
        #expect(results.type(returnedBy: "axum::Router::new", in: .rust) == "axum::Router")
        #expect(results.type(returnedBy: "axum::Router::into_make_service", in: .rust) == nil)
        #expect(results.type(returnedBy: "gorm.io/gorm.DB.Where", in: .go) == "gorm.io/gorm.DB")
        #expect(results.type(returnedBy: "axum::Router::new", in: .go) == nil)
    }

    @Test("Table names follow the usual word and plural endings", arguments: [
        ("User", "users"), ("OrderItem", "order_items"), ("HTTPServer", "http_servers"), ("Category", "categories"),
        ("Day", "days"), ("Address", "addresses"), ("Box", "boxes"),
    ])
    func tableNames(type: String, table: String) {
        #expect([ValueTransform.snakeCase, .plural].reduce(type) { $1.apply(to: $0) } == table)
    }
}
