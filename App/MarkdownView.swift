import SwiftUI
import WebKit

struct MarkdownDocument: Sendable {
    let html: String
    let anchors: Set<String>

    init(html: String) {
        // cmark emits headings without IDs. Assign anchors to its rendered headings.
        let headings = #/<h([1-6])>((?s:.*?))<\/h\1>/#
        let letters = CharacterSet.alphanumerics.union(.nonBaseCharacters)
        var rendered = ""
        var used: Set<String> = []
        var start = html.startIndex
        for match in html.matches(of: headings) {
            let text = match.2.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&(?:amp|quot|lt|gt|#39);", with: "", options: .regularExpression)
                .lowercased()
            let slug = String(text.unicodeScalars.compactMap { scalar -> Character? in
                if CharacterSet.whitespacesAndNewlines.contains(scalar) { return "-" }
                guard letters.contains(scalar) || scalar == "-" || scalar == "_" else { return nil }
                return Character(String(scalar))
            })
            rendered += html[start..<match.range.lowerBound]
            if slug.isEmpty {
                rendered += match.0
            } else {
                var anchor = slug
                var suffix = 1
                while !used.insert(anchor).inserted {
                    anchor = "\(slug)-\(suffix)"
                    suffix += 1
                }
                rendered += "<h\(match.1) id=\"\(anchor)\">\(match.2)</h\(match.1)>"
            }
            start = match.range.upperBound
        }
        rendered += html[start...]
        self.html = rendered
        self.anchors = used
    }
}

struct MarkdownView: UIViewRepresentable {
    let pane: ReadingPane
    let routesLocalLinks: Bool
    let onLink: (URL) -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    private var page: ReadingPage { pane.page }

    func makeCoordinator() -> Coordinator {
        Coordinator(pane: pane, onLink: onLink)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let userContent = configuration.userContentController
        userContent.add(context.coordinator, contentWorld: .defaultClient, name: "readingPosition")
        userContent.addUserScript(WKUserScript(
            source: Self.positionScript, injectionTime: .atDocumentEnd,
            forMainFrameOnly: true, in: .defaultClient
        ))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onLink = onLink
        coordinator.routesLocalLinks = routesLocalLinks
        guard coordinator.page != page.id || coordinator.textSize != textSize else { return }
        coordinator.page = page.id
        coordinator.textSize = textSize

        let fontSize = UIFontMetrics(forTextStyle: .body).scaledValue(for: 17, compatibleWith: view.traitCollection)
        let html = page.markdown?.html ?? "<p>This Markdown document could not be rendered.</p>"
        var base = URLComponents()
        base.scheme = "reader-doc"
        base.host = "source"
        base.path = "/" + page.location.file.path
        coordinator.document = base.url
        coordinator.navigation = view.loadHTMLString("""
        <!doctype html>
        <html lang="en">
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
          <style>
            :root { color-scheme: light dark; }
            body { color: CanvasText; background: Canvas;
              font: \(fontSize)px/1.62 -apple-system, BlinkMacSystemFont, sans-serif; margin: 0; }
            article { max-width: 66ch; margin: 0 auto; padding: 24px clamp(18px, 6vw, 56px) 40px; overflow-wrap: anywhere; }
            h1, h2, h3, h4, h5, h6 { line-height: 1.2; letter-spacing: -0.025em; }
            h1:first-child { margin-top: 0; }
            a { color: light-dark(#0057ae, #81baff); }
            code, pre { font-family: ui-monospace, monospace; font-size: .87em; }
            code { border-radius: .25em; background: light-dark(#f1f2f5, #2b2c31); padding: .12em .3em; }
            pre { background: light-dark(#f1f2f5, #2b2c31); padding: 1em; border-radius: .65em; overflow-x: auto; }
            pre code { padding: 0; }
            blockquote { margin: 1em 0; border-inline-start: 3px solid GrayText; padding-inline-start: 1em; }
            table { display: block; overflow-x: auto; border-collapse: collapse; }
            th, td { border: 1px solid light-dark(#d1d5dc, #44454a); padding: .4em .65em; text-align: start; }
            hr { border: 0; border-bottom: 1px solid light-dark(#d1d5dc, #44454a); }
          </style>
        </head>
        <body><article>\(html)</article></body>
        </html>
        """, baseURL: base.url)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let pane: ReadingPane
        var onLink: (URL) -> Void
        var routesLocalLinks = false
        var page: ReadingPage.ID?
        var document: URL?
        var textSize: DynamicTypeSize?
        var navigation: WKNavigation?

        init(pane: ReadingPane, onLink: @escaping (URL) -> Void) {
            self.pane = pane
            self.onLink = onLink
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard navigation === self.navigation else { return }
            let bookmark: Any = pane.position.markdown as Any? ?? NSNull()
            let fragment: Any = pane.page.location.fragment as Any? ?? NSNull()
            webView.callAsyncJavaScript(
                "readerRestore(bookmark, fragment)", arguments: ["bookmark": bookmark, "fragment": fragment],
                in: nil, in: .defaultClient, completionHandler: nil
            )
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if let bookmark = message.body as? [String: Any] {
                pane.position.markdown = bookmark
            }
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if navigationAction.navigationType == .linkActivated {
                if !routesLocalLinks, url.scheme == "reader-doc", url.host == document?.host,
                   url.path == document?.path, url.fragment != nil {
                    decisionHandler(.allow)
                    return
                }
                onLink(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(url.scheme == "reader-doc" || url.absoluteString == "about:blank" ? .allow : .cancel)
            }
        }
    }

    // Text node offsets survive line wrapping when the pane changes width.
    private static let positionScript = """
        const article = document.querySelector("article");
        const walker = document.createTreeWalker(article, NodeFilter.SHOW_TEXT);
        const nodes = [];
        const indices = new Map();
        while (walker.nextNode()) {
            indices.set(walker.currentNode, nodes.length);
            nodes.push(walker.currentNode);
        }
        let bookmark;
        let width = innerWidth;
        let height = innerHeight;
        let ready = false;

        function readPosition() {
            const x = article.getBoundingClientRect().left + parseFloat(getComputedStyle(article).paddingLeft);
            const range = document.caretRangeFromPoint(x + 1, 1);
            const index = range && indices.get(range.startContainer);
            return index == null
                ? { y: scrollY }
                : { y: scrollY, index, offset: range.startOffset, top: range.getBoundingClientRect().top };
        }

        function restorePosition(position) {
            const node = nodes[position.index];
            if (node) {
                const range = document.createRange();
                range.setStart(node, position.offset);
                range.collapse(true);
                scrollBy(0, range.getBoundingClientRect().top - position.top);
            } else {
                scrollTo(0, position.y);
            }
        }

        function readerRestore(saved, fragment) {
            if (saved) {
                restorePosition(saved);
            } else if (fragment) {
                document.getElementById(fragment)?.scrollIntoView();
            }
            bookmark = saved || readPosition();
            ready = true;
        }

        addEventListener("scroll", () => {
            if (!ready || width !== innerWidth || height !== innerHeight) return;
            bookmark = readPosition();
            webkit.messageHandlers.readingPosition.postMessage(bookmark);
        });
        addEventListener("resize", () => {
            width = innerWidth;
            height = innerHeight;
            if (bookmark) restorePosition(bookmark);
        });
        """
}
