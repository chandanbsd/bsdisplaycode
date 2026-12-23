import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("AppleProjectParsers")
struct AppleProjectParsersTests {
    @Test("Parses Xcode targets, dependencies, package products, and build settings")
    func parsesPBXProj() {
        let pbxproj = """
        // !$*UTF8*$!
        {
        \tobjects = {
        \t\tAD0000000000000000000002 = {
        \t\t\tisa = PBXNativeTarget;
        \t\t\tname = BSDisplayCode;
        \t\t\tproductType = "com.apple.product-type.application";
        \t\t\tdependencies = (AD0000000000000000000020);
        \t\t\tpackageProductDependencies = (AD0000000000000000000014);
        \t\t};
        \t\tAD0000000000000000000014 = {
        \t\t\tisa = XCSwiftPackageProductDependency;
        \t\t\tproductName = ReaderIntelligence;
        \t\t};
        \t\tAD0000000000000000000020 = {
        \t\t\tisa = PBXTargetDependency;
        \t\t\tname = SharedKit;
        \t\t};
        \t\tAD000000000000000000000E = {
        \t\t\tisa = XCBuildConfiguration;
        \t\t\tbuildSettings = {
        \t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
        \t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = com.example.app;
        \t\t\t};
        \t\t\tname = Debug;
        \t\t};
        \t};
        }
        """

        let project = AppleProjectParsers.parsePBXProj(pbxproj, filePath: "App.xcodeproj/project.pbxproj")
        #expect(project.targets.count == 1)
        #expect(project.targets[0].name == "BSDisplayCode")
        #expect(project.targets[0].role == .application)
        #expect(project.targets[0].dependencies == ["SharedKit"])
        #expect(project.targets[0].packageProducts == ["ReaderIntelligence"])
        #expect(project.configurations.first?.name == "Debug")
        #expect(project.configurations.first?.settings["PRODUCT_BUNDLE_IDENTIFIER"] == "com.example.app")
    }

    @Test("Parses SwiftPM Package.swift and Package.resolved v2/v1 without executing code")
    func parsesSwiftPM() {
        let manifest = """
        let package = Package(
            name: "DemoKit",
            products: [
                .library(name: "DemoKit", targets: ["DemoKit"]),
            ],
            dependencies: [
                .package(url: "https://github.com/example/Helper.git", from: "1.0.0"),
            ],
            targets: [
                .target(name: "DemoKit"),
                .testTarget(name: "DemoKitTests"),
            ]
        )
        """
        let info = AppleProjectParsers.parsePackageSwift(manifest, filePath: "Package.swift")
        #expect(info.name == "DemoKit")
        #expect(info.products == ["DemoKit"])
        #expect(info.targets == ["DemoKit", "DemoKitTests"])
        #expect(info.dependencies == ["https://github.com/example/Helper.git"])

        let resolvedV2 = """
        {
          "version": 2,
          "pins": [
            {
              "identity": "helper",
              "location": "https://github.com/example/Helper.git",
              "state": { "version": "1.2.3", "revision": "deadbeef" }
            }
          ]
        }
        """
        let pins = AppleProjectParsers.parsePackageResolved(Data(resolvedV2.utf8))
        #expect(pins.count == 1)
        #expect(pins[0].identity == "helper")
        #expect(pins[0].version == "1.2.3")
    }

    @Test("Parses xcconfig, Podfile, asset catalog Contents.json, and string catalogs")
    func parsesResourcesAndConfigs() {
        let xcconfig = """
        // Shared config
        #include "Base.xcconfig"
        IPHONEOS_DEPLOYMENT_TARGET = 18.0
        """
        let cfg = AppleProjectParsers.parseXCConfig(xcconfig, filePath: "Debug.xcconfig")
        #expect(cfg.includes == ["Base.xcconfig"])
        #expect(cfg.settings["IPHONEOS_DEPLOYMENT_TARGET"] == "18.0")

        let podfile = """
        target 'MyApp' do
          pod 'SnapKit', '~> 5.7'
        end
        """
        let pods = AppleProjectParsers.parsePodfile(podfile)
        #expect(pods.count == 1)
        #expect(pods[0].name == "SnapKit")
        #expect(pods[0].version == "~> 5.7")
        #expect(pods[0].target == "MyApp")

        let colorJSON = """
        {
          "colors": [
            {
              "color": {
                "components": { "red": "0xFF", "green": "0x00", "blue": "0x80", "alpha": "1.0" }
              }
            }
          ]
        }
        """
        let asset = AppleProjectParsers.parseAssetCatalogContents(
            Data(colorJSON.utf8),
            filePath: "App/Assets.xcassets/Accent.colorset/Contents.json"
        )
        #expect(asset.kind == .colorSet)
        #expect(asset.name == "Accent")
        #expect(asset.colors.first?.red == 1.0)

        let xcstrings = """
        {
          "sourceLanguage": "en",
          "strings": {
            "welcome.title": {
              "localizations": {
                "en": { "stringUnit": { "state": "translated", "value": "Welcome" } },
                "fr": { "stringUnit": { "state": "translated", "value": "Bienvenue" } }
              }
            }
          }
        }
        """
        let entries = AppleProjectParsers.parseStringCatalog(Data(xcstrings.utf8))
        #expect(entries.count == 1)
        #expect(entries[0].translations["fr"] == "Bienvenue")
    }
}
