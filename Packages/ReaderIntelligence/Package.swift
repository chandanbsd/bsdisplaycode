// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReaderIntelligence",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "ReaderIntelligence",
            targets: ["ReaderIntelligence"]
        ),
    ],
    targets: [
        .target(
            name: "ReaderIntelligence",
            path: "Sources/ReaderIntelligence"
        ),
        .testTarget(
            name: "ReaderIntelligenceTests",
            dependencies: ["ReaderIntelligence"],
            path: "Tests/ReaderIntelligenceTests"
        ),
    ]
)
