import Foundation

/// The part of a file that goes to a model, with line numbers it can refer to.
public struct CodeExcerpt: Hashable, Sendable {
    public let text: String
    /// Line numbers, counted from 1.
    public let lines: ClosedRange<Int>
    public let lineCount: Int

    public var isWhole: Bool { lines.count == lineCount }

    /// Takes the lines in `focus`, then lines around them on both sides for as long as they fit. A focus that does not
    /// fit is cut at its end.
    public init(of source: String, around focus: ClosedRange<Int>, characterLimit: Int) {
        self.init(of: source, around: focus, characterLimit: characterLimit, growing: true)
    }

    private init(of source: String, around focus: ClosedRange<Int>, characterLimit: Int, growing: Bool) {
        let all = source.lines
        let first = min(max(focus.lowerBound, 1), all.count)
        let last = min(max(focus.upperBound, first), all.count)
        let gutter = String(all.count).count + 2
        func cost(_ line: Int) -> Int { all[line - 1].count + gutter + 1 }

        var start = first
        var end = first
        var used = cost(first)
        while end < last, used + cost(end + 1) <= characterLimit {
            end += 1
            used += cost(end)
        }
        if growing, end == last {
            var canGrowUp = true
            var canGrowDown = true
            while canGrowUp || canGrowDown {
                canGrowUp = canGrowUp && start > 1 && used + cost(start - 1) <= characterLimit
                if canGrowUp {
                    start -= 1
                    used += cost(start)
                }
                canGrowDown = canGrowDown && end < all.count && used + cost(end + 1) <= characterLimit
                if canGrowDown {
                    end += 1
                    used += cost(end)
                }
            }
        }
        self.init(all, lines: start...end, characterLimit: characterLimit)
    }

    /// Takes as many lines as fit from a line on.
    public init(of source: String, from line: Int, characterLimit: Int) {
        // A focus that does not fit is cut at its end, and one that does fit ends the file.
        self.init(of: source, around: max(1, line)...Int.max, characterLimit: characterLimit, growing: false)
    }

    private init(_ all: [Substring], lines: ClosedRange<Int>, characterLimit: Int) {
        self.lines = lines
        lineCount = all.count
        text = lines.map { line in
            // One endless line, as in minified code, would not fit however few lines are taken.
            "\(line)| \(all[line - 1].prefix(characterLimit))"
        }.joined(separator: "\n")
    }
}

extension String {
    /// The lines of a text, without their line breaks. A text always has at least one.
    var lines: [Substring] {
        var lines = split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // A final line break ends the last line and does not start another.
        if lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }
}
