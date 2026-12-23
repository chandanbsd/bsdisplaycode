import Foundation

/// Rendered Markdown whose headings can be linked to.
struct MarkdownDocument: Sendable {
    let html: String
    /// The identifiers of its headings.
    let anchors: Set<String>

    /// Gives every heading an identifier the way GitHub does, because cmark renders headings without one.
    init(html: String) {
        var anchors: Set<String> = []
        self.html = html.replacing(#/<h([1-6])>((?s:.*?))<\/h\1>/#) { heading in
            let slug = Self.slug(of: heading.2)
            guard !slug.isEmpty else { return String(heading.0) }
            var anchor = slug
            var suffix = 1
            while !anchors.insert(anchor).inserted {
                anchor = "\(slug)-\(suffix)"
                suffix += 1
            }
            return "<h\(heading.1) id=\"\(anchor)\">\(heading.2)</h\(heading.1)>"
        }
        self.anchors = anchors
    }

    /// Lowercase letters, digits, hyphens and underscores, with a hyphen for each space.
    private static func slug(of heading: Substring) -> String {
        let text = heading.replacing(#/<[^>]*>/#, with: "").replacing(#/&(?:amp|quot|lt|gt|#39);/#, with: "").lowercased()
        let kept = CharacterSet.alphanumerics.union(.nonBaseCharacters).union(CharacterSet(charactersIn: "-_"))
        var slug = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                slug.append("-")
            } else if kept.contains(scalar) {
                slug.append(scalar)
            }
        }
        return String(slug)
    }
}

/// Where a rendered document was scrolled to, as the page's script reports it.
struct MarkdownBookmark {
    /// The text node at the top of the page, the character in it, and its distance from the top. It survives line
    /// wrapping when the width changes. Missing where the page shows no text there.
    struct TextPosition {
        let index: Int
        let offset: Int
        let top: Double
    }

    let scrollY: Double
    let text: TextPosition?

    init?(message: Any) {
        guard let values = message as? [String: Any], let scrollY = values["y"] as? Double else { return nil }
        self.scrollY = scrollY
        text = if let index = values["index"] as? Int, let offset = values["offset"] as? Int, let top = values["top"] as? Double {
            TextPosition(index: index, offset: offset, top: top)
        } else { nil }
    }

    /// The form `readerRestore` takes.
    var scriptValue: [String: Any] {
        var values: [String: Any] = ["y": scrollY]
        if let text {
            values["index"] = text.index
            values["offset"] = text.offset
            values["top"] = text.top
        }
        return values
    }
}
