import SwiftUI

/// One or two reading panes: side by side in landscape, stacked in portrait. The chat goes beside the only pane, over
/// the pane that the question did not come from, or below when the window is narrow.
struct ReadingArea: View {
    /// Narrower than this, code and chat do not fit beside each other.
    private static let sideBySideWidth: CGFloat = 700

    @Environment(ReaderModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var orientation = UIInterfaceOrientation.unknown
    /// How much of the height the chat takes below the code.
    @State private var chatShare: CGFloat = 0.5

    var body: some View {
        GeometryReader { geometry in
            let places = places(in: geometry.size)
            // The views stay the same while the chat comes and goes, and only their places change, so that nothing is
            // laid out from scratch or loses what was typed.
            ZStack(alignment: .topLeading) {
                ForEach([model.mainPane, model.secondPane].compactMap { $0 }) { pane in
                    let isSecond = pane.id == model.secondPane?.id
                    let isCovered = places.covers == (isSecond ? .second : .main)
                    ReadingPaneView(pane: pane, isSecond: isSecond)
                        .placed(in: isSecond ? places.second : places.main)
                        .allowsHitTesting(!isCovered)
                        .accessibilityHidden(isCovered)
                }
                if model.isSplit, model.secondPane == nil {
                    Label("Open a file or follow a link", systemImage: "doc.text.magnifyingglass")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .placed(in: places.second)
                        .accessibilityHidden(places.covers == .second)
                }
                if model.isSplit { line(isVertical: places.isLandscape).placed(in: places.divider) }
                if let chat = model.chat {
                    VStack(spacing: 0) {
                        if places.isBelow { ChatHandle(share: $chatShare, height: geometry.size.height) }
                        ChatPanel(assistant: chat)
                    }
                    .overlay(alignment: .leading) {
                        if !places.isBelow, places.chat.minX > 0 { line(isVertical: true) }
                    }
                    .placed(in: places.chat)
                }
            }
            .coordinateSpace(.named(ChatHandle.space))
        }
        .background {
            InterfaceOrientationReader { orientation = $0 }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Places

    private enum Pane {
        case main
        case second
    }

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
        var chat = CGRect.zero
        /// The pane that the chat hides.
        var covers: Pane?
        /// Whether the chat is under the code, with a handle to change its height.
        var isBelow = false
    }

    private func places(in size: CGSize) -> Places {
        let isLandscape = orientation == .unknown ? size.width > size.height : orientation.isLandscape
        let whole = CGRect(origin: .zero, size: size)
        let halves = isLandscape ? whole.divided(atDistance: size.width / 2, from: .minXEdge)
            : whole.divided(atDistance: size.height / 2, from: .minYEdge)
        var places = Places(
            isLandscape: isLandscape, main: model.isSplit ? halves.slice : whole, second: model.isSplit ? halves.remainder : .zero
        )
        guard let chat = model.chat else { return places }
        if model.isSplit, sizeClass != .compact {
            places.covers = chat.isFromSecondPane ? .main : .second
            places.chat = chat.isFromSecondPane ? places.main : places.second
        } else if !model.isSplit, size.width >= Self.sideBySideWidth {
            (places.chat, places.main) = whole.divided(atDistance: min(max(size.width * 0.38, 320), 480), from: .maxXEdge)
        } else {
            places.isBelow = true
            let (below, above) = whole.divided(atDistance: size.height * chatShare, from: .maxYEdge)
            places.chat = below
            // Two files keep their places behind the chat. One moves up, so that its code stays in view.
            if !model.isSplit { places.main = above }
        }
        return places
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

/// The top edge of the chat below the code, which can be dragged to share the height differently.
private struct ChatHandle: View {
    static let space = "reading-area"
    private static let shares: ClosedRange<CGFloat> = 0.25...0.85

    @Binding var share: CGFloat
    let height: CGFloat

    var body: some View {
        Capsule()
            .fill(Color(uiColor: .tertiaryLabel))
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(Color(uiColor: .systemBackground))
            .overlay(alignment: .top) { Divider() }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space)).onChanged { drag in
                set((height - drag.location.y) / max(height, 1))
            })
            .accessibilityElement()
            .accessibilityLabel("Chat Height")
            .accessibilityValue("\(Int(share * 100)) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: set(share + 0.15)
                case .decrement: set(share - 0.15)
                @unknown default: break
                }
            }
    }

    private func set(_ share: CGFloat) {
        self.share = min(max(share, Self.shares.lowerBound), Self.shares.upperBound)
    }
}
