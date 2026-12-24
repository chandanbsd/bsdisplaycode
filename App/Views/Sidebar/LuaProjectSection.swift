import SwiftUI
import ReaderIntelligence

/// Lua programs, and the packages that rockspecs describe with what they need.
struct LuaProjectSection: View {
    let summary: LuaProjectSummary

    var body: some View {
        if !summary.isEmpty {
            Section("Lua") {
                ForEach(summary.entryPoints) { EntryPointButton(target: $0) }
                ForEach(summary.rockspecs, content: rockspec)
            }
        }
    }

    private func rockspec(_ rockspec: Rockspec) -> some View {
        DisclosureGroup {
            ManifestButton(path: rockspec.id, title: rockspec.id, systemImage: "doc.text")
            ForEach(rockspec.dependencies, id: \.self) { SidebarLabel($0, systemImage: "cube") }
        } label: {
            SidebarLabel(rockspec.package, detail: rockspec.version, systemImage: "shippingbox")
        }
    }
}
