import SwiftUI
import ReaderIntelligence

/// Go programs, and the modules with what they require.
struct GoProjectSection: View {
    let session: WorkspaceSession

    private var summary: GoProjectSummary { session.overview.go }

    var body: some View {
        if !summary.isEmpty {
            Section("Go") {
                ForEach(summary.entryPoints) { EntryPointButton(target: $0) }
                ForEach(summary.modules, content: module)
                if !summary.modules.isEmpty { DependencyDownloadButton(session: session, language: .go) }
                ForEach(summary.workspaceFiles) { file in
                    ManifestButton(path: file.id, detail: "\(file.folders.count) modules", systemImage: "square.stack.3d.up")
                }
            }
        }
    }

    private func module(_ module: GoModule) -> some View {
        DisclosureGroup {
            ManifestButton(path: module.id, title: module.id, systemImage: "doc.text")
            ForEach(module.requirements) { requirement in
                SidebarLabel(
                    requirement.path,
                    detail: [summary.version(of: requirement, in: module), requirement.isIndirect ? "indirect" : nil]
                        .compactMap { $0 }.joined(separator: " · "),
                    systemImage: "cube"
                )
            }
        } label: {
            SidebarLabel(
                module.path, detail: [module.goVersion.map { "Go \($0)" }, module.toolchain].compactMap { $0 }.joined(separator: " · "),
                systemImage: "shippingbox"
            )
        }
    }
}
