import SwiftUI

/// A name with a smaller line under it, and an icon where one helps.
struct DetailRow: View {
    let title: String
    var detail: String?
    var systemImage: String?
    var detailFont = Font.caption

    var body: some View {
        if let systemImage {
            Label { text } icon: { Image(systemName: systemImage).foregroundStyle(.tint) }
        } else {
            text
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail, !detail.isEmpty {
                Text(detail).font(detailFont).foregroundStyle(.secondary)
            }
        }
    }
}
