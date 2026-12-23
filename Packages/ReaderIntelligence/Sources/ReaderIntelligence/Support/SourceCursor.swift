import Foundation

/// The UTF-16 code units the lexers test for, by name.
extension UInt16 {
    static let tab: UInt16 = 0x09
    static let lineFeed: UInt16 = 0x0A
    static let formFeed: UInt16 = 0x0C
    static let carriageReturn: UInt16 = 0x0D
    static let space: UInt16 = 0x20
    static let exclamation: UInt16 = 0x21
    static let doubleQuote: UInt16 = 0x22
    static let hash: UInt16 = 0x23
    static let dollar: UInt16 = 0x24
    static let percent: UInt16 = 0x25
    static let ampersand: UInt16 = 0x26
    static let singleQuote: UInt16 = 0x27
    static let openParenthesis: UInt16 = 0x28
    static let closeParenthesis: UInt16 = 0x29
    static let asterisk: UInt16 = 0x2A
    static let plus: UInt16 = 0x2B
    static let minus: UInt16 = 0x2D
    static let dot: UInt16 = 0x2E
    static let slash: UInt16 = 0x2F
    static let zero: UInt16 = 0x30
    static let colon: UInt16 = 0x3A
    static let lessThan: UInt16 = 0x3C
    static let equals: UInt16 = 0x3D
    static let greaterThan: UInt16 = 0x3E
    static let at: UInt16 = 0x40
    static let openBracket: UInt16 = 0x5B
    static let backslash: UInt16 = 0x5C
    static let closeBracket: UInt16 = 0x5D
    static let caret: UInt16 = 0x5E
    static let underscore: UInt16 = 0x5F
    static let backtick: UInt16 = 0x60
    static let openBrace: UInt16 = 0x7B
    static let pipe: UInt16 = 0x7C
    static let closeBrace: UInt16 = 0x7D

    /// A letter by its name in source: `.ascii("x")`.
    static func ascii(_ scalar: Unicode.Scalar) -> UInt16 { UInt16(scalar.value) }

    var isDigit: Bool { self >= 0x30 && self <= 0x39 }

    var isASCIILetter: Bool { (self >= 0x41 && self <= 0x5A) || (self >= 0x61 && self <= 0x7A) }

    var isHexDigit: Bool { isDigit || (self >= 0x41 && self <= 0x46) || (self >= 0x61 && self <= 0x66) }

    /// A space or tab.
    var isBlank: Bool { self == .space || self == .tab }

    /// Any case of the ASCII letters in `letters`, which are written in lower case.
    func isLetter(in letters: String) -> Bool {
        isASCIILetter && letters.utf16.contains(self | 0x20)
    }
}

/// A position in source text that knows its line and column. The hand-written lexers share it, so UTF-16
/// offsets, 1-based lines and 1-based columns mean the same in every language.
struct SourceCursor {
    let units: [UInt16]
    private(set) var index = 0
    private(set) var line = 1
    private(set) var column = 1

    /// Where a token starts, taken before the cursor moves past it.
    struct Mark {
        let index: Int
        let line: Int
        let column: Int
    }

    init(_ source: String) {
        units = Array(source.utf16)
    }

    var isAtEnd: Bool { index >= units.count }
    var mark: Mark { Mark(index: index, line: line, column: column) }

    func peek(_ distance: Int = 0) -> UInt16? {
        let position = index + distance
        return units.indices.contains(position) ? units[position] : nil
    }

    /// Whether the units at the cursor are exactly `expected`.
    func isAt(_ expected: UInt16...) -> Bool {
        guard index + expected.count <= units.count else { return false }
        return expected.indices.allSatisfy { units[index + $0] == expected[$0] }
    }

    /// The number of consecutive `unit`s that start `distance` units after the cursor.
    func runLength(of unit: UInt16, from distance: Int = 0) -> Int {
        var length = 0
        while peek(distance + length) == unit { length += 1 }
        return length
    }

    mutating func advance(_ count: Int = 1) {
        for _ in 0..<count where index < units.count {
            if units[index] == .lineFeed {
                line += 1
                column = 1
            } else {
                column += 1
            }
            index += 1
        }
    }

    mutating func advance(while condition: (UInt16) -> Bool) {
        while index < units.count, condition(units[index]) { advance() }
    }

    func text(from start: Int) -> String {
        String(decoding: units[start..<index], as: UTF16.self)
    }

    func range(from mark: Mark) -> SourceRange {
        SourceRange(offset: mark.index, length: index - mark.index, line: mark.line, column: mark.column)
    }
}
