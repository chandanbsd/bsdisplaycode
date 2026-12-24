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
        #expect(registry.visibility(ofPath: "App/Assets.xcassets/Logo.imageset/Contents.json") == .shown)
        #expect(registry.visibility(ofPath: "misc/Contents.json") == .shown)
        #expect(registry.descriptor(forPath: "App/Model.xcdatamodeld/Model.xcdatamodel/contents")?.id == .coreDataModel)
        #expect(registry.descriptor(forPath: "notes/contents") == nil)
        #expect(registry.visibility(ofPath: "App/Model.xcdatamodeld/Model.xcdatamodel/contents") == .shown)
        #expect(registry.visibility(ofPath: "notes/contents") == .shownIfText)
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

    @Test("Skips hidden folders, build output and files that are no text")
    func skipsHiddenAndGeneratedFiles() {
        #expect(LanguageRegistry.shouldEnterDirectory(at: "Sources", isPackage: false))
        for name in [".git", ".venv", "node_modules", "bin", "obj", "__pycache__"] {
            #expect(!LanguageRegistry.shouldEnterDirectory(at: name, isPackage: false))
            #expect(!LanguageRegistry.shouldEnterDirectory(at: "app/\(name)", isPackage: false))
        }
        #expect(LanguageRegistry.shouldEnterDirectory(at: "crates/cli/src/bin", isPackage: false))
        for path in ["app/photo.PNG", "manual.pdf", "lib/tool.jar", ".DS_Store", "submodule/.git"] {
            #expect(registry.visibility(ofPath: path) == .hidden && registry.exportVisibility(ofPath: path) == .hidden, "\(path)")
        }
    }

    @Test("Files of no known format are looked into, and so are hidden ones whose exact name is not known")
    func plainTextFiles() {
        #expect(registry.visibility(ofPath: "service/.python-version") == .shown)
        for path in ["LICENSE", "notes.log", "query.graphql", ".eslintrc.json", "Sources/._App.swift", "schema.unknown"] {
            #expect(registry.visibility(ofPath: path) == .shownIfText && registry.exportVisibility(ofPath: path) == .shownIfText, "\(path)")
        }
        #expect(registry.descriptor(forPath: "schema.unknown") == nil)
        #expect(registry.descriptor(forPath: "CMakeLists.txt")?.id == .text)
        #expect(registry.descriptor(forPath: "deploy/requirements/base.txt")?.id == .requirements)
        #expect(registry.highlight("- not an option\nword", as: .text).isEmpty)
    }

    @Test("A Git snapshot keeps what the app needs, and no text from folders that the reader skips")
    func snapshotFiles() {
        #expect(registry.exportVisibility(ofPath: "libs/Json.dll") == .shown && registry.visibility(ofPath: "libs/Json.dll") == .hidden)
        let icon = "App/Assets.xcassets/Logo.imageset/logo.svg"
        #expect(registry.exportVisibility(ofPath: icon) == .shown && registry.visibility(ofPath: icon) == .hidden)
        #expect(registry.visibility(ofPath: "logo.svg") == .shown)
        #expect(registry.exportVisibility(ofPath: "node_modules/left-pad/LICENSE") == .hidden)
        #expect(registry.exportVisibility(ofPath: "docs/.cache/page") == .hidden)
    }

    @Test("Text is told from data by its first bytes and its size")
    func textContents() {
        func accepts(_ bytes: [UInt8], size: Int? = nil) -> Bool { PlainText.accepts(start: bytes, fileSize: size ?? bytes.count) }
        #expect(accepts([]) && accepts(Array("héllo\n".utf8)) && accepts([0xE9, 0x0A]))
        #expect(!accepts([0x89, 0x50, 0x00]) && !accepts([0x00, 0x05, 0x16, 0x07]))
        #expect(accepts([0xFF, 0xFE, 0x68, 0x00]) && accepts([0x00, 0x00, 0xFE, 0xFF, 0, 0, 0, 0x68]))
        #expect(!accepts(Array("log".utf8), size: PlainText.maxFileSize + 1))
        // Only the start of a file is looked at.
        #expect(accepts(Array(repeating: 0x61, count: PlainText.sampleSize) + [0]))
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
