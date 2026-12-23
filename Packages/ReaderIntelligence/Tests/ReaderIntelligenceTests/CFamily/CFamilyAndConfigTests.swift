import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("CFamilyAndConfig")
struct CFamilyAndConfigTests {
    @Test("Highlights and indexes Objective-C interfaces, protocols, imports, and doc comments")
    func objectiveCProvider() {
        let source = """
        #import <Foundation/Foundation.h>

        /// Renders reader content.
        @interface ReaderBridge : NSObject <NSCopying>
        @end
        """
        let provider = CFamilyLanguageProvider(languageID: .objectiveC)
        let spans = provider.highlight(source)
        #expect(spans.contains { $0.role == .directive })
        #expect(spans.contains { $0.role == .comment })
        #expect(spans.contains { $0.role == .type })

        let snapshot = provider.index(source: source, path: "ReaderBridge.h", contentHash: "h1")
        #expect(snapshot.imports == ["Foundation/Foundation.h"])
        let iface = snapshot.declarations.first { $0.name == "ReaderBridge" }
        #expect(iface?.kind == .class)
        #expect(iface?.conformances.contains("NSObject") == true)
        #expect(iface?.conformances.contains("NSCopying") == true)
        #expect(iface?.documentation == "Renders reader content.")
    }

    @Test("Highlights and indexes C and Metal declarations")
    func cAndMetalProviders() {
        let cSource = """
        #include "bridge.h"

        int reader_count(int x) {
            return x + 1;
        }
        """
        let cProvider = CFamilyLanguageProvider(languageID: .c)
        let cSnap = cProvider.index(source: cSource, path: "helper.c", contentHash: "h2")
        #expect(cSnap.imports == ["bridge.h"])
        #expect(cSnap.declarations.contains { $0.name == "reader_count" && $0.kind == .function })

        let metalSource = """
        kernel void tint(device float4 *pixels [[buffer(0)]]) {
            pixels[0] = float4(1.0);
        }
        """
        let metalProvider = CFamilyLanguageProvider(languageID: .metal)
        let metalSpans = metalProvider.highlight(metalSource)
        #expect(metalSpans.contains { $0.role == .keyword })
        #expect(metalSpans.contains { $0.role == .number })
    }

    @Test("Highlights xcconfig, JSON, and XML/plist files")
    func configHighlighters() {
        let xcconfig = "// Base\n#include \"Common.xcconfig\"\nSWIFT_VERSION = 6.0\n"
        let xcSpans = ConfigHighlighter.highlight(xcconfig, as: .xcconfig)
        #expect(xcSpans.contains { $0.role == .comment })
        #expect(xcSpans.contains { $0.role == .directive })
        #expect(xcSpans.contains { $0.role == .identifier })

        let json = "{ \"enabled\": true, \"count\": 3, \"name\": \"demo\" }"
        let jsonSpans = ConfigHighlighter.highlight(json, as: .json)
        #expect(jsonSpans.contains { $0.role == .identifier })
        #expect(jsonSpans.contains { $0.role == .keyword })
        #expect(jsonSpans.contains { $0.role == .number })
        #expect(jsonSpans.contains { $0.role == .string })

        let xml = "<!-- note -->\n<plist version=\"1.0\"><key>Foo</key></plist>"
        let xmlSpans = ConfigHighlighter.highlight(xml, as: .plist)
        #expect(xmlSpans.contains { $0.role == .comment })
        #expect(xmlSpans.contains { $0.role == .keyword })
        #expect(xmlSpans.contains { $0.role == .string })
    }

    @Test("Tells a type's definition from a forward declaration and from a use")
    func typeMentions() {
        let source = """
        #  include "tree.h"
        struct tree;
        struct tree { struct node *root; };
        enum class Color : int { red };
        class API_EXPORT Reader : public Base {};
        struct node *first(struct tree *t) { return t->root; }
        """
        let snapshot = CFamilyLanguageProvider(languageID: .cpp).index(source: source, path: "tree.cpp", contentHash: "h")
        #expect(snapshot.imports == ["tree.h"])
        #expect(snapshot.declarations.map(\.name) == ["tree", "tree", "Color", "Reader", "first"])
        #expect(snapshot.declarations.map(\.kind) == [.struct, .struct, .enum, .class, .function])
        #expect(snapshot.declarations.map(\.isDefinition) == [false, true, true, true, true])
    }

    @Test("A call resolves to the function's body when a header also declares it")
    func prototypes() async {
        let index = WorkspaceIndex()
        let header = CFamilyLanguageProvider(languageID: .objectiveC)
        await index.insert(header.index(source: "int add(int a, int b);\nint only(void);", path: "math.h", contentHash: "1"))
        await index.insert(CFamilyLanguageProvider(languageID: .c).index(
            source: "int add(int a, int b) { return a + b; }", path: "math.c", contentHash: "2"
        ))
        guard case .resolved(let add) = await index.resolveName("add") else { Issue.record("add has one body"); return }
        #expect(add.filePath == "math.c")
        guard case .resolved(let only) = await index.resolveName("only") else { Issue.record("only is a prototype"); return }
        #expect(only.filePath == "math.h")
    }
}
