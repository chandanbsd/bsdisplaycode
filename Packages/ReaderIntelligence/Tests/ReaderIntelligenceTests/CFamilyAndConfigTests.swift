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
        let spans = provider.highlight(source: source, path: "ReaderBridge.h")
        #expect(spans.contains { $0.kind == "directive" })
        #expect(spans.contains { $0.kind == "comment" })
        #expect(spans.contains { $0.kind == "type" })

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
        let metalSpans = metalProvider.highlight(source: metalSource, path: "Tint.metal")
        #expect(metalSpans.contains { $0.kind == "keyword" })
        #expect(metalSpans.contains { $0.kind == "number" })
    }

    @Test("Highlights xcconfig, JSON, and XML/plist files")
    func configHighlighters() {
        let xcconfig = "// Base\n#include \"Common.xcconfig\"\nSWIFT_VERSION = 6.0\n"
        let xcSpans = ConfigHighlighter.highlight(source: xcconfig, language: .xcconfig)
        #expect(xcSpans.contains { $0.kind == "comment" })
        #expect(xcSpans.contains { $0.kind == "directive" })
        #expect(xcSpans.contains { $0.kind == "identifier" })

        let json = "{ \"enabled\": true, \"count\": 3, \"name\": \"demo\" }"
        let jsonSpans = ConfigHighlighter.highlight(source: json, language: .json)
        #expect(jsonSpans.contains { $0.kind == "identifier" })
        #expect(jsonSpans.contains { $0.kind == "keyword" })
        #expect(jsonSpans.contains { $0.kind == "number" })
        #expect(jsonSpans.contains { $0.kind == "string" })

        let xml = "<!-- note -->\n<plist version=\"1.0\"><key>Foo</key></plist>"
        let xmlSpans = ConfigHighlighter.highlight(source: xml, language: .plist)
        #expect(xmlSpans.contains { $0.kind == "comment" })
        #expect(xmlSpans.contains { $0.kind == "keyword" })
        #expect(xmlSpans.contains { $0.kind == "string" })
    }
}
