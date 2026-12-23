import SwiftUI

/// One or two reading panes: side by side in landscape, stacked in portrait.
struct ReadingArea: View {
    @Environment(ReaderModel.self) private var model
    @State private var orientation = UIInterfaceOrientation.unknown

    var body: some View {
        GeometryReader { geometry in
            let isLandscape = orientation == .unknown
                ? geometry.size.width > geometry.size.height : orientation.isLandscape
            let paneCount: CGFloat = model.isSplit ? 2 : 1
            let size = CGSize(
                width: geometry.size.width / (isLandscape ? paneCount : 1),
                height: geometry.size.height / (isLandscape ? 1 : paneCount)
            )
            let layout = isLandscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                // One list keeps each pane's view when the panes swap places.
                ForEach([model.mainPane, model.secondPane].compactMap { $0 }) { pane in
                    ReadingPaneView(pane: pane, isSecond: pane.id == model.secondPane?.id)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                }
                if model.isSplit, model.secondPane == nil {
                    Label("Open a file or follow a link", systemImage: "doc.text.magnifyingglass")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: size.width, height: size.height)
                }
            }
            .overlay {
                if model.isSplit { divider(isVertical: isLandscape) }
            }
            .background {
                InterfaceOrientationReader { orientation = $0 }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func divider(isVertical: Bool) -> some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(width: isVertical ? 1 : nil, height: isVertical ? nil : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
