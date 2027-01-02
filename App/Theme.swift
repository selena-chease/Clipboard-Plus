import AppKit
import ClipboardCore
import SwiftUI

enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: (light: CGFloat, dark: CGFloat) = (1, 1)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light).withAlphaComponent(isDark ? alpha.dark : alpha.light)
        })
    }

    static let shelf = dynamic(0xF6F4F3, 0x232326)
    /// Laid over the blurred desktop so that text stays readable on any wallpaper.
    static let veil = dynamic(0xFFFFFF, 0x1C1C1F, alpha: (0.42, 0.6))
    /// The lit rim of the glass.
    static let rim = dynamic(0xFFFFFF, 0xFFFFFF, alpha: (0.7, 0.16))
    /// The pill behind the current list.
    static let pill = dynamic(0x000000, 0xFFFFFF, alpha: (0.08, 0.14))
    static let card = dynamic(0xFFFFFF, 0x2C2C2F)
    static let line = dynamic(0x000000, 0xFFFFFF, alpha: (0.12, 0.15))
    static let ink = dynamic(0x1D1D1F, 0xF5F5F7)
    static let faded = dynamic(0x77777C, 0xA1A1A6)
    @MainActor static var accent: Color { SettingsStyle.accent }

    static let cardRadius: CGFloat = 14
    static let shelfRadius: CGFloat = 25

    /// Boards store an index into this list, so the order must not change.
    static let boardColors: [Color] = [
        dynamic(0x34C759, 0x30D158), dynamic(0xF5BD00, 0xFFD600), dynamic(0x0088FF, 0x0091FF),
        dynamic(0xFF2D55, 0xFF375F), dynamic(0xFF383C, 0xFF4245), dynamic(0x00B5C3, 0x00D2E0),
        dynamic(0x9A4DF0, 0xB565F5), dynamic(0x8E8E93, 0x98989D),
    ]
    static let boardColorNames = ["Green", "Yellow", "Blue", "Pink", "Red", "Teal", "Purple", "Gray"]

    /// New boards take these colors in turn.
    static func newBoardColor(after count: Int) -> Int { [4, 1, 0, 2, 6, 3, 5, 7][count % 8] }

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
        case .text: Theme.boardColors[2]
        case .link: Theme.boardColors[5]
        case .image: Theme.boardColors[4]
        case .file: Theme.boardColors[1]
        case .color: Theme.boardColors[6]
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

    var brightness: CGFloat {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
    }

    var isLight: Bool { brightness > 0.6 }
}

/// The frosted panel behind the shelf and the queue.
struct Glass: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        let side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        view.maskImage = mask
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension View {
    func glassPanel(radius: CGFloat) -> some View {
        background { ZStack { Glass(radius: radius); Theme.veil } }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.rim))
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    // Photos has every color, and Music loses its own when macOS shows dark icons.
    private static var colors = ["com.apple.Photos": NSColor(hex: 0xFF383C), "com.apple.Music": NSColor(hex: 0xFA2D55)]

    static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let icon = cache[bundleID] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }

    /// The color that stands out most in an app's icon.
    static func color(for bundleID: String?) -> NSColor? {
        guard let bundleID, let icon = icon(for: bundleID) else { return nil }
        if let color = colors[bundleID] { return color }
        let color = mainColor(of: icon)
        colors[bundleID] = color
        return color
    }

    private static func mainColor(of icon: NSImage) -> NSColor {
        let side = 40, neutral = NSColor(hex: 0x8E8E93)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return neutral }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        var bins = [(weight: CGFloat, red: CGFloat, green: CGFloat, blue: CGFloat)](repeating: (0, 0, 0, 0), count: 18)
        var solid: CGFloat = 0, brightness: CGFloat = 0
        for x in 0..<side {
            for y in 0..<side {
                guard let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.9 else { continue }
                solid += 1
                brightness += c.brightness
                guard c.saturationComponent > 0.3, c.brightnessComponent > 0.3 else { continue }
                let bin = Int(c.hueComponent * 18) % 18, weight = c.saturationComponent
                bins[bin].weight += weight
                bins[bin].red += c.redComponent * weight
                bins[bin].green += c.greenComponent * weight
                bins[bin].blue += c.blueComponent * weight
            }
        }
        guard solid > 0, let top = bins.max(by: { $0.weight < $1.weight }), top.weight > solid * 0.05 else {
            return solid > 0 && brightness / solid < 0.5 ? NSColor(hex: 0x222226) : neutral
        }
        let color = NSColor(srgbRed: top.red / top.weight, green: top.green / top.weight, blue: top.blue / top.weight, alpha: 1)
        // White text sits on this color.
        let dim = min(1, 0.72 / color.brightness)
        return NSColor(srgbRed: color.redComponent * dim, green: color.greenComponent * dim, blue: color.blueComponent * dim, alpha: 1)
    }
}
