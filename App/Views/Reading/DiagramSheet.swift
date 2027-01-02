import SwiftUI
import WebKit

/// A diagram that the reader tapped in rendered Markdown, as the SVG that Mermaid drew.
struct MarkdownDiagram: Identifiable {
    let id = UUID()
    let svg: String
}

/// A diagram over the whole screen, which the reader can zoom and pan. A tap in Split View shows it over both panes.
struct DiagramSheet: View {
    let diagram: MarkdownDiagram
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DiagramWebView(svg: diagram.svg)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Diagram")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

/// Shows one SVG in a web view that runs no script and loads nothing. The SVG was made on this iPad, and nothing in
/// the sheet can send it anywhere.
private struct DiagramWebView: UIViewRepresentable {
    let svg: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.loadHTMLString(Self.document(svg), baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    private static func document(_ svg: String) -> String {
        """
        <!doctype html>
        <html lang="en">
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=10, user-scalable=yes">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
          <style>
            :root { color-scheme: light dark; }
            body { color: CanvasText; background: Canvas; margin: 0; padding: 16px; }
            /* Mermaid caps the drawing at its natural size, and the sheet is where a small one grows. */
            svg { display: block; width: 100%; max-width: none !important; height: auto; margin: 0 auto; }
          </style>
        </head>
        <body>\(svg)</body>
        </html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        /// Lets the page show itself and nothing else.
        func webView(
            _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            let url = navigationAction.request.url
            return url == nil || url?.absoluteString == "about:blank" ? .allow : .cancel
        }
    }
}
