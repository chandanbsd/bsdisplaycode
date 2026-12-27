// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReaderIntelligence",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ReaderIntelligence", targets: ["ReaderIntelligence"]),
        .library(name: "ReaderAssistant", targets: ["ReaderAssistant"]),
    ],
    targets: [
        .target(name: "ReaderIntelligence"),
        .testTarget(name: "ReaderIntelligenceTests", dependencies: ["ReaderIntelligence"]),
        // Asking a language model about code. It knows nothing about languages or the app.
        .target(name: "ReaderAssistant"),
        .testTarget(name: "ReaderAssistantTests", dependencies: ["ReaderAssistant"]),
    ]
)
