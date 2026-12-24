import Foundation

// Patterns, which bind names to parts of a value.
extension RustIndexer {
    /// - Parameters:
    ///   - visible: Where the names can be used, in UTF-16 offsets.
    ///   - type: The written type of the whole value.
    ///   - value: The expression the whole value comes from.
    mutating func readPattern(
        _ range: Range<Int>, as kind: RustFileFacts.Binding.Kind, visible: Range<Int>, type: String? = nil,
        value: String? = nil
    ) {
        guard !stack.isLow else { return }
        for alternative in alternatives(in: range) {
            readAlternative(alternative, as: kind, visible: visible, type: type, value: value)
        }
    }

    private func alternatives(in range: Range<Int>) -> [Range<Int>] {
        var parts: [Range<Int>] = []
        var start = range.lowerBound
        while start < range.upperBound {
            let end = list.firstIndex(in: start..<range.upperBound) { list.isAt($0, "|") } ?? range.upperBound
            if end > start { parts.append(start..<end) }
            start = end + 1
        }
        return parts
    }

    private mutating func readAlternative(
        _ range: Range<Int>, as kind: RustFileFacts.Binding.Kind, visible: Range<Int>, type: String?, value: String?
    ) {
        var index = range.lowerBound
        while index < range.upperBound, ["&", "&&", "ref", "mut", "box"].contains(list.text(index)) { index += 1 }
        guard index < range.upperBound else { return }
        // The parts of a value whose type is written are parts of that type.
        let whole = type.map { "<\($0)>" } ?? value

        if list.isAt(index, "(") {
            let close = list.close(of: index, limit: range.upperBound)
            let parts = list.splitAtCommas(index + 1..<max(close, index + 1))
            let isTuple = parts.count > 1 || list.isAt(close - 1, ",")
            for (position, part) in parts.enumerated() {
                readPattern(part, as: kind, visible: visible, value: whole.map { isTuple ? "\($0).\(position)" : $0 })
            }
        } else if list.isAt(index, "[") {
            let close = list.close(of: index, limit: range.upperBound)
            for part in list.splitAtCommas(index + 1..<max(close, index + 1)) {
                readPattern(part, as: kind, visible: visible, value: whole.map { $0 + "[]" })
            }
        } else if isBinding(at: index, limit: range.upperBound) {
            bind(index, as: kind, visible: visible, type: type, value: value)
            if list.isAt(index + 1, "@"), index + 2 < range.upperBound {
                readPattern(index + 2..<range.upperBound, as: kind, visible: visible, type: type, value: value)
            }
        } else if isPathStart(index) {
            readConstructor(index..<range.upperBound, as: kind, visible: visible, value: whole)
        }
    }

    /// A plain name binds, unless it starts with a capital and so names a constant or a unit variant.
    private func isBinding(at index: Int, limit: Int) -> Bool {
        guard list.isIdentifier(index), list.text(index).first?.isUppercase != true else { return false }
        return index + 1 >= limit || list.isAt(index + 1, "@")
    }

    /// `Some(order)`, `Event::Created { id, .. }` or a constant.
    private mutating func readConstructor(
        _ range: Range<Int>, as kind: RustFileFacts.Binding.Kind, visible: Range<Int>, value: String?
    ) {
        let path = readPath(at: range.lowerBound, limit: range.upperBound, as: .identifier)
        guard path.end < range.upperBound else { return }
        let close = list.close(of: path.end, limit: range.upperBound)
        let inner = path.end + 1..<max(close, path.end + 1)
        if list.isAt(path.end, "(") {
            for (position, part) in list.splitAtCommas(inner).enumerated() {
                let content: String? = switch path.text {
                case "Some", "Ok": value.map { $0 + "?" }
                case "Err": value.map { $0 + "!" }
                // Without a value the variant still says what it holds.
                default: "\(value ?? "\(path.text){}")~\(path.text)#\(position)"
                }
                readPattern(part, as: kind, visible: visible, value: content)
            }
        } else if list.isAt(path.end, "{") {
            for part in list.splitAtCommas(inner) {
                var name = part.lowerBound
                while name < part.upperBound, list.isAt(name, "ref") || list.isAt(name, "mut") { name += 1 }
                guard name < part.upperBound, list.isIdentifier(name) else { continue }
                refer(to: name, as: .memberAccess, qualifier: "\(path.text){}.")
                let field = "\(path.text){}.\(list.text(name))"
                if list.isAt(name + 1, ":") {
                    readPattern(name + 2..<part.upperBound, as: kind, visible: visible, value: field)
                } else {
                    bind(name, as: kind, visible: visible, value: field)
                }
            }
        }
    }
}
