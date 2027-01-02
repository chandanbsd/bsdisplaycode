import Foundation

/// Mermaid diagrams in rendered Markdown. The app's own scripts draw them in the web view's isolated content world, so
/// the document's scripts stay off and the page's content security policy stays as strict as it was.
enum MarkdownDiagrams {
    /// Name of the message a tap on a diagram posts, with the diagram's SVG.
    static let tapMessage = "diagram"

    /// cmark-gfm renders a fenced block tagged `mermaid` with this class. Quotes in text are always escaped, so a
    /// document cannot contain this by accident outside a code block.
    static func appears(in html: String) -> Bool {
        html.contains(#"class="language-mermaid""#)
    }

    /// The Mermaid script that `Scripts/build-native.sh` copies into the app. It is nil when the build did not put
    /// it there, and every diagram then shows as a code block.
    static let library: String? = Bundle.main.url(forResource: "mermaid.min", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// Defines `readerDiagrams(dark)`. It replaces each Mermaid block with a diagram, or puts a note above the block
    /// when Mermaid cannot draw it, and can run again to draw in the other theme.
    ///
    /// The code block stays in the page, hidden, so the text nodes that the reading position counts stay in place.
    static let script = #"""
        let diagramCount = 0;

        function drawnDiagram(svg) {
            const diagram = document.createElement("div");
            diagram.className = "reader-diagram";
            diagram.setAttribute("role", "button");
            diagram.setAttribute("aria-label", "Diagram. Double-tap to enlarge.");
            diagram.tabIndex = 0;
            diagram.innerHTML = svg;
            diagram.addEventListener("click", () => {
                const drawing = diagram.querySelector("svg");
                if (drawing) webkit.messageHandlers.diagram.postMessage(drawing.outerHTML);
            });
            return diagram;
        }

        // One pass at a time, so a change of appearance during a pass cannot leave a block drawn twice.
        let drawing = Promise.resolve();
        function readerDiagrams(dark) {
            drawing = drawing.then(() => drawDiagrams(dark)).catch(() => {});
            return drawing;
        }

        async function drawDiagrams(dark) {
            const blocks = [...document.querySelectorAll("pre > code.language-mermaid")].map(code => code.parentElement);
            let canDraw = typeof mermaid !== "undefined";
            if (canDraw) {
                try {
                    mermaid.initialize({
                        startOnLoad: false, securityLevel: "strict", suppressErrorRendering: true,
                        theme: dark ? "dark" : "default"
                    });
                } catch (error) {
                    canDraw = false;
                }
            }
            for (const block of blocks) {
                block.readerDiagram?.remove();
                block.readerNote?.remove();
                block.readerDiagram = block.readerNote = null;
                block.style.display = "";

                let svg = null;
                if (canDraw) {
                    const id = "reader-diagram-" + (++diagramCount);
                    try {
                        svg = (await mermaid.render(id, block.textContent)).svg;
                    } catch (error) {
                        svg = null;
                    }
                    // A drawing that failed can leave its work area in the page.
                    document.getElementById(id)?.remove();
                    document.getElementById("d" + id)?.remove();
                }

                if (svg === null) {
                    const note = document.createElement("p");
                    note.className = "reader-diagram-note";
                    note.textContent = "Diagram couldn't be drawn.";
                    block.before(note);
                    block.readerNote = note;
                } else {
                    const diagram = drawnDiagram(svg);
                    block.before(diagram);
                    block.style.display = "none";
                    block.readerDiagram = diagram;
                }
            }
        }
        """#
}
