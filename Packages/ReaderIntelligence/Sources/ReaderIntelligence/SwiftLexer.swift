import Foundation

/// Token emitted by `SwiftLexer` using UTF-16 code unit offsets matching `NSString` and `UITextView`.
public struct SwiftToken: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case keyword
        case controlKeyword
        case directive
        case attribute
        case macro
        case string
        case number
        case comment
        case docComment
        case identifier
        case backtickIdentifier
        case punctuation
        case newline
    }

    public let kind: Kind
    public let offset: Int
    public let length: Int
    public let line: Int
    public let column: Int
    public let text: String
}

/// Zero-dependency, single-pass Swift lexer supporting nested block comments, raw and multiline
/// strings, string interpolation, compiler directives, attributes, macros, and UTF-16 spans.
public enum SwiftLexer {
    public static let controlKeywords: Set<String> = [
        "break", "case", "catch", "continue", "default", "defer", "do", "else",
        "fallthrough", "for", "guard", "if", "in", "repeat", "return", "switch",
        "throw", "try", "where", "while", "await", "yield", "consume",
    ]

    public static let declarationKeywords: Set<String> = [
        "actor", "as", "associatedtype", "async", "borrowing", "class", "consuming",
        "deinit", "distributed", "enum", "extension", "fileprivate", "final", "func",
        "get", "import", "indirect", "infix", "init", "inout", "internal", "is", "isolated",
        "lazy", "let", "macro", "mutating", "nil", "nonisolated", "nonmutating", "open",
        "operator", "optional", "override", "package", "postfix", "precedencegroup",
        "prefix", "private", "protocol", "public", "rethrows", "required", "self", "Self",
        "sending", "set", "some", "any", "static", "struct", "subscript", "super", "throws",
        "true", "false", "typealias", "unowned", "var", "weak", "willSet", "didSet",
        "convenience", "dynamic", "final", "indirect", "Type", "Protocol",
    ]

    public static func tokenize(_ source: String) -> [SwiftToken] {
        let chars = Array(source.utf16)
        let count = chars.count
        var index = 0
        var line = 1
        var column = 1
        var tokens: [SwiftToken] = []
        var interpolationParenDepths: [Int] = []
        var currentParenDepth = 0

        func slice(_ start: Int, _ end: Int) -> String {
            String(decoding: chars[start..<end], as: UTF16.self)
        }

        func advance(_ n: Int = 1) {
            for _ in 0..<n where index < count {
                let unit = chars[index]
                index += 1
                if unit == 0x0A { // '\n'
                    line += 1
                    column = 1
                } else {
                    column += 1
                }
            }
        }

        func emit(_ kind: SwiftToken.Kind, start: Int, startLine: Int, startCol: Int) {
            tokens.append(SwiftToken(
                kind: kind,
                offset: start,
                length: index - start,
                line: startLine,
                column: startCol,
                text: slice(start, index)
            ))
        }

        func scanString(hashCount: Int, start: Int, startLine: Int, startCol: Int, isContinuation: Bool = false) {
            var multiline = false
            if !isContinuation {
                if index + 2 < count && chars[index] == 0x22 && chars[index + 1] == 0x22 && chars[index + 2] == 0x22 {
                    multiline = true
                    advance(3)
                } else {
                    advance(1)
                }
            }

            while index < count {
                let unit = chars[index]

                // Escape sequence matching hashCount (`\` followed by `hashCount` `#` chars).
                if unit == 0x5C { // '\'
                    var hashes = 0
                    while index + 1 + hashes < count && chars[index + 1 + hashes] == 0x23 {
                        hashes += 1
                    }
                    if hashes == hashCount && index + 1 + hashes < count && chars[index + 1 + hashes] == 0x28 {
                        // Start of string interpolation `\(` or `\#(`
                        advance(2 + hashes)
                        interpolationParenDepths.append(currentParenDepth)
                        currentParenDepth += 1
                        emit(.string, start: start, startLine: startLine, startCol: startCol)
                        return
                    }
                    advance(hashes == hashCount ? min(2 + hashes, count - index) : 1)
                    continue
                }

                if multiline {
                    if index + 2 + hashCount < count
                        && unit == 0x22 && chars[index + 1] == 0x22 && chars[index + 2] == 0x22
                        && (0..<hashCount).allSatisfy({ chars[index + 3 + $0] == 0x23 }) {
                        advance(3 + hashCount)
                        emit(.string, start: start, startLine: startLine, startCol: startCol)
                        return
                    }
                } else {
                    if unit == 0x0A { // Unterminated single-line string stops at newline.
                        emit(.string, start: start, startLine: startLine, startCol: startCol)
                        return
                    }
                    if unit == 0x22 && index + hashCount < count
                        && (0..<hashCount).allSatisfy({ chars[index + 1 + $0] == 0x23 }) {
                        advance(1 + hashCount)
                        emit(.string, start: start, startLine: startLine, startCol: startCol)
                        return
                    }
                }

                advance(1)
            }
            emit(.string, start: start, startLine: startLine, startCol: startCol)
        }

        // Track hash counts for active interpolated strings so closing `)` resumes the right string delimiter.
        var interpolationHashCounts: [Int] = []

        while index < count {
            let start = index
            let startLine = line
            let startCol = column
            let unit = chars[index]

            // Whitespace
            if unit == 0x20 || unit == 0x09 || unit == 0x0D {
                advance(1)
                continue
            }
            if unit == 0x0A {
                advance(1)
                emit(.newline, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Line comment / doc comment
            if unit == 0x2F && index + 1 < count && chars[index + 1] == 0x2F {
                let isDoc = index + 2 < count && chars[index + 2] == 0x2F
                while index < count && chars[index] != 0x0A {
                    advance(1)
                }
                emit(isDoc ? .docComment : .comment, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Nested block comment / doc comment
            if unit == 0x2F && index + 1 < count && chars[index + 1] == 0x2A {
                let isDoc = index + 2 < count && chars[index + 2] == 0x2A
                    && !(index + 3 < count && chars[index + 3] == 0x2F)
                var depth = 1
                advance(2)
                while index < count && depth > 0 {
                    if chars[index] == 0x2F && index + 1 < count && chars[index + 1] == 0x2A {
                        depth += 1
                        advance(2)
                    } else if chars[index] == 0x2A && index + 1 < count && chars[index + 1] == 0x2F {
                        depth -= 1
                        advance(2)
                    } else {
                        advance(1)
                    }
                }
                emit(isDoc ? .docComment : .comment, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Closing parenthesis might resume a string interpolation
            if unit == 0x29 { // ')'
                if let targetDepth = interpolationParenDepths.last, currentParenDepth - 1 == targetDepth {
                    interpolationParenDepths.removeLast()
                    let hashes = interpolationHashCounts.removeLast()
                    currentParenDepth -= 1
                    advance(1)
                    scanString(hashCount: hashes, start: start, startLine: startLine, startCol: startCol, isContinuation: true)
                    continue
                }
                if currentParenDepth > 0 { currentParenDepth -= 1 }
                advance(1)
                emit(.punctuation, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            if unit == 0x28 { // '('
                currentParenDepth += 1
                advance(1)
                emit(.punctuation, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Raw string literal `#"..."#` or directive `#if` / macro `#Preview`
            if unit == 0x23 { // '#'
                var hashes = 0
                while index + hashes < count && chars[index + hashes] == 0x23 {
                    hashes += 1
                }
                if index + hashes < count && chars[index + hashes] == 0x22 {
                    let prevDepth = interpolationParenDepths.count
                    advance(hashes)
                    scanString(hashCount: hashes, start: start, startLine: startLine, startCol: startCol)
                    if interpolationParenDepths.count > prevDepth {
                        interpolationHashCounts.append(hashes)
                    }
                    continue
                }
                if index + 1 < count && isIdentifierStart(chars[index + 1]) {
                    advance(1)
                    while index < count && isIdentifierContinue(chars[index]) {
                        advance(1)
                    }
                    let word = slice(start + 1, index)
                    let directives: Set<String> = [
                        "if", "elseif", "else", "endif", "available", "unavailable",
                        "warning", "error", "sourceLocation", "file", "fileID", "filePath",
                        "line", "column", "function", "dsohandle", "selector", "keyPath",
                    ]
                    emit(directives.contains(word) ? .directive : .macro, start: start, startLine: startLine, startCol: startCol)
                    continue
                }
                advance(1)
                emit(.punctuation, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Standard / multiline string literal
            if unit == 0x22 {
                let prevDepth = interpolationParenDepths.count
                scanString(hashCount: 0, start: start, startLine: startLine, startCol: startCol)
                if interpolationParenDepths.count > prevDepth {
                    interpolationHashCounts.append(0)
                }
                continue
            }

            // Attribute `@MainActor`, `@Observable`, etc.
            if unit == 0x40 && index + 1 < count && isIdentifierStart(chars[index + 1]) {
                advance(1)
                while index < count && isIdentifierContinue(chars[index]) {
                    advance(1)
                }
                emit(.attribute, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Backtick-escaped identifier
            if unit == 0x60 && index + 1 < count && isIdentifierStart(chars[index + 1]) {
                advance(1)
                while index < count && isIdentifierContinue(chars[index]) {
                    advance(1)
                }
                if index < count && chars[index] == 0x60 { advance(1) }
                emit(.backtickIdentifier, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Numeric literal
            if unit >= 0x30 && unit <= 0x39 {
                if unit == 0x30 && index + 1 < count {
                    let next = chars[index + 1]
                    if next == 0x78 || next == 0x58 || next == 0x62 || next == 0x42 || next == 0x6F || next == 0x4F {
                        advance(2)
                    }
                }
                while index < count && isNumberBody(chars[index]) {
                    if (chars[index] == 0x65 || chars[index] == 0x45 || chars[index] == 0x70 || chars[index] == 0x50)
                        && index + 1 < count && (chars[index + 1] == 0x2B || chars[index + 1] == 0x2D) {
                        advance(2)
                    } else if chars[index] == 0x2E && !(index + 1 < count && chars[index + 1] >= 0x30 && chars[index + 1] <= 0x39) {
                        break
                    } else {
                        advance(1)
                    }
                }
                emit(.number, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Identifier or keyword
            if isIdentifierStart(unit) {
                while index < count && isIdentifierContinue(chars[index]) {
                    advance(1)
                }
                let word = slice(start, index)
                if controlKeywords.contains(word) {
                    emit(.controlKeyword, start: start, startLine: startLine, startCol: startCol)
                } else if declarationKeywords.contains(word) {
                    emit(.keyword, start: start, startLine: startLine, startCol: startCol)
                } else {
                    emit(.identifier, start: start, startLine: startLine, startCol: startCol)
                }
                continue
            }

            advance(1)
            emit(.punctuation, start: start, startLine: startLine, startCol: startCol)
        }

        return tokens
    }

    private static func isIdentifierStart(_ unit: UInt16) -> Bool {
        (unit >= 0x41 && unit <= 0x5A) // A-Z
            || (unit >= 0x61 && unit <= 0x7A) // a-z
            || unit == 0x5F // _
            || unit >= 0x80
    }

    private static func isIdentifierContinue(_ unit: UInt16) -> Bool {
        isIdentifierStart(unit) || (unit >= 0x30 && unit <= 0x39) || unit == 0x24 // '$'
    }

    private static func isNumberBody(_ unit: UInt16) -> Bool {
        (unit >= 0x30 && unit <= 0x39)
            || (unit >= 0x41 && unit <= 0x46)
            || (unit >= 0x61 && unit <= 0x66)
            || unit == 0x5F // _
            || unit == 0x2E // .
            || unit == 0x70 || unit == 0x50 // p/P hex float exponent
    }
}
