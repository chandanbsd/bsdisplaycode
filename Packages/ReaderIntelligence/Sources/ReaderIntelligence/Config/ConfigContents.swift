import Foundation

/// The text of a configuration file, by UTF-16 offset.
struct ConfigText {
    let units: [UInt16]
    private let lineStarts: [Int]

    init(_ source: String) {
        let units = Array(source.utf16)
        self.units = units
        lineStarts = [0] + units.indices.filter { units[$0] == .lineFeed }.map { $0 + 1 }
    }

    var count: Int { units.count }
    subscript(index: Int) -> UInt16? { units.indices.contains(index) ? units[index] : nil }
    subscript(range: Range<Int>) -> String { String(decoding: units[range], as: UTF16.self) }

    func sourceRange(_ range: Range<Int>) -> SourceRange {
        // The last line that starts at or before the offset.
        var low = 0
        var high = lineStarts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if lineStarts[middle] <= range.lowerBound { low = middle } else { high = middle }
        }
        return SourceRange(
            offset: range.lowerBound, length: range.count, line: low + 1, column: range.lowerBound - lineStarts[low] + 1
        )
    }

    /// The line at an offset, without the blanks around it.
    func line(at offset: Int) -> String {
        let start = units[..<offset].lastIndex(of: .lineFeed).map { $0 + 1 } ?? 0
        let end = units[offset...].firstIndex(of: .lineFeed) ?? count
        return self[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The first index at or after `start` that is not a space or tab.
    func skippingBlanks(from start: Int) -> Int {
        var index = start
        while self[index]?.isBlank == true { index += 1 }
        return index
    }

    /// The end of the line at `start`, before its line break.
    func lineEnd(from start: Int) -> Int {
        let end = units[min(start, count)...].firstIndex(of: .lineFeed) ?? count
        return end > start && units[end - 1] == .carriageReturn ? end - 1 : end
    }

    /// The part of `range` without blanks and line breaks at its ends.
    func trimmed(_ range: Range<Int>) -> Range<Int> {
        func isSpace(_ index: Int) -> Bool { units[index].isBlank || units[index] == .carriageReturn || units[index] == .lineFeed }
        var (start, end) = (range.lowerBound, range.upperBound)
        while start < end, isSpace(start) { start += 1 }
        while end > start, isSpace(end - 1) { end -= 1 }
        return start..<end
    }
}

/// What a configuration file holds for a reader: its colors, an outline, and the names in it that lead elsewhere.
///
/// Colors and links are made from the file alone, so what can be tapped does not depend on where the file is.
struct ConfigContents {
    let text: ConfigText
    let language: LanguageID
    let path: String
    private(set) var declarations: [SymbolDeclaration] = []
    private(set) var references: [SymbolReference] = []
    private var spans: [HighlightSpan] = []

    init(text: ConfigText, language: LanguageID, path: String) {
        self.text = text
        self.language = language
        self.path = path
    }

    /// The colored text, followed by the names in it that can be tapped, whose colors go on top.
    var highlights: [HighlightSpan] {
        let links = references.map { reference in
            HighlightSpan(reference.range, role: reference.kind == .resourceLiteral ? .string : .identifier, isLink: true)
        }
        return spans.sorted { $0.offset < $1.offset } + links
    }

    mutating func color(_ range: Range<Int>, _ role: SyntaxRole) {
        guard !range.isEmpty else { return }
        spans.append(HighlightSpan(offset: range.lowerBound, length: range.count, role: role))
    }

    mutating func color(_ spans: [HighlightSpan]) { self.spans += spans }

    mutating func declare(_ name: String, at range: Range<Int>, as kind: SymbolKind, in owner: String? = nil, signature: String? = nil) {
        guard !name.isEmpty else { return }
        declarations.append(SymbolDeclaration(
            name: name, kind: kind, language: language, filePath: path, range: text.sourceRange(range), enclosingSymbol: owner,
            signature: signature ?? String(text.line(at: range.lowerBound).prefix(200))
        ))
    }

    /// A name that is declared under `scope`, in this file or in the one that `file` names.
    mutating func refer(to name: String, at range: Range<Int>, in scope: ConfigScope) {
        guard !name.isEmpty, !range.isEmpty else { return }
        references.append(SymbolReference(
            name: name, filePath: path, range: text.sourceRange(range), kind: .identifier, qualifier: scope.rawValue
        ))
    }

    /// A path to a file, relative to this one or to a folder around it.
    mutating func refer(toFile name: String, at range: Range<Int>) {
        guard !name.isEmpty, !range.isEmpty else { return }
        references.append(SymbolReference(name: name, filePath: path, range: text.sourceRange(range), kind: .resourceLiteral))
    }
}

/// Where a name in a configuration file is declared, kept as the qualifier of its reference: `common.yml#services`.
struct ConfigScope: RawRepresentable {
    /// Another file, by its path as written. `nil` for the file that has the name.
    let file: String?
    /// The key that the declaration is under, or `nil` for the top of the file.
    let owner: String?
    /// Whether the last declaration before the name counts, wherever it is, as with a variable.
    let isNearest: Bool

    static let nearest = ConfigScope(file: nil, owner: nil, isNearest: true)
    static let top = ConfigScope(file: nil, owner: nil)

    init(file: String? = nil, owner: String?) {
        self.init(file: file, owner: owner, isNearest: false)
    }

    private init(file: String?, owner: String?, isNearest: Bool) {
        self.file = file
        self.owner = owner
        self.isNearest = isNearest
    }

    init?(rawValue: String) {
        if rawValue == "nearest" {
            self = .nearest
            return
        }
        guard let mark = rawValue.lastIndex(of: "#") else { return nil }
        let (file, owner) = (rawValue[..<mark], rawValue[rawValue.index(after: mark)...])
        self.init(file: file.isEmpty ? nil : String(file), owner: owner.isEmpty ? nil : String(owner))
    }

    var rawValue: String { isNearest ? "nearest" : "\(file ?? "")#\(owner ?? "")" }
}

/// Recognises values that are paths to files, without knowing which files there are.
enum ConfigPath {
    private static let maxLength = 200
    private static let fileExtension = TextPattern(#"^[A-Za-z][A-Za-z0-9_]{0,9}$"#)

    static func namesFile(_ text: String) -> Bool {
        guard text.count <= maxLength, isPlain(text) else { return false }
        if text.hasPrefix("./") || text.hasPrefix("../") { return text.contains { $0 != "." && $0 != "/" } }
        if LanguageRegistry.builtIn.descriptor(forPath: text) != nil { return true }
        let found = (text as NSString).pathExtension
        return text.contains("/") && fileExtension.matches(found) && found != "git"
    }

    /// Whether `text` could be a path, once something else says that it is one.
    static func isPlain(_ text: String) -> Bool {
        guard let first = text.first, !"/~-".contains(first) else { return false }
        return !text.contains { $0.isWhitespace || "*?{}$<>|,;:=@\"'`()[]#%&!\\".contains($0) }
    }

    /// The part of a volume such as `./data:/var/lib/data:ro` that is on the host.
    static func host(ofVolume text: String) -> String { String(text.prefix { $0 != ":" }) }
}
