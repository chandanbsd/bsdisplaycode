import Foundation

/// The lines a conversation is about, kept with their text so they can be found again after the file has changed.
public struct CodeAnchor: Codable, Hashable, Sendable {
    /// Where the code was when the question was asked, counted from 1.
    public let lines: ClosedRange<Int>
    /// The whole lines, as they were.
    public let code: String
    private let before: String?
    private let after: String?

    public init(lines: ClosedRange<Int>, in source: String) {
        let all = source.lines
        let first = min(max(lines.lowerBound, 1), all.count)
        let last = min(max(lines.upperBound, first), all.count)
        self.lines = first...last
        code = all[(first - 1)..<last].joined(separator: "\n")
        before = first > 1 ? Self.trimmed(all[first - 2]) : nil
        after = last < all.count ? Self.trimmed(all[last]) : nil
    }

    /// Where the same code is now, or `nil` when it was edited or removed. Of several equal places the one between
    /// the same neighbors wins, and then the nearest one.
    public func locate(in source: String) -> ClosedRange<Int>? {
        let all = source.lines.map(Self.trimmed)
        let wanted = code.lines.map(Self.trimmed)
        guard wanted.count <= all.count else { return nil }
        // A line such as `}` is everywhere, so it says nothing without its neighbors.
        let isTelling = wanted.joined().filter { $0.isLetter || $0.isNumber }.count >= 4
        var best: (start: Int, neighbors: Int, distance: Int)?
        for start in 0...(all.count - wanted.count) where all[start] == wanted[0] {
            guard all[start..<(start + wanted.count)].elementsEqual(wanted) else { continue }
            let end = start + wanted.count
            let neighbors = ((start > 0 ? all[start - 1] : nil) == before ? 1 : 0)
                + ((end < all.count ? all[end] : nil) == after ? 1 : 0)
            guard isTelling || neighbors == 2 else { continue }
            let distance = abs(start + 1 - lines.lowerBound)
            if let best, (best.neighbors, -best.distance) >= (neighbors, -distance) { continue }
            best = (start, neighbors, distance)
        }
        return best.map { ($0.start + 1)...($0.start + wanted.count) }
    }

    private static func trimmed(_ line: Substring) -> String {
        line.trimmingCharacters(in: .whitespaces)
    }
}
