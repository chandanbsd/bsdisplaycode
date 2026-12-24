import Foundation

/// Reads systemd units and the units that Podman's Quadlet makes them from: sections with their settings, and the other
/// units and files that they name.
enum UnitFileReader {
    /// What Podman makes from a file. `web.container` becomes `web.service`, and `data.volume` `data-volume.service`.
    static let quadletKinds = ["container", "kube", "pod", "volume", "network", "image", "build"]
    static let systemdKinds = ["service", "socket", "timer", "target", "mount", "automount", "path", "slice"]

    static func read(_ source: String, path: String) -> ConfigContents {
        let text = ConfigText(source)
        var contents = ConfigContents(text: text, language: .unitFile, path: path)
        contents.color(LineHighlighter.ini(source))
        var section: String?
        var isContinued = false
        var start = 0
        while start < text.count {
            let end = text.lineEnd(from: start)
            let line = text.trimmed(start..<end)
            defer {
                isContinued = !line.isEmpty && text[line.upperBound - 1] == .backslash
                start = (text.units[end...].firstIndex(of: .lineFeed) ?? text.count) + 1
            }
            guard let first = text[line.lowerBound], !line.isEmpty, first != .hash, first != .ascii(";") else { continue }
            if first == .openBracket {
                section = text[line].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                contents.declare(section ?? "", at: line, as: .module)
                continue
            }
            var value = line
            if !isContinued {
                guard let equals = text.units[line].firstIndex(of: .equals) else { continue }
                contents.declare(text[text.trimmed(line.lowerBound..<equals)], at: text.trimmed(line.lowerBound..<equals), as: .property, in: section)
                value = equals + 1..<line.upperBound
            }
            follow(value, into: &contents)
        }
        return contents
    }

    /// The words of a value that name a unit or a file: `data.volume:/var/lib/data`, or `EnvironmentFile=./web.env`.
    private static func follow(_ value: Range<Int>, into contents: inout ConfigContents) {
        let separators: Set<UInt16> = [.space, .tab, .ascii(","), .equals, .doubleQuote]
        var start = value.lowerBound
        while start < value.upperBound {
            let end = contents.text.units[start..<value.upperBound].firstIndex(where: separators.contains) ?? value.upperBound
            defer { start = end + 1 }
            // `-` in front of a file says that it can be missing.
            let first = contents.text[start] == .minus ? start + 1 : start
            guard first < end else { continue }
            let name = ConfigPath.host(ofVolume: contents.text[first..<end])
            if isUnit(name) || ConfigPath.namesFile(name) { contents.refer(toFile: name, at: first..<first + name.utf16.count) }
        }
    }

    static func isUnit(_ name: String) -> Bool {
        let kind = (name as NSString).pathExtension
        return (quadletKinds + systemdKinds).contains(kind) && !name.contains("/") && name.first?.isLetter == true
    }

    /// The names of the files that can define a unit, the most exact first.
    static func files(defining unit: String) -> [String] {
        let path = unit as NSString
        var stem = path.deletingPathExtension
        // `backup@home.timer` runs the template `backup@.timer`.
        if let mark = stem.firstIndex(of: "@") { stem = String(stem[...mark]) }
        var names = [unit, "\(stem).\(path.pathExtension)"]
        guard path.pathExtension == "service" else { return names }
        names += ["container", "kube"].map { "\(stem).\($0)" }
        for kind in quadletKinds.dropFirst(2) where stem.hasSuffix("-\(kind)") { names.append("\(stem.dropLast(kind.count + 1)).\(kind)") }
        return names
    }
}
