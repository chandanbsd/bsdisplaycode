import Foundation

/// What a lookup found: text for the model, and the files it came from for the person.
public struct LookupAnswer: Hashable, Sendable {
    public let text: String
    public let files: [String]
    public let isError: Bool

    public init(_ text: String, files: [String] = [], isError: Bool = false) {
        self.text = text
        self.files = files
        self.isError = isError
    }

    public static func nothing(_ reason: String) -> LookupAnswer { LookupAnswer(reason, isError: true) }
}

/// Reads the open project for a model. It only ever reads, and only what the app itself could show.
public protocol CodeLookups: Sendable {
    /// The declaration behind a name as it is used in a file.
    func definition(of name: String, in file: String?, characterLimit: Int) async -> LookupAnswer
    /// Where a name is declared or mentioned.
    func search(for name: String, characterLimit: Int) async -> LookupAnswer
    /// A file from a line on.
    func file(at path: String, from line: Int, characterLimit: Int) async -> LookupAnswer
}

enum LookupKind: String, CaseIterable {
    case definition = "find_definition"
    case search = "search_names"
    case file = "read_file"

    var tool: LookupTool {
        switch self {
        case .definition:
            LookupTool(
                name: rawValue,
                description: """
                    Shows the source of a type, method, function or variable. Use it when the code you were given calls \
                    or refers to something whose source you cannot see.
                    """,
                parameters: Self.schema(
                    ["name": "The name exactly as written in the code, without arguments",
                     "file": "Path of the file where the name is used. Defaults to the file the question is about"],
                    required: ["name"]
                )
            )
        case .search:
            LookupTool(
                name: rawValue,
                description: "Lists where a name is declared and used in the project, as path:line and the text of the line.",
                parameters: Self.schema(["name": "The name to look for"], required: ["name"])
            )
        case .file:
            LookupTool(
                name: rawValue,
                description: "Reads a file of the project, with line numbers. A long file is cut; read on from a later line.",
                parameters: [
                    "type": "object", "additionalProperties": false, "required": ["path"],
                    "properties": [
                        "path": ["type": "string", "description": "Path of the file inside the project"],
                        "line": ["type": "integer", "description": "First line to read. Defaults to 1"],
                    ],
                ]
            )
        }
    }

    private static func schema(_ properties: [String: String], required: [String]) -> JSONValue {
        [
            "type": "object", "additionalProperties": false, "required": .array(required.map(JSONValue.string)),
            "properties": .object(properties.mapValues { ["type": "string", "description": .string($0)] }),
        ]
    }

    /// Runs a call. Whatever is wrong with it goes back to the model, which can then try again.
    static func answer(_ call: LookupCall, with lookups: any CodeLookups, characterLimit: Int) async -> LookupAnswer {
        guard let kind = LookupKind(rawValue: call.name) else { return .nothing("There is no tool named \(call.name).") }
        guard let arguments = try? JSONValue(parsing: call.arguments.isEmpty ? "{}" : call.arguments) else {
            return .nothing("The arguments are not valid JSON.")
        }
        func text(_ key: String) -> String? {
            arguments[key]?.string.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        switch kind {
        case .definition:
            guard let name = text("name") else { return .nothing("The name is missing.") }
            return await lookups.definition(of: name, in: text("file"), characterLimit: characterLimit)
        case .search:
            guard let name = text("name") else { return .nothing("The name is missing.") }
            return await lookups.search(for: name, characterLimit: characterLimit)
        case .file:
            guard let path = text("path") else { return .nothing("The path is missing.") }
            guard !SecretFiles.contains(path) else {
                return .nothing("This file may hold secrets, so it cannot be read here.")
            }
            return await lookups.file(at: path, from: max(1, arguments["line"]?.integer ?? 1), characterLimit: characterLimit)
        }
    }
}
