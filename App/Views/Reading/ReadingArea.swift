import SwiftUI

/// How much room the chat and the code beside it need.
enum ChatLayout {
    /// Lines of code wrap too often in less than this.
    private static let codeWidth: CGFloat = 400
    private static let splitCodeWidth: CGFloat = 360

    static func panelWidth(in width: CGFloat) -> CGFloat { min(max(width * 0.36, 320), 420) }

    /// Whether the chat fits beside the code, which is two files next to each other when `isSideBySide`.
    static func fits(in width: CGFloat, isSideBySide: Bool) -> Bool {
        width - panelWidth(in: width) >= (isSideBySide ? 2 * splitCodeWidth : codeWidth)
    }
}

/// One or two reading panes: side by side in landscape, stacked in portrait. The chat is on the right of them, or over
/// them when there is no room for both.
struct ReadingArea: View {
    let orientation: UIInterfaceOrientation
    @Environment(ReaderModel.self) private var model

    var body: some View {
        GeometryReader { geometry in
            let places = places(in: geometry.size)
            ZStack(alignment: .topLeading) {
                // The views stay the same while the chat comes and goes, and only their places change, so that nothing
                // is laid out from scratch.
                ForEach([model.mainPane, model.secondPane].compactMap { $0 }) { pane in
                    let isSecond = pane.id == model.secondPane?.id
                    ReadingPaneView(pane: pane, isSecond: isSecond)
                        .placed(in: isSecond ? places.second : places.main)
                        .accessibilityHidden(places.coversCode)
                }
                if model.isSplit, model.secondPane == nil {
                    Label("Open a file or follow a link", systemImage: "doc.text.magnifyingglass")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .placed(in: places.second)
                }
                if model.isSplit { line(isVertical: places.isLandscape).placed(in: places.divider) }
                chat(in: places).placed(in: CGRect(origin: .zero, size: geometry.size))
            }
        }
    }

    private func chat(in places: Places) -> some View {
        ZStack(alignment: .trailing) {
            if let chat = model.chat {
                ChatPanel(assistant: chat)
                    .overlay(alignment: .leading) { line(isVertical: true) }
                    .frame(width: places.chatWidth)
                    .shadow(color: .black.opacity(places.isOver ? 0.3 : 0), radius: 12)
                    .transition(.move(edge: .trailing))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .animation(.snappy(duration: 0.25), value: model.chat == nil)
    }

    // MARK: - Places

    /// Where everything goes.
    private struct Places {
        var isLandscape: Bool
        var main: CGRect
        var second: CGRect
        /// The line between the panes.
        var divider: CGRect {
            isLandscape ? CGRect(x: second.minX, y: 0, width: 1, height: second.height)
                : CGRect(x: 0, y: second.minY, width: second.width, height: 1)
        }
        var chatWidth: CGFloat
        /// Whether the chat is over the code and not beside it.
        var isOver: Bool
        /// Whether nothing of the code can be seen.
        var coversCode: Bool
    }

    private func places(in size: CGSize) -> Places {
        let isLandscape = orientation == .unknown ? size.width > size.height : orientation.isLandscape
        let fits = ChatLayout.fits(in: size.width, isSideBySide: model.isSplit && isLandscape)
        // What would be left of a narrow window is of no use.
        let chatWidth = !fits && size.width < 560 ? size.width : ChatLayout.panelWidth(in: size.width)
        let isShown = model.chat != nil
        let code = CGRect(x: 0, y: 0, width: isShown && fits ? size.width - chatWidth : size.width, height: size.height)
        let halves = isLandscape ? code.divided(atDistance: code.width / 2, from: .minXEdge)
            : code.divided(atDistance: code.height / 2, from: .minYEdge)
        return Places(
            isLandscape: isLandscape, main: model.isSplit ? halves.slice : code, second: model.isSplit ? halves.remainder : .zero,
            chatWidth: chatWidth, isOver: !fits, coversCode: isShown && chatWidth >= size.width
        )
    }

    private func line(isVertical: Bool) -> some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(width: isVertical ? 1 : nil, height: isVertical ? nil : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private extension View {
    func placed(in place: CGRect) -> some View {
        frame(width: place.width, height: place.height).clipped().offset(x: place.minX, y: place.minY)
    }
}
