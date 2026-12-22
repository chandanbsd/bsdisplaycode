import SwiftUI
import UIKit
import ReaderIntelligence

/// Visual preview and structured inspector for Apple resource and property-list files.
/// Always read-only and safe; falls back cleanly to Source view when binary media is unavailable.
struct ResourcePreviewView: View {
    let pane: ReadingPane
    let workspace: SourceWorkspace
    @State private var searchText = ""

    private var file: SourceFile { pane.page.location.file }
    private var language: LanguageID? { file.language?.id }

    var body: some View {
        Group {
            switch language {
            case .assetCatalog:
                assetCatalogPreview
            case .stringCatalog:
                stringCatalogPreview
            case .strings:
                legacyStringsPreview
            case .plist, .entitlements, .privacyManifest, .stringsDict:
                plistPreview
            default:
                ContentUnavailableView(
                    "No Preview Available",
                    systemImage: "doc.text",
                    description: Text("Switch to Source to inspect this file.")
                )
            }
        }
    }

    @ViewBuilder
    private var assetCatalogPreview: some View {
        let data = Data(pane.page.source.utf8)
        let info = AppleProjectParsers.parseAssetCatalogContents(data, filePath: file.path)
        let contents = workspace.url(of: file)

        List {
            Section("Asset") {
                LabeledContent("Name", value: info.name)
                LabeledContent("Type", value: assetKindTitle(info.kind))
                LabeledContent("Path", value: file.path)
            }

            if !info.colors.isEmpty {
                Section("Colors") {
                    ForEach(Array(info.colors.enumerated()), id: \.offset) { idx, component in
                        let hex = hexString(component)
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color(red: component.red, green: component.green, blue: component.blue, opacity: component.alpha))
                                .frame(width: 44, height: 44)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Appearance \(idx + 1)")
                                    .font(.headline)
                                Text("\(hex) · α \(String(format: "%.2f", component.alpha))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if !info.imageFiles.isEmpty {
                Section("Images") {
                    ForEach(info.imageFiles, id: \.self) { filename in
                        let imageURL = AppleProjectParsers.assetImageURL(named: filename, beside: contents, root: workspace.root)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(filename)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            if let imageURL, let uiImage = UIImage(contentsOfFile: imageURL.path) {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 240)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
                            } else {
                                Label("Image asset not present in this snapshot", systemImage: "photo")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if info.colors.isEmpty && info.imageFiles.isEmpty {
                Section {
                    Text("No image files or sRGB color components were declared in this Contents.json.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var stringCatalogPreview: some View {
        let entries = AppleProjectParsers.parseStringCatalog(Data(pane.page.source.utf8))
        let filtered = filterLocalizations(entries)
        localizationList(entries: filtered, totalCount: entries.count)
    }

    @ViewBuilder
    private var legacyStringsPreview: some View {
        let locale = (file.folder as NSString).lastPathComponent.replacingOccurrences(of: ".lproj", with: "")
        let entries = AppleProjectParsers.parseLegacyStrings(pane.page.source, locale: locale.isEmpty ? "base" : locale)
        let filtered = filterLocalizations(entries)
        localizationList(entries: filtered, totalCount: entries.count)
    }

    private func localizationList(entries: [LocalizationEntry], totalCount: Int) -> some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView(
                    totalCount == 0 ? "No Strings Found" : "No Matching Keys",
                    systemImage: "globe",
                    description: Text(totalCount == 0 ? "This file contains no readable localization entries." : "Try a different search term.")
                )
            } else {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.key)
                            .font(.headline.monospaced())
                        if entry.translations.isEmpty {
                            Text("No translations yet")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(entry.translations.keys.sorted(), id: \.self) { locale in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(locale)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(minWidth: 44, alignment: .leading)
                                    Text(entry.translations[locale] ?? "")
                                        .font(.subheadline)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .searchable(text: $searchText, prompt: "Filter keys or translations")
    }

    @ViewBuilder
    private var plistPreview: some View {
        let data = Data(pane.page.source.utf8)
        let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        List {
            if let dict = parsed as? [String: Any] {
                ForEach(dict.keys.sorted(), id: \.self) { key in
                    PlistEntryRow(key: key, value: dict[key]!)
                }
            } else if let array = parsed as? [Any] {
                ForEach(Array(array.enumerated()), id: \.offset) { idx, value in
                    PlistEntryRow(key: "[\(idx)]", value: value)
                }
            } else {
                Text("Could not parse this property list structurally. Switch to Source to view raw XML.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func filterLocalizations(_ entries: [LocalizationEntry]) -> [LocalizationEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return entries }
        return entries.filter { entry in
            entry.key.lowercased().contains(query)
                || entry.translations.values.contains { $0.lowercased().contains(query) }
        }
    }

    private func assetKindTitle(_ kind: AppleAssetInfo.Kind) -> String {
        switch kind {
        case .imageSet: "Image Set"
        case .colorSet: "Color Set"
        case .appIconSet: "App Icon Set"
        case .other: "Asset Metadata"
        }
    }

    private func hexString(_ c: AppleColorComponent) -> String {
        let r = Int((max(0, min(1, c.red)) * 255).rounded())
        let g = Int((max(0, min(1, c.green)) * 255).rounded())
        let b = Int((max(0, min(1, c.blue)) * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

private struct PlistEntryRow: View {
    let key: String
    let value: Any

    var body: some View {
        if let dict = value as? [String: Any] {
            DisclosureGroup {
                ForEach(dict.keys.sorted(), id: \.self) { childKey in
                    PlistEntryRow(key: childKey, value: dict[childKey]!)
                }
            } label: {
                LabeledContent(key, value: "\(dict.count) items")
                    .font(.subheadline)
            }
        } else if let array = value as? [Any] {
            DisclosureGroup {
                ForEach(Array(array.enumerated()), id: \.offset) { idx, item in
                    PlistEntryRow(key: "[\(idx)]", value: item)
                }
            } label: {
                LabeledContent(key, value: "\(array.count) items")
                    .font(.subheadline)
            }
        } else {
            LabeledContent {
                Text(stringValue(value))
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            } label: {
                Text(key)
                    .font(.subheadline)
            }
        }
    }

    private func stringValue(_ raw: Any) -> String {
        switch raw {
        case let bool as Bool: bool ? "true" : "false"
        case let num as NSNumber: num.stringValue
        case let str as String: str
        case let data as Data: "\(data.count) bytes"
        case let date as Date: date.formatted()
        default: String(describing: raw)
        }
    }
}
