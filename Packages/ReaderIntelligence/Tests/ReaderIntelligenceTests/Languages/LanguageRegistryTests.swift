import Testing
@testable import ReaderIntelligence

@Suite("LanguageRegistry")
struct LanguageRegistryTests {
    private let registry = LanguageRegistry.builtIn

    @Test("Preserves existing C# and Markdown descriptors")
    func preservesExistingFormats() {
        let cs = registry.descriptor(forPath: "App/Program.cs")
        #expect(cs?.id == .csharp)
        #expect(cs?.isMarkdown == false)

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
        #expect(registry.isReadable(path: "App/Assets.xcassets/Logo.imageset/Contents.json"))
        #expect(registry.isReadable(path: "misc/Contents.json"))
        #expect(registry.descriptor(forPath: "App/Model.xcdatamodeld/Model.xcdatamodel/contents")?.id == .coreDataModel)
        #expect(registry.descriptor(forPath: "notes/contents") == nil)
        #expect(registry.isReadable(path: "App/Model.xcdatamodeld/Model.xcdatamodel/contents"))
        #expect(!registry.isReadable(path: "notes/contents"))
    }

    @Test("Identifies Apple package directories that must be traversed")
    func readablePackages() {
        for name in ["BSDisplayCode.xcodeproj", "Workspace.xcworkspace", "Assets.xcassets", "Model.xcdatamodeld"] {
            #expect(LanguageRegistry.shouldEnterDirectory(at: name, isPackage: true))
        }
        for name in ["Preview.playground", "BSDisplayCode.app"] {
            #expect(!LanguageRegistry.shouldEnterDirectory(at: name, isPackage: true))
        }
    }

    @Test("Skips hidden folders and build output, and lists a hidden file only when its name is known")
    func skipsHiddenAndGeneratedFiles() {
        #expect(LanguageRegistry.shouldEnterDirectory(at: "Sources", isPackage: false))
        for name in [".git", ".venv", "node_modules", "bin", "obj", "__pycache__"] {
            #expect(!LanguageRegistry.shouldEnterDirectory(at: name, isPackage: false))
            #expect(!LanguageRegistry.shouldEnterDirectory(at: "app/\(name)", isPackage: false))
        }
        #expect(LanguageRegistry.shouldEnterDirectory(at: "crates/cli/src/bin", isPackage: false))
        #expect(registry.isReadable(path: "service/.python-version"))
        #expect(!registry.isReadable(path: ".eslintrc.json"))
        #expect(!registry.shouldExport(path: ".eslintrc.json"))
    }

    @Test("The first descriptor to claim a name or extension wins")
    func descriptorPrecedence() {
        let first = LanguageDescriptor(id: LanguageID("first"), fileExtensions: ["exm"], capabilities: [.fileOutline])
        let second = LanguageDescriptor(id: LanguageID("second"), fileExtensions: ["exm"], exactFileNames: ["main.exm"])
        let custom = LanguageRegistry(descriptors: [first, second])
        #expect(custom.descriptor(forPath: "other.EXM") == first)
        #expect(custom.descriptor(forPath: "main.exm") == second)
        #expect(custom.descriptor(forPath: "main") == nil)
    }
}
