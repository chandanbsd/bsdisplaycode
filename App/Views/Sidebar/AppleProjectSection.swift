import SwiftUI
import ReaderIntelligence

/// Xcode targets and schemes, Swift packages, pods and build settings.
struct AppleProjectSection: View {
    let summary: AppleProjectSummary

    var body: some View {
        if !summary.isEmpty {
            Section("Project") {
                ForEach(summary.xcodeProjects, id: \.filePath) { project in
                    ForEach(project.targets) { SidebarLabel($0.name, systemImage: "hammer") }
                }
                ForEach(summary.schemes, id: \.self) { SidebarLabel($0, systemImage: "slider.horizontal.3") }
                ForEach(summary.packagePins) { pin in
                    SidebarLabel(pin.identity, detail: pin.version ?? pin.branch, systemImage: "shippingbox")
                }
                ForEach(summary.cocoaPods) { SidebarLabel($0.name, detail: $0.version, systemImage: "shippingbox") }
                ForEach(summary.swiftPackages, id: \.filePath) { package in
                    ManifestButton(path: package.filePath, title: package.name, systemImage: "swift")
                }
                ForEach(summary.workspaceReferences, id: \.self) { SidebarLabel($0, systemImage: "folder") }
                ForEach(summary.xcconfigs, id: \.filePath) { config in
                    ManifestButton(path: config.filePath, systemImage: "gearshape")
                }
            }
        }
    }
}
