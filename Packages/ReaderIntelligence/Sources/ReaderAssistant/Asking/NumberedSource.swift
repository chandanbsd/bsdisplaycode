import Foundation

/// Where the lines of a source are once a gutter with line numbers has been written in front of each. Offsets are in
/// UTF-16 units and lines are counted from 1.
public struct NumberedSource: Hashable, Sendable {
    public let lineStarts: [Int]
    /// How many units the gutter adds to each line. It is zero for text without line numbers.
    public let gutterWidth: Int
    private let length: Int

    public init(_ source: String, hasGutter: Bool = true) {
        let source = source as NSString
        var starts = [0]
        var offset = 0
        while offset < source.length {
            var end = 0
            var contentsEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            // The empty line after a final line break counts too, because it is shown.
            if contentsEnd < end { starts.append(end) }
            offset = end
        }
        lineStarts = starts
        length = source.length
        gutterWidth = hasGutter ? String(starts.count).count + 2 : 0
    }

    public func line(at offset: Int) -> Int { max(1, lineStarts.indices.partitioned { lineStarts[$0] > offset }) }

    /// Where a line starts in the text that is shown, with its gutter.
    public func shownStart(ofLine line: Int) -> Int { lineStarts[line - 1] + (line - 1) * gutterWidth }

    /// The line whose gutter is at an offset of the shown text, or `nil` when there is code.
    public func gutterLine(atShown offset: Int) -> Int? {
        let line = shownLine(at: offset)
        return offset - shownStart(ofLine: line) < gutterWidth ? line : nil
    }

    /// The part of the source that a selection in the shown text covers, without the gutters.
    public func sourceRange(ofShown range: NSRange) -> NSRange {
        let start = sourceOffset(ofShown: range.location)
        return NSRange(location: start, length: max(0, sourceOffset(ofShown: NSMaxRange(range)) - start))
    }

    private func sourceOffset(ofShown offset: Int) -> Int {
        let line = shownLine(at: offset)
        return min(length, lineStarts[line - 1] + max(0, offset - shownStart(ofLine: line) - gutterWidth))
    }

    private func shownLine(at offset: Int) -> Int {
        max(1, lineStarts.indices.partitioned { lineStarts[$0] + $0 * gutterWidth > offset })
    }
}

private extension Range<Int> {
    /// The first index for which the test holds, when it holds for all after it, or the end.
    func partitioned(by isAfter: (Int) -> Bool) -> Int {
        var low = lowerBound
        var high = upperBound
        while low < high {
            let middle = (low + high) / 2
            if isAfter(middle) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

public enum SourceNames {
    /// The last part of a name such as `Lexer.IsTrivia` or `std::vector`, which is what a declaration has.
    public static func simple(_ name: String) -> String {
        let name = name.prefix { $0 != "(" && $0 != "<" }
        return name.split { !isPart($0) }.last.map(String.init) ?? ""
    }

    /// The UTF-16 offsets at which a name stands as a whole word.
    public static func offsets(of name: String, in source: String, limit: Int) -> [Int] {
        guard !name.isEmpty else { return [] }
        var offsets: [Int] = []
        var start = source.startIndex
        while offsets.count < limit, let range = source.range(of: name, options: .literal, range: start..<source.endIndex) {
            let isStart = range.lowerBound == source.startIndex || !isPart(source[source.index(before: range.lowerBound)])
            let isEnd = range.upperBound == source.endIndex || !isPart(source[range.upperBound])
            if isStart, isEnd { offsets.append(range.lowerBound.utf16Offset(in: source)) }
            start = range.upperBound
        }
        return offsets
    }

    private static func isPart(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" }
}
