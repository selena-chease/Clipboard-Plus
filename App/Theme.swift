import AppKit
import ClipboardCore
import SwiftUI

enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }

    static let shelf = dynamic(0xDDE6DF, 0x14201C)
    static let rail = dynamic(0xD0DCD3, 0x0F1915)
    static let slip = dynamic(0xFBFCF9, 0x22312B)
    static let line = dynamic(0xB7C6BC, 0x33463E)
    static let ink = dynamic(0x17251F, 0xE9F0EB)
    static let faded = dynamic(0x51645A, 0x9DB1A6)
    static let accent = dynamic(0xD2481C, 0xF47B4A)

    static let boardColors: [Color] = [
        dynamic(0x2F7D5B, 0x58B98D), dynamic(0xD08A12, 0xE8B04B), dynamic(0x3569B5, 0x79A5E6),
        dynamic(0xA8407F, 0xDB82B7), dynamic(0xB23A32, 0xE8766C), dynamic(0x16848C, 0x55BFC6),
        dynamic(0x6D55B0, 0xA591E3), dynamic(0x66717A, 0xA3AEB7),
    ]
    static let boardColorNames = ["Pine", "Amber", "Blue", "Plum", "Brick", "Lagoon", "Violet", "Slate"]

    static func board(_ board: Board) -> Color { boardColors[abs(board.color) % boardColors.count] }
}

extension ClipKind {
    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "drop.halffull"
        }
    }

    var tint: Color {
        switch self {
        case .text: Theme.boardColors[7]
        case .link: Theme.boardColors[2]
        case .image: Theme.boardColors[3]
        case .file: Theme.boardColors[1]
        case .color: Theme.boardColors[5]
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    convenience init?(hexText: String) {
        guard let hex = Classifier.hexColor(hexText), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(hex: value)
    }

    var hexText: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }

    var isLight: Bool {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.6
    }
}

enum AppIcons {
    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let icon = cache[bundleID] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}
