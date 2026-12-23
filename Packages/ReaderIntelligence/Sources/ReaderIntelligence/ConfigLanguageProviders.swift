import Foundation

/// Lightweight theme-matched syntax highlighters for `.xcconfig`, JSON, and XML/plist files.
public enum ConfigHighlighter {
    public static func highlight(source: String, language: LanguageID) -> [SourceHighlightSpan] {
        switch language {
        case .xcconfig:
            highlightXCConfig(source)
        case .json, .assetCatalog, .stringCatalog:
            highlightJSON(source)
        case .maven, .xml, .plist, .stringsDict, .entitlements, .privacyManifest, .xcodeScheme, .xcodeWorkspace, .storyboard, .xib, .coreDataModel:
            highlightXML(source)
        default:
            []
        }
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
