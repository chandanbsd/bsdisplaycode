import Foundation

/// Built-in rule packs for Apple frameworks: asset names, localized strings, storyboards and data models.
enum AppleFrameworkPacks {
    static let all: [FrameworkRulePack] = [
        FrameworkRulePack(
            id: "apple.swiftui",
            displayName: "SwiftUI",
            license: "Apache-2.0",
            detection: FrameworkDetection(importNames: ["SwiftUI"]),
            rules: [
                FrameworkConventionRule(
                    id: "swiftui.image-asset",
                    description: "SwiftUI Image asset",
                    languages: [.swift],
                    callName: "Image",
                    targetPatterns: ["**/*.xcassets/**/{value}.imageset/Contents.json"]
                ),
                FrameworkConventionRule(
                    id: "swiftui.color-asset",
                    description: "SwiftUI Color asset",
                    languages: [.swift],
                    callName: "Color",
                    targetPatterns: ["**/*.xcassets/**/{value}.colorset/Contents.json"]
                ),
                FrameworkConventionRule(
                    id: "swiftui.localized-string",
                    description: "Localized string",
                    languages: [.swift],
                    callName: "String",
                    argumentLabel: "localized",
                    targetPatterns: ["**/*.xcstrings", "**/*.lproj/Localizable.strings"]
                ),
            ]
        ),
        FrameworkRulePack(
            id: "apple.uikit",
            displayName: "UIKit",
            license: "Apache-2.0",
            detection: FrameworkDetection(importNames: ["UIKit"]),
            rules: [
                FrameworkConventionRule(
                    id: "uikit.image-named",
                    description: "UIImage asset",
                    languages: [.swift, .objectiveC],
                    callName: "UIImage",
                    argumentLabel: "named",
                    targetPatterns: ["**/*.xcassets/**/{value}.imageset/Contents.json"]
                ),
                FrameworkConventionRule(
                    id: "uikit.color-named",
                    description: "UIColor asset",
                    languages: [.swift, .objectiveC],
                    callName: "UIColor",
                    argumentLabel: "named",
                    targetPatterns: ["**/*.xcassets/**/{value}.colorset/Contents.json"]
                ),
                FrameworkConventionRule(
                    id: "uikit.storyboard-name",
                    description: "UIStoryboard file",
                    languages: [.swift, .objectiveC],
                    callName: "UIStoryboard",
                    argumentLabel: "name",
                    targetPatterns: ["**/{value}.storyboard"]
                ),
            ]
        ),
        FrameworkRulePack(
            id: "apple.appkit",
            displayName: "AppKit",
            license: "Apache-2.0",
            detection: FrameworkDetection(importNames: ["AppKit"]),
            rules: [
                FrameworkConventionRule(
                    id: "appkit.image-named",
                    description: "NSImage asset",
                    languages: [.swift, .objectiveC],
                    callName: "NSImage",
                    argumentLabel: "named",
                    targetPatterns: ["**/*.xcassets/**/{value}.imageset/Contents.json"]
                ),
                FrameworkConventionRule(
                    id: "appkit.color-named",
                    description: "NSColor asset",
                    languages: [.swift, .objectiveC],
                    callName: "NSColor",
                    argumentLabel: "named",
                    targetPatterns: ["**/*.xcassets/**/{value}.colorset/Contents.json"]
                ),
            ]
        ),
        FrameworkRulePack(
            id: "apple.foundation",
            displayName: "Foundation",
            license: "Apache-2.0",
            detection: FrameworkDetection(importNames: ["Foundation"]),
            rules: [
                FrameworkConventionRule(
                    id: "foundation.localized-string",
                    description: "NSLocalizedString entry",
                    languages: [.swift, .objectiveC],
                    callName: "NSLocalizedString",
                    targetPatterns: ["**/*.xcstrings", "**/*.lproj/Localizable.strings"]
                ),
            ]
        ),
        FrameworkRulePack(
            id: "apple.coredata",
            displayName: "Core Data & SwiftData",
            license: "Apache-2.0",
            detection: FrameworkDetection(
                pathSuffixes: [".xcdatamodeld", ".xcdatamodel/contents"],
                importNames: ["CoreData", "SwiftData"]
            ),
            rules: [
                FrameworkConventionRule(
                    id: "coredata.persistent-container",
                    description: "Core Data model",
                    languages: [.swift, .objectiveC],
                    callName: "NSPersistentContainer",
                    argumentLabel: "name",
                    targetPatterns: ["**/{value}.xcdatamodeld/{value}.xcdatamodel/contents"]
                ),
            ]
        ),
    ]
}
