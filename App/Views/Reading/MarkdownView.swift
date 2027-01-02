import SwiftUI
import WebKit

/// Rendered Markdown in a web view that runs none of the document's own scripts and loads nothing from the network.
/// Mermaid blocks are drawn by the app's own scripts, in a content world the document cannot see.
struct MarkdownView: UIViewRepresentable {
    /// Marks links to other files of the workspace.
    static let documentScheme = "reader-doc"

    let pane: ReadingPane
    let routesLocalLinks: Bool
    let onLink: (URL) -> Void
    let onDiagram: (MarkdownDiagram) -> Void

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var colorScheme

    private var page: ReadingPage { pane.page }

    func makeCoordinator() -> Coordinator {
        Coordinator(pane: pane, onLink: onLink, onDiagram: onDiagram)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let userContent = configuration.userContentController
        // The handler is held weakly, because the web view would otherwise keep its own coordinator alive.
        userContent.add(WeakMessageHandler(context.coordinator), contentWorld: .defaultClient, name: "readingPosition")
        userContent.add(
            WeakMessageHandler(context.coordinator), contentWorld: .defaultClient, name: MarkdownDiagrams.tapMessage
        )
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
        coordinator.onDiagram = onDiagram
        coordinator.routesLocalLinks = routesLocalLinks
        let isDark = colorScheme == .dark
        let changedAppearance = coordinator.isDark != isDark
        coordinator.isDark = isDark
        guard coordinator.page != page.id || coordinator.textSize != textSize else {
            if changedAppearance { coordinator.drawDiagrams(in: view) }
            return
        }
        coordinator.page = page.id
        coordinator.textSize = textSize

        let fontSize = UIFontMetrics(forTextStyle: .body).scaledValue(for: 17, compatibleWith: view.traitCollection)
        var base = URLComponents()
        base.scheme = Self.documentScheme
        base.host = "source"
        base.path = "/" + page.file.path
        coordinator.document = base.url
        let html = page.markdown?.html ?? "<p>This Markdown document could not be rendered.</p>"
        coordinator.hasDiagrams = MarkdownDiagrams.appears(in: html)
        coordinator.isLoaded = false
        installScripts(in: view, drawsDiagrams: coordinator.hasDiagrams)
        coordinator.navigation = view.loadHTMLString(Self.document(html, fontSize: fontSize), baseURL: base.url)
    }

    /// The scripts run in order at the end of each page: the reading position, and for a page with diagrams Mermaid
    /// and the script that draws them. The reading position counts the page's text before any diagram is drawn.
    private func installScripts(in view: WKWebView, drawsDiagrams: Bool) {
        let userContent = view.configuration.userContentController
        userContent.removeAllUserScripts()
        func add(_ source: String) {
            userContent.addUserScript(WKUserScript(
                source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
            ))
        }
        add(Self.positionScript)
        guard drawsDiagrams else { return }
        if let library = MarkdownDiagrams.library { add(library) }
        add(MarkdownDiagrams.script)
    }

    private static func document(_ html: String, fontSize: CGFloat) -> String {
        """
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
            .reader-diagram { margin: 1em 0; -webkit-user-select: none; -webkit-tap-highlight-color: transparent; }
            .reader-diagram svg { display: block; max-width: 100%; height: auto; margin: 0 auto; }
            .reader-diagram-note { margin: 1em 0 -.4em; color: light-dark(#595c63, #a8abb3); font-size: .87em; }
          </style>
        </head>
        <body><article>\(html)</article></body>
        </html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let pane: ReadingPane
        var onLink: (URL) -> Void
        var routesLocalLinks = false
        var page: ReadingPage.ID?
        var document: URL?
        var textSize: DynamicTypeSize?
        var navigation: WKNavigation?
        var onDiagram: (MarkdownDiagram) -> Void
        var isDark = false
        var hasDiagrams = false
        var isLoaded = false

        init(pane: ReadingPane, onLink: @escaping (URL) -> Void, onDiagram: @escaping (MarkdownDiagram) -> Void) {
            self.pane = pane
            self.onLink = onLink
            self.onDiagram = onDiagram
        }

        /// Draws the diagrams of a loaded page in the theme of the current appearance.
        func drawDiagrams(in webView: WKWebView, then finish: (() -> Void)? = nil) {
            guard hasDiagrams, isLoaded else { return }
            webView.callAsyncJavaScript(
                "await readerDiagrams(dark)", arguments: ["dark": isDark], in: nil, in: .defaultClient
            ) { _ in finish?() }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard navigation === self.navigation else { return }
            isLoaded = true
            // Diagrams change the height of the page, so the reading position comes back after they are drawn.
            let restore = { [self] in
                guard navigation === self.navigation else { return }
                let bookmark: Any = pane.position.markdown?.scriptValue ?? NSNull()
                let fragment: Any = pane.page.location.fragment ?? NSNull()
                webView.callAsyncJavaScript(
                    "readerRestore(bookmark, fragment)", arguments: ["bookmark": bookmark, "fragment": fragment],
                    in: nil, in: .defaultClient, completionHandler: nil
                )
            }
            if hasDiagrams { drawDiagrams(in: webView, then: restore) } else { restore() }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == MarkdownDiagrams.tapMessage {
                if let svg = message.body as? String { onDiagram(MarkdownDiagram(svg: svg)) }
            } else if let bookmark = MarkdownBookmark(message: message.body) {
                pane.position.markdown = bookmark
            }
        }

        /// Lets the page show itself and nothing else. A link that was tapped goes to the reader, except one to a
        /// heading of this document, which the page scrolls to on its own.
        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else { return .cancel }
            guard navigationAction.navigationType == .linkActivated else {
                return url.scheme == MarkdownView.documentScheme || url.absoluteString == "about:blank" ? .allow : .cancel
            }
            let isInDocument = url.fragment() != nil && url.scheme == MarkdownView.documentScheme
                && url.host() == document?.host() && url.path() == document?.path()
            if isInDocument, !routesLocalLinks { return .allow }
            onLink(url)
            return .cancel
        }
    }

    private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
        private weak var handler: (any WKScriptMessageHandler)?

        init(_ handler: any WKScriptMessageHandler) {
            self.handler = handler
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            handler?.userContentController(controller, didReceive: message)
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
