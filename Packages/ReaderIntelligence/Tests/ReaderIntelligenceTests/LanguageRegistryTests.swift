import Testing
@testable import ReaderIntelligence

@Suite("LanguageRegistry")
struct LanguageRegistryTests {
    private let registry = LanguageRegistry.builtIn

    @Test("Preserves existing C# and Markdown descriptors")
    func preservesExistingFormats() {
        let cs = registry.descriptor(forPath: "App/Program.cs")
        #expect(cs?.id == .csharp)
        #expect(cs?.capabilities.contains(.syntaxHighlighting) == true)
        #expect(cs?.capabilities.contains(.definition) == true)
        #expect(cs?.isCodeView == true)

        let md = registry.descriptor(forPath: "docs/README.md")
        #expect(md?.id == .markdown)
        #expect(md?.isMarkdown == true)
        #expect(registry.descriptor(forPath: "NOTES.MARKDOWN")?.id == .markdown)
    }

    @Test("Recognizes Swift and Apple ecosystem files")
    func recognizesAppleFormats() {
        #expect(registry.descriptor(forPath: "Sources/App.swift")?.id == .swift)
        #expect(registry.descriptor(forPath: "Package.swift")?.id == .swift)
        #expect(registry.descriptor(forPath: "Package.resolved")?.id == .swiftPackageResolved)
        #expect(registry.descriptor(forPath: "App.xcodeproj/project.pbxproj")?.id == .xcodeProject)
        #expect(registry.descriptor(forPath: "App.xcworkspace/contents.xcworkspacedata")?.id == .xcodeWorkspace)
        #expect(registry.descriptor(forPath: "App.xcodeproj/xcshareddata/xcschemes/App.xcscheme")?.id == .xcodeScheme)
        #expect(registry.descriptor(forPath: "Config/Debug.xcconfig")?.id == .xcconfig)
        #expect(registry.descriptor(forPath: "App/Info.plist")?.id == .plist)
        #expect(registry.descriptor(forPath: "App/App.entitlements")?.id == .entitlements)
        #expect(registry.descriptor(forPath: "App/PrivacyInfo.xcprivacy")?.id == .privacyManifest)
        #expect(registry.descriptor(forPath: "App/Localizable.xcstrings")?.id == .stringCatalog)
        #expect(registry.descriptor(forPath: "App/Shaders.metal")?.id == .metal)
        #expect(registry.descriptor(forPath: "Bridge/Reader.mm")?.id == .objectiveCpp)
        #expect(registry.descriptor(forPath: "Bridge/Reader.m")?.id == .objectiveC)
        #expect(registry.descriptor(forPath: "Bridge/Reader.h")?.id == .objectiveC)
        #expect(registry.descriptor(forPath: "Native/Git/ReaderGit.c")?.id == .c)
        #expect(registry.descriptor(forPath: "Native/Core.cpp")?.id == .cpp)
        #expect(registry.descriptor(forPath: "Podfile")?.id == .podfile)
        #expect(registry.descriptor(forPath: "Podfile.lock")?.id == .podfile)
    }

    @Test("Scopes bundle-only metadata filenames to their Apple bundle")
    func scopesBundleOnlyFiles() {
        #expect(registry.descriptor(forPath: "App/Assets.xcassets/Logo.imageset/Contents.json")?.id == .assetCatalog)
        #expect(registry.descriptor(forPath: "misc/Contents.json")?.id == .json)
        #expect(registry.isReadableWorkspaceFile(relativePath: "App/Assets.xcassets/Logo.imageset/Contents.json"))
        #expect(registry.isReadableWorkspaceFile(relativePath: "misc/Contents.json"))
        #expect(registry.descriptor(forPath: "App/Model.xcdatamodeld/Model.xcdatamodel/contents")?.id == .coreDataModel)
        #expect(registry.descriptor(forPath: "notes/contents") == nil)
        #expect(registry.isReadableWorkspaceFile(relativePath: "App/Model.xcdatamodeld/Model.xcdatamodel/contents"))
        #expect(!registry.isReadableWorkspaceFile(relativePath: "notes/contents"))
    }

    @Test("Identifies Apple package directories that must be traversed")
    func readablePackages() {
        #expect(LanguageRegistry.isReadablePackage(name: "BSDisplayCode.xcodeproj"))
        #expect(LanguageRegistry.isReadablePackage(name: "Workspace.xcworkspace"))
        #expect(LanguageRegistry.isReadablePackage(name: "Assets.xcassets"))
        #expect(LanguageRegistry.isReadablePackage(name: "Model.xcdatamodeld"))
        #expect(!LanguageRegistry.isReadablePackage(name: "Library.framework"))
        #expect(!LanguageRegistry.isReadablePackage(name: "BSDisplayCode.app"))
    }

    @Test("Capabilities can be selected independently")
    func independentCapabilities() {
        let custom = LanguageRegistry(descriptors: [
            LanguageDescriptor(
                id: LanguageID("example"),
                displayName: "Example",
                kind: .source,
                fileExtensions: ["exm"],
                capabilities: [.syntaxHighlighting]
            ),
        ])
        #expect(custom.supports(.syntaxHighlighting, forPath: "main.exm"))
        #expect(!custom.supports(.definition, forPath: "main.exm"))
        #expect(!custom.supports(.markdownRendering, forPath: "main.exm"))
    }
}
