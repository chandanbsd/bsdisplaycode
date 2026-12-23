import SwiftUI
import UIKit
import ReaderIntelligence

enum ThemeChoice: String, CaseIterable, Identifiable {
    case system, light, darkPlus, monokai

    static let storageKey = "readerTheme"

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .darkPlus: "VS Code Dark+"
        case .monokai: "Sublime (Monokai)"
        }
    }

    private var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .darkPlus, .monokai: .dark
        }
    }

    /// Sets the appearance on the windows, so sheets and popovers follow and System can take over again.
    @MainActor
    func applyToWindows() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = interfaceStyle }
        }
    }

    func codeTheme(for appearance: ColorScheme) -> CodeTheme {
        switch self {
        case .system: appearance == .dark ? .darkPlus : .light
        case .light: .light
        case .darkPlus: .darkPlus
        case .monokai: .monokai
        }
    }
}

/// The colors of a code page. The values come from `baseline/design-system`.
struct CodeTheme: Equatable {
    let background: UInt32
    let text: UInt32
    let lineNumber: UInt32
    let keyword: UInt32
    let controlKeyword: UInt32
    let directive: UInt32
    let string: UInt32
    let number: UInt32
    let comment: UInt32
    let type: UInt32
    let method: UInt32
    let identifier: UInt32
    var italicTypes = false

    static let light = CodeTheme(
        background: 0xFFFFFF, text: 0x000000, lineNumber: 0x237893,
        keyword: 0x0000FF, controlKeyword: 0xAF00DB, directive: 0x0000FF,
        string: 0xA31515, number: 0x098658, comment: 0x008000,
        type: 0x267F99, method: 0x795E26, identifier: 0x001080
    )

    static let darkPlus = CodeTheme(
        background: 0x1E1E1E, text: 0xD4D4D4, lineNumber: 0x858585,
        keyword: 0x569CD6, controlKeyword: 0xC586C0, directive: 0x569CD6,
        string: 0xCE9178, number: 0xB5CEA8, comment: 0x6A9955,
        type: 0x4EC9B0, method: 0xDCDCAA, identifier: 0x9CDCFE
    )

    static let monokai = CodeTheme(
        background: 0x272822, text: 0xF8F8F2, lineNumber: 0x90908A,
        keyword: 0xF92672, controlKeyword: 0xF92672, directive: 0xF92672,
        string: 0xE6DB74, number: 0xAE81FF, comment: 0x75715E,
        type: 0x66D9EF, method: 0xA6E22E, identifier: 0xF8F8F2,
        italicTypes: true
    )

    func color(for role: SyntaxRole) -> UIColor {
        let value = switch role {
        case .keyword: keyword
        case .controlKeyword: controlKeyword
        case .directive: directive
        case .string: string
        case .number: number
        case .comment: comment
        case .type: type
        case .method: method
        case .identifier: identifier
        case .text: text
        }
        return UIColor(rgb: value)
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
