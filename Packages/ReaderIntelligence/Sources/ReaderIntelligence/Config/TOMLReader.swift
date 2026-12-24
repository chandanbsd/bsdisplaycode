import Foundation

/// Reads the outline of a TOML file, its tables with their keys, and the files that its values name.
enum TOMLReader {
    /// Keys whose values are folders or files, whatever they look like. Cargo, Poetry and uv name packages this way.
    private static let pathKeys: Set<String> = ["path", "members", "default-members", "readme", "license-file", "file"]

    static func read(_ source: String, path: String) -> ConfigContents {
        let text = ConfigText(source)
        var contents = ConfigContents(text: text, language: .toml, path: path)
        let spans = TOMLHighlighter.highlight(source)
        contents.color(spans)
        var table: String?
        var key = ""
        for span in spans {
            let range = span.offset..<span.offset + span.length
            switch span.role {
            case .directive:
                let name = text[range].trimmingCharacters(in: CharacterSet(charactersIn: "[] \t"))
                contents.declare(name, at: range, as: .module)
                table = name
            case .identifier:
                key = text[range].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                // A key inside braces belongs to the value of another one.
                let start = text.units[..<range.lowerBound].lastIndex(of: .lineFeed).map { $0 + 1 } ?? 0
                if text.skippingBlanks(from: start) == range.lowerBound {
                    contents.declare(key, at: range, as: .property, in: table)
                }
            case .string where range.count > 2:
                let value = range.lowerBound + 1..<range.upperBound - 1
                let name = text[value]
                if ConfigPath.namesFile(name) || (pathKeys.contains(key) && ConfigPath.isPlain(name)) {
                    contents.refer(toFile: name, at: value)
                }
            default:
                break
            }
        }
        return contents
    }
}
