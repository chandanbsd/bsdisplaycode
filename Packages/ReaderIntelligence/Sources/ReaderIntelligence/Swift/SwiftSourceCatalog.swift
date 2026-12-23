import Foundation

/// An open-source file that declares a standard Swift type, at a release tag it was checked against.
struct SwiftSourceFile: Hashable, Sendable {
    let symbolName: String
    let moduleName: String
    let repository: String
    let path: String

    static let release = "swift-6.2-RELEASE"
    static let license = "Apache-2.0"

    var remoteURL: URL {
        URL(string: "https://raw.githubusercontent.com")!.appending(path: "\(repository)/\(Self.release)/\(path)")
    }

    /// Integer types are generated from one shared template.
    var isTemplate: Bool { path.hasSuffix(".gyb") }

    /// The UTF-16 offset of the type's declaration in the file's text, or `nil` when it is not there.
    func declarationOffset(in source: String) -> Int? {
        let name = isTemplate ? "${Self}" : symbolName
        let declaration = TextPattern(
            #"(?m)^[ \t]*(?:@\w+[ \t]+)*(?:(?:public|open|final|frozen)[ \t]+)*"#
                + #"(?:struct|class|enum|protocol|actor|typealias)[ \t]+\#(NSRegularExpression.escapedPattern(for: name))(?!\w)"#
        )
        return declaration.firstRange(in: source)?.location
    }
}

/// The standard types whose source the reader can open. Every path was verified at `SwiftSourceFile.release`.
enum SwiftSourceCatalog {
    static func file(declaring symbolName: String) -> SwiftSourceFile? { filesBySymbol[symbolName] }

    private static let standardLibrary = [
        "String.swift": ["String"],
        "IntegerTypes.swift.gyb": ["Int", "UInt"],
        "Integers.swift": ["BinaryInteger", "FixedWidthInteger", "SignedInteger", "UnsignedInteger"],
        "Bool.swift": ["Bool"],
        "Array.swift": ["Array"],
        "Dictionary.swift": ["Dictionary"],
        "Set.swift": ["Set"],
        "Optional.swift": ["Optional"],
        "Character.swift": ["Character"],
        "Result.swift": ["Result"],
        "Range.swift": ["Range"],
        "ClosedRange.swift": ["ClosedRange"],
        "ErrorType.swift": ["Error"],
        "Codable.swift": ["Codable", "Encodable", "Decodable"],
        "Equatable.swift": ["Equatable"],
        "Hashable.swift": ["Hashable"],
        "Comparable.swift": ["Comparable"],
        "Identifiable.swift": ["Identifiable"],
        "Sendable.swift": ["Sendable"],
        "Sequence.swift": ["Sequence"],
        "Collection.swift": ["Collection"],
    ]

    private static let concurrency = [
        "Task.swift": ["Task", "TaskPriority"],
    ]

    private static let foundation = [
        "UUID.swift": ["UUID"],
        "URL/URL.swift": ["URL"],
        "Data/Data.swift": ["Data"],
        "Date.swift": ["Date"],
        "Locale/Locale.swift": ["Locale"],
        "Calendar/Calendar.swift": ["Calendar"],
        "Decimal/Decimal.swift": ["Decimal"],
        "JSON/JSONDecoder.swift": ["JSONDecoder"],
        "JSON/JSONEncoder.swift": ["JSONEncoder"],
    ]

    private static let filesBySymbol: [String: SwiftSourceFile] = {
        let groups = [
            (module: "Swift", repository: "swiftlang/swift", folder: "stdlib/public/core", files: standardLibrary),
            (module: "_Concurrency", repository: "swiftlang/swift", folder: "stdlib/public/Concurrency", files: concurrency),
            (module: "Foundation", repository: "swiftlang/swift-foundation", folder: "Sources/FoundationEssentials",
             files: foundation),
        ]
        let entries = groups.flatMap { group in
            group.files.flatMap { file, symbols in
                symbols.map { symbol in
                    (symbol, SwiftSourceFile(
                        symbolName: symbol, moduleName: group.module, repository: group.repository,
                        path: "\(group.folder)/\(file)"
                    ))
                }
            }
        }
        return Dictionary(uniqueKeysWithValues: entries)
    }()
}
