import Foundation

/// Colors comments, table headers, keys, strings, numbers and booleans in TOML and TOML-shaped lock files.
enum TOMLHighlighter {
    static func highlight(_ source: String) -> [HighlightSpan] {
        var scanner = Scanner(cursor: SourceCursor(source))
        scanner.run()
        return scanner.spans
    }

    private struct Scanner {
        var cursor: SourceCursor
        var spans: [HighlightSpan] = []
        /// Whether nothing but blanks came before the cursor on this line, where a key or table header starts.
        var atLineStart = true

        mutating func run() {
            while let unit = cursor.peek() {
                switch unit {
                case .lineFeed:
                    cursor.advance()
                    atLineStart = true
                    continue
                case .space, .tab, .carriageReturn:
                    cursor.advance()
                    continue
                case .hash:
                    let start = cursor.mark
                    cursor.advance { $0 != .lineFeed }
                    add(.comment, from: start)
                    continue
                case .openBracket where atLineStart:
                    scanTableHeader()
                case .doubleQuote, .singleQuote:
                    scanString(quote: unit)
                case _ where Self.isWord(unit):
                    scanWord()
                default:
                    cursor.advance()
                }
                atLineStart = false
            }
        }

        private mutating func add(_ role: SyntaxRole, from start: SourceCursor.Mark) {
            spans.append(HighlightSpan(cursor.range(from: start), role: role))
        }

        private mutating func scanTableHeader() {
            let start = cursor.mark
            var end = start.index
            while let unit = cursor.peek(), unit != .lineFeed, unit != .hash {
                cursor.advance()
                if !unit.isBlank && unit != .carriageReturn { end = cursor.index }
            }
            spans.append(HighlightSpan(offset: start.index, length: end - start.index, role: .directive))
        }

        private mutating func scanString(quote: UInt16) {
            let start = cursor.mark
            let isMultiline = cursor.isAt(quote, quote, quote)
            cursor.advance(isMultiline ? 3 : 1)
            while let unit = cursor.peek() {
                if quote == .doubleQuote, unit == .backslash {
                    cursor.advance(2)
                } else if isMultiline, cursor.isAt(quote, quote, quote) {
                    cursor.advance(3)
                    break
                } else if !isMultiline, unit == quote {
                    cursor.advance()
                    break
                } else if !isMultiline, unit == .lineFeed {
                    break
                } else {
                    cursor.advance()
                }
            }
            let next = nextAfterBlanks()
            add(atLineStart && (next == .equals || next == .dot) ? .identifier : .string, from: start)
        }

        private mutating func scanWord() {
            let start = cursor.mark
            cursor.advance { [atLineStart] in Self.isWord($0) || ($0 == .dot && atLineStart) }
            let word = cursor.text(from: start.index)
            let startsWithDigit = word.first?.isNumber == true
            // Inside an inline table a key follows a brace or comma, so it is not at the start of the line.
            if nextAfterBlanks() == .equals, atLineStart || !startsWithDigit {
                add(.identifier, from: start)
            } else if word == "true" || word == "false" {
                add(.keyword, from: start)
            } else if startsWithDigit {
                // Dates and times run on past the first non-word character.
                cursor.advance { Self.isWord($0) || $0 == .colon || $0 == .dot }
                add(.number, from: start)
            }
        }

        private func nextAfterBlanks() -> UInt16? {
            var distance = 0
            while cursor.peek(distance)?.isBlank == true { distance += 1 }
            return cursor.peek(distance)
        }

        private static func isWord(_ unit: UInt16) -> Bool {
            unit.isASCIILetter || unit.isDigit || unit == .underscore || unit == .minus
        }
    }
}
