import Foundation

/// The part of a file that goes to a model, with line numbers it can refer to.
public struct CodeExcerpt: Codable, Hashable, Sendable {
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

    /// The same code with fewer lines, for a model with less room. The lines in `focus` stay the longest.
    func cut(around focus: ClosedRange<Int>, characterLimit: Int) -> CodeExcerpt {
        guard text.count > characterLimit else { return self }
        let rows = text.split(separator: "\n", omittingEmptySubsequences: false)
        let first = min(max(focus.lowerBound, lines.lowerBound), lines.upperBound) - lines.lowerBound
        let last = min(max(focus.upperBound, lines.lowerBound), lines.upperBound) - lines.lowerBound
        var kept = first...first
        var used = rows[first].count + 1
        func take(_ row: Int) -> Bool {
            guard rows.indices.contains(row), used + rows[row].count + 1 <= characterLimit else { return false }
            used += rows[row].count + 1
            kept = min(kept.lowerBound, row)...max(kept.upperBound, row)
            return true
        }
        while kept.upperBound < last, take(kept.upperBound + 1) {}
        if kept.upperBound >= last {
            var up = true
            var down = true
            while up || down {
                up = up && take(kept.lowerBound - 1)
                down = down && take(kept.upperBound + 1)
            }
        }
        return CodeExcerpt(
            text: rows[kept].map { $0.prefix(characterLimit) }.joined(separator: "\n"),
            lines: (lines.lowerBound + kept.lowerBound)...(lines.lowerBound + kept.upperBound), lineCount: lineCount
        )
    }

    private init(text: String, lines: ClosedRange<Int>, lineCount: Int) {
        self.text = text
        self.lines = lines
        self.lineCount = lineCount
    }

    /// Whether these lines are here with the same text.
    func contains(_ wanted: ClosedRange<Int>, of other: CodeExcerpt) -> Bool {
        func rows(_ excerpt: CodeExcerpt) -> ArraySlice<Substring>? {
            guard excerpt.lines.contains(wanted.lowerBound), excerpt.lines.contains(wanted.upperBound) else { return nil }
            let rows = excerpt.text.split(separator: "\n", omittingEmptySubsequences: false)
            return rows[(wanted.lowerBound - excerpt.lines.lowerBound)...(wanted.upperBound - excerpt.lines.lowerBound)]
        }
        guard let here = rows(self), let there = rows(other) else { return false }
        return here == there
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
