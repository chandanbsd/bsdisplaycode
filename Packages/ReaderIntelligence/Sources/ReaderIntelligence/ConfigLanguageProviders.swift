import Foundation

/// Lightweight theme-matched syntax highlighters for `.xcconfig`, JSON, and XML/plist files.
public enum ConfigHighlighter {
    public static func highlight(source: String, language: LanguageID) -> [SourceHighlightSpan] {
        switch language {
        case .xcconfig:
            highlightXCConfig(source)
        case .json, .assetCatalog, .stringCatalog:
            highlightJSON(source)
        case .toml, .lockfile:
            highlightTOML(source)
        case .text:
            highlightRequirements(source)
        case .ini:
            highlightINI(source)
        case .maven, .xml, .plist, .stringsDict, .entitlements, .privacyManifest, .xcodeScheme, .xcodeWorkspace, .storyboard, .xib, .coreDataModel:
            highlightXML(source)
        default:
            []
        }
    }

    /// Comments, table headers, keys, strings, numbers and booleans in TOML and TOML-shaped lock files.
    private static func highlightTOML(_ source: String) -> [SourceHighlightSpan] {
        var spans: [SourceHighlightSpan] = []
        let chars = Array(source.utf16)
        var i = 0
        var lineStart = true
        func add(_ start: Int, _ end: Int, _ kind: String) {
            if end > start { spans.append(SourceHighlightSpan(offset: start, length: end - start, kind: kind)) }
        }
        func isWordChar(_ u: UInt16) -> Bool {
            (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F || u == 0x2D
        }
        while i < chars.count {
            let c = chars[i]
            if c == 0x0A { lineStart = true; i += 1; continue }
            if c == 0x20 || c == 0x09 || c == 0x0D { i += 1; continue }
            if c == 0x23 {
                let start = i
                while i < chars.count && chars[i] != 0x0A { i += 1 }
                add(start, i, "comment")
                continue
            }
            if lineStart && c == 0x5B {
                let start = i
                while i < chars.count && chars[i] != 0x0A && chars[i] != 0x23 { i += 1 }
                var end = i
                while end > start && (chars[end - 1] == 0x20 || chars[end - 1] == 0x09 || chars[end - 1] == 0x0D) { end -= 1 }
                add(start, end, "directive")
                lineStart = false
                continue
            }
            if c == 0x22 || c == 0x27 {
                let start = i
                let triple = i + 2 < chars.count && chars[i + 1] == c && chars[i + 2] == c
                i += triple ? 3 : 1
                while i < chars.count {
                    if c == 0x22 && chars[i] == 0x5C { i += 2; continue }
                    if triple {
                        if chars[i] == c, i + 2 < chars.count, chars[i + 1] == c, chars[i + 2] == c { i += 3; break }
                    } else {
                        if chars[i] == c { i += 1; break }
                        if chars[i] == 0x0A { break }
                    }
                    i += 1
                }
                i = min(i, chars.count)
                // A quoted key is followed by `=`.
                var look = i
                while look < chars.count, chars[look] == 0x20 || chars[look] == 0x09 { look += 1 }
                let isKey = lineStart && look < chars.count && (chars[look] == 0x3D || chars[look] == 0x2E)
                add(start, i, isKey ? "identifier" : "string")
                lineStart = false
                continue
            }
            if isWordChar(c) {
                let start = i
                while i < chars.count && (isWordChar(chars[i]) || chars[i] == 0x2E && lineStart) { i += 1 }
                let word = String(decoding: chars[start..<i], as: UTF16.self)
                var look = i
                while look < chars.count, chars[look] == 0x20 || chars[look] == 0x09 { look += 1 }
                let beforeEquals = look < chars.count && chars[look] == 0x3D
                if lineStart && beforeEquals || (beforeEquals && !word.first!.isNumber) {
                    add(start, i, "identifier")
                } else if word == "true" || word == "false" {
                    add(start, i, "keyword")
                } else if word.first?.isNumber == true {
                    // Dates and times run on past the first non-word character.
                    while i < chars.count, chars[i] == 0x3A || chars[i] == 0x2E || isWordChar(chars[i]) { i += 1 }
                    add(start, i, "number")
                }
                lineStart = false
                continue
            }
            lineStart = false
            i += 1
        }
        return spans
    }

    /// `requirements.txt` style files: comments, options, package names and version specifiers.
    private static func highlightRequirements(_ source: String) -> [SourceHighlightSpan] {
        var spans: [SourceHighlightSpan] = []
        let ns = source as NSString
        var offset = 0
        while offset < ns.length {
            var end = 0
            var contentsEnd = 0
            ns.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            let range = NSRange(location: offset, length: contentsEnd - offset)
            let line = ns.substring(with: range)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                spans.append(SourceHighlightSpan(offset: range.location, length: range.length, kind: "comment"))
            } else if trimmed.hasPrefix("-") {
                spans.append(SourceHighlightSpan(offset: range.location, length: range.length, kind: "directive"))
            } else if let first = line.firstIndex(where: { $0.isLetter || $0.isNumber }) {
                let leading = (line[..<first] as NSString).length
                var cursor = leading
                let lineNS = line as NSString
                while cursor < lineNS.length {
                    let u = lineNS.character(at: cursor)
                    let isName = (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F || u == 0x2D || u == 0x2E
                    if !isName { break }
                    cursor += 1
                }
                spans.append(SourceHighlightSpan(offset: range.location + leading, length: cursor - leading, kind: "identifier"))
                if let hash = line.range(of: " #") {
                    let start = (line[..<hash.lowerBound] as NSString).length
                    spans.append(SourceHighlightSpan(offset: range.location + start, length: range.length - start, kind: "comment"))
                }
            }
            if end <= offset { break }
            offset = end
        }
        return spans
    }

    /// `setup.cfg` and `.ini`: comments, `[section]` headers and keys.
    private static func highlightINI(_ source: String) -> [SourceHighlightSpan] {
        var spans: [SourceHighlightSpan] = []
        let ns = source as NSString
        var offset = 0
        while offset < ns.length {
            var end = 0
            var contentsEnd = 0
            ns.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            let range = NSRange(location: offset, length: contentsEnd - offset)
            let line = ns.substring(with: range)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") || trimmed.hasPrefix(";") {
                spans.append(SourceHighlightSpan(offset: range.location, length: range.length, kind: "comment"))
            } else if trimmed.hasPrefix("[") {
                spans.append(SourceHighlightSpan(offset: range.location, length: range.length, kind: "directive"))
            } else if !line.hasPrefix(" "), !line.hasPrefix("\t"), let separator = line.firstIndex(where: { $0 == "=" || $0 == ":" }) {
                let keyLength = (line[..<separator] as NSString).length
                if keyLength > 0 { spans.append(SourceHighlightSpan(offset: range.location, length: keyLength, kind: "identifier")) }
            }
            if end <= offset { break }
            offset = end
        }
        return spans
    }

    private static func highlightXCConfig(_ source: String) -> [SourceHighlightSpan] {
        var spans: [SourceHighlightSpan] = []
        let ns = source as NSString
        var offset = 0
        while offset < ns.length {
            var end = 0
            var contentsEnd = 0
            ns.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            let lineRange = NSRange(location: offset, length: contentsEnd - offset)
            let line = ns.substring(with: lineRange)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") {
                spans.append(SourceHighlightSpan(offset: lineRange.location, length: lineRange.length, kind: "comment"))
            } else if trimmed.hasPrefix("#include") {
                spans.append(SourceHighlightSpan(offset: lineRange.location, length: lineRange.length, kind: "directive"))
            } else if let eq = line.range(of: "=") {
                let keyLen = (line[..<eq.lowerBound] as NSString).length
                if keyLen > 0 {
                    spans.append(SourceHighlightSpan(offset: lineRange.location, length: keyLen, kind: "identifier"))
                }
                if let comment = line.range(of: "//") {
                    let cStart = lineRange.location + (line[..<comment.lowerBound] as NSString).length
                    let cLen = lineRange.length - (line[..<comment.lowerBound] as NSString).length
                    spans.append(SourceHighlightSpan(offset: cStart, length: cLen, kind: "comment"))
                }
            }
            if end <= offset { break }
            offset = end
        }
        return spans
    }

    private static func highlightJSON(_ source: String) -> [SourceHighlightSpan] {
        let pattern = #"("(?:\\.|[^"\\])*")(\s*:)?|\b(true|false|null)\b|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = source as NSString
        var spans: [SourceHighlightSpan] = []
        for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            if match.range(at: 1).location != NSNotFound {
                let isKey = match.range(at: 2).location != NSNotFound
                spans.append(SourceHighlightSpan(
                    offset: match.range(at: 1).location,
                    length: match.range(at: 1).length,
                    kind: isKey ? "identifier" : "string"
                ))
            } else if match.range(at: 3).location != NSNotFound {
                spans.append(SourceHighlightSpan(offset: match.range.location, length: match.range.length, kind: "keyword"))
            } else {
                spans.append(SourceHighlightSpan(offset: match.range.location, length: match.range.length, kind: "number"))
            }
        }
        return spans
    }

    private static func highlightXML(_ source: String) -> [SourceHighlightSpan] {
        let pattern = #"(<!--[\s\S]*?-->)|(</?[A-Za-z_][A-Za-z0-9_.:-]*)|("(?:[^"\\]|\\.)*")"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = source as NSString
        var spans: [SourceHighlightSpan] = []
        for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            if match.range(at: 1).location != NSNotFound {
                spans.append(SourceHighlightSpan(offset: match.range(at: 1).location, length: match.range(at: 1).length, kind: "comment"))
            } else if match.range(at: 2).location != NSNotFound {
                spans.append(SourceHighlightSpan(offset: match.range(at: 2).location, length: match.range(at: 2).length, kind: "keyword"))
            } else if match.range(at: 3).location != NSNotFound {
                spans.append(SourceHighlightSpan(offset: match.range(at: 3).location, length: match.range(at: 3).length, kind: "string"))
            }
        }
        return spans
    }
}
