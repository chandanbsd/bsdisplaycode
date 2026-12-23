import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("FrameworkRuleEngine")
struct FrameworkRuleEngineTests {
    @Test("All built-in Apple rule packs pass validation")
    func builtInPacksValid() {
        for pack in FrameworkRuleEngine.builtInPacks {
            #expect(FrameworkRuleValidator.issues(in: pack).isEmpty)
        }
    }

    @Test("Resolves SwiftUI Image and Color literals to asset catalog entries")
    func resolvesSwiftUIAssets() {
        let engine = FrameworkRuleEngine()
        let files = [
            "App/Assets.xcassets/ProfilePlaceholder.imageset/Contents.json",
            "App/Assets.xcassets/AccentSurface.colorset/Contents.json",
        ]

        if case .resolved(let target) = engine.follow("Image", literal: "ProfilePlaceholder", files: files) {
            #expect(target.filePath == "App/Assets.xcassets/ProfilePlaceholder.imageset/Contents.json")
            #expect(target.destinationKind == .resource)
        } else {
            Issue.record("Expected Image asset resolution")
        }

        if case .resolved(let target) = engine.follow("Color", literal: "AccentSurface", files: files) {
            #expect(target.filePath == "App/Assets.xcassets/AccentSurface.colorset/Contents.json")
        } else {
            Issue.record("Expected Color asset resolution")
        }
    }

    @Test("Imports custom declarative rule, resolves literal, rejects computed name, and supports removal")
    func customRuleLifecycle() throws {
        var engine = FrameworkRuleEngine()
        let json = """
        {
          "schemaVersion": 1,
          "id": "company.templates",
          "displayName": "Company Templates",
          "rules": [
            {
              "id": "custom.render",
              "description": "Custom template",
              "languages": ["swift"],
              "callName": "render",
              "targetPatterns": ["views/{value}.html"],
              "transforms": ["dotsToSlashes"],
              "destinationKind": "resource"
            }
          ]
        }
        """
        let imported = try engine.importPack(from: Data(json.utf8))
        #expect(imported.origin == .userImported)

        let files = ["views/dashboard.html", "views/users/show.html"]
        if case .resolved(let target) = engine.follow("render", literal: "dashboard", files: files) {
            #expect(target.filePath == "views/dashboard.html")
        } else {
            Issue.record("Expected custom rule to resolve dashboard template")
        }

        if case .resolved(let nested) = engine.follow("render", literal: "users.show", files: files) {
            #expect(nested.filePath == "views/users/show.html")
        } else {
            Issue.record("Expected dotsToSlashes transform to resolve users/show.html")
        }

        if case .unresolved(let reason) = engine.follow("render", literal: nil, files: files) {
            #expect(reason.contains("computed"))
        } else {
            Issue.record("Expected computed argument to remain unresolved")
        }

        engine.removePack(id: "company.templates")
        #expect(!engine.packs.contains { $0.id == "company.templates" })
        #expect(engine.follow("render", literal: "dashboard", files: files) == nil)
    }

    @Test("Rejects path traversal and network URLs in imported rules")
    func rejectsUnsafeRules() {
        var engine = FrameworkRuleEngine()
        let unsafeJSON = """
        {
          "schemaVersion": 1,
          "id": "bad.pack",
          "displayName": "Unsafe Pack",
          "rules": [
            {
              "id": "bad.traversal",
              "description": "Escape attempt",
              "languages": ["swift"],
              "callName": "render",
              "targetPatterns": ["../../etc/{value}", "https://example.invalid/{value}"],
              "transforms": ["identity"],
              "destinationKind": "resource"
            }
          ]
        }
        """
        #expect(throws: FrameworkRuleValidationError.self) {
            _ = try engine.importPack(from: Data(unsafeJSON.utf8))
        }
        #expect(engine.packs.allSatisfy { $0.id != "bad.pack" })
    }

    @Test("Reports ambiguity when multiple files match conflicting rules")
    func conflictingRulesAreAmbiguous() {
        let engine = FrameworkRuleEngine()
        let files = [
            "App/Assets.xcassets/Logo.imageset/Contents.json",
            "Feature/Assets.xcassets/Logo.imageset/Contents.json",
        ]
        if case .ambiguous(let candidates, _) = engine.follow("Image", literal: "Logo", files: files) {
            #expect(candidates.count == 2)
        } else {
            Issue.record("Expected ambiguity when two asset catalogs define Logo")
        }
    }
}
