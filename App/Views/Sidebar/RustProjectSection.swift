import SwiftUI
import ReaderIntelligence

/// Rust programs, and the Cargo packages with their targets, features and dependencies.
struct RustProjectSection: View {
    let session: WorkspaceSession
    @Environment(ReaderModel.self) private var model

    private var summary: RustProjectSummary { session.overview.rust }

    var body: some View {
        if !summary.isEmpty {
            Section("Rust") {
                ForEach(summary.entryPoints) { EntryPointButton(target: $0) }
                ForEach(summary.packages, content: package)
                if summary.packages.contains(where: { !$0.dependencies.isEmpty }) {
                    DependencyDownloadButton(session: session, language: .rust)
                }
                ForEach(summary.toolchains.sorted { $0.key < $1.key }, id: \.key) { path, channel in
                    ManifestButton(path: path, detail: channel, systemImage: "gearshape")
                }
                ForEach(summary.lockFiles) { file in
                    ManifestButton(path: file.path, detail: "\(file.crates.count) crates", systemImage: "lock")
                }
            }
        }
    }

    private func package(_ package: CargoPackage) -> some View {
        DisclosureGroup {
            ManifestButton(path: package.id, title: package.id, systemImage: "doc.text")
            ForEach(summary.targets[package.id] ?? []) { target in
                ManifestButton(path: target.path, title: target.name, detail: description(of: target.kind), systemImage: "target")
            }
            ForEach(package.features.sorted { $0.key < $1.key }, id: \.key) { name, enables in
                SidebarLabel(name, detail: (["feature"] + enables).joined(separator: " · "), systemImage: "switch.2")
            }
            ForEach(package.dependencies) { dependency in
                SidebarLabel(dependency.package, detail: description(of: dependency, in: package), systemImage: "cube")
            }
        } label: {
            SidebarLabel(package.name, detail: description(of: package), systemImage: "shippingbox")
        }
    }

    private func description(of package: CargoPackage) -> String {
        [package.version, package.edition.map { "\($0) edition" }, package.rustVersion.map { "Rust \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func description(of kind: CargoTarget.Kind) -> String {
        switch kind {
        case .library: "library"
        case .binary: "program"
        case .example: "example"
        case .test: "test"
        case .benchmark: "benchmark"
        case .buildScript: "build script"
        }
    }

    private func description(of dependency: CargoDependency, in package: CargoPackage) -> String {
        let version = if dependency.directory != nil {
            "in this workspace"
        } else {
            summary.version(of: dependency, in: package) ?? dependency.requirement.map { "\($0), not pinned" } ?? "not pinned"
        }
        let kind: String? = switch dependency.kind {
        case .normal: nil
        case .development: "development"
        case .build: "build"
        }
        return [version, kind, dependency.isOptional ? "optional" : nil, dependency.target]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// Opens the function where a program starts.
struct EntryPointButton: View {
    let target: NavigationTarget
    @Environment(ReaderModel.self) private var model

    var body: some View {
        Button { Task { await model.open(target) } } label: {
            SidebarLabel(target.title, detail: target.filePath, systemImage: "play")
        }
        .foregroundStyle(.primary)
        .disabled(!model.isIdle)
    }
}
