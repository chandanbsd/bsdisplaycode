import SwiftUI
import WebKit

struct MarkdownView: UIViewRepresentable {
    let page: ReadingPage
    let onLink: (URL) -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    func makeCoordinator() -> Coordinator {
        Coordinator(onLink: onLink)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onLink = onLink
        guard coordinator.page != page.id || coordinator.textSize != textSize else { return }
        coordinator.page = page.id
        coordinator.textSize = textSize

        let fontSize = UIFontMetrics(forTextStyle: .body).scaledValue(for: 17, compatibleWith: view.traitCollection)
        let html = page.html ?? "<p>This Markdown document could not be rendered.</p>"
        var base = URLComponents()
        base.scheme = "reader-doc"
        base.host = "source"
        base.path = "/" + page.location.file.path
        coordinator.document = base.url
        view.loadHTMLString("""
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

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onLink: (URL) -> Void
        var page: ReadingPage.ID?
        var document: URL?
        var textSize: DynamicTypeSize?

        init(onLink: @escaping (URL) -> Void) {
            self.onLink = onLink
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
                if url.scheme == "reader-doc", url.path == document?.path, url.fragment != nil {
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
}
