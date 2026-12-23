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
        #expect(issues(relation("") + #", "results": [{"language": "rust", "callees": ["axum::Router::*"], "type": "axum::Router"}]"#).isEmpty)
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
    }

    @Test("Names are checked in the spelling of the rule's language")
    func namesPerLanguage() {
        #expect(issues(relation("", callee: "axum::Router")).contains("callee"))
        #expect(issues(relation(#","language": "rust""#, callee: "axum.Router")).contains("callee"))
        #expect(issues(relation(#","language": "go""#, callee: "gin GET")).contains("callee"))
        #expect(issues(relation(#","language": "java""#)).contains("cannot read"))
        #expect(issues(relation(#","handlerWrappers": ["get()"]"#)).contains("must be a name"))
        #expect(issues(relation("") + #", "results": [{"language": "rust", "callees": [], "type": "a::B"}]"#).contains("Result"))
    }

    @Test("A rule for one function outranks the rule for everything in its type")
    func results() {
        let results = FrameworkResults([
            FrameworkResultRule(language: .rust, callees: ["axum::Router::*"], type: "axum::Router"),
            FrameworkResultRule(language: .rust, callees: ["axum::Router::into_make_service"], type: "axum::Service"),
            FrameworkResultRule(language: .go, callees: ["gorm.io/gorm.DB.*"], type: "gorm.io/gorm.DB"),
        ])
        #expect(results.type(returnedBy: "axum::Router::new", in: .rust) == "axum::Router")
        #expect(results.type(returnedBy: "axum::Router::into_make_service", in: .rust) == "axum::Service")
        #expect(results.type(returnedBy: "gorm.io/gorm.DB.Where", in: .go) == "gorm.io/gorm.DB")
        #expect(results.type(returnedBy: "gorm.io/gorm.Open", in: .go) == nil)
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
