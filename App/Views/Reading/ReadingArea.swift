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
            let size = geometry.size
            if let chat = model.chat {
                if model.isSplit, sizeClass != .compact {
                    panes(in: size, chat: chat)
                } else if !model.isSplit, size.width >= Self.sideBySideWidth {
                    let chatWidth = min(max(size.width * 0.38, 320), 480)
                    HStack(spacing: 0) {
                        panes(in: CGSize(width: size.width - chatWidth, height: size.height))
                        ChatPanel(assistant: chat)
                            .frame(width: chatWidth)
                            .overlay(alignment: .leading) { line(isVertical: true) }
                    }
                } else {
                    let chatHeight = size.height * chatShare
                    ZStack(alignment: .bottom) {
                        // Two files keep their places behind the chat. One moves up, so that its code stays in view.
                        panes(in: CGSize(width: size.width, height: model.isSplit ? size.height : size.height - chatHeight))
                            .frame(maxHeight: .infinity, alignment: .top)
                        VStack(spacing: 0) {
                            ChatHandle(share: $chatShare, height: size.height)
                            ChatPanel(assistant: chat)
                        }
                        .frame(height: chatHeight)
                    }
                    .coordinateSpace(.named(ChatHandle.space))
                }
            } else {
                panes(in: size)
            }
        }
        .background {
            InterfaceOrientationReader { orientation = $0 }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The panes, with the chat in the place of one of them when it is given.
    private func panes(in area: CGSize, chat: AssistantSession? = nil) -> some View {
        let isLandscape = orientation == .unknown ? area.width > area.height : orientation.isLandscape
        let paneCount: CGFloat = model.isSplit ? 2 : 1
        let size = CGSize(
            width: area.width / (isLandscape ? paneCount : 1), height: area.height / (isLandscape ? 1 : paneCount)
        )
        let layout = isLandscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let coversSecond = chat.map { !$0.isFromSecondPane }
        return layout {
            if let chat, coversSecond == false { ChatPanel(assistant: chat).frame(width: size.width, height: size.height) }
            // One list keeps each pane's view when the panes swap places.
            ForEach([
                coversSecond == false ? nil : model.mainPane, coversSecond == true ? nil : model.secondPane,
            ].compactMap { $0 }) { pane in
                ReadingPaneView(pane: pane, isSecond: pane.id == model.secondPane?.id)
                    .frame(width: size.width, height: size.height)
                    .clipped()
            }
            if let chat, coversSecond == true { ChatPanel(assistant: chat).frame(width: size.width, height: size.height) }
            if chat == nil, model.isSplit, model.secondPane == nil {
                Label("Open a file or follow a link", systemImage: "doc.text.magnifyingglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: size.width, height: size.height)
            }
        }
        .overlay {
            if model.isSplit { line(isVertical: isLandscape) }
        }
    }

    private func line(isVertical: Bool) -> some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(width: isVertical ? 1 : nil, height: isVertical ? nil : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
