import AppKit

/// The app icon choices. Classic is the icon the app comes with; the others are drawn here.
enum AppIcon: String, CaseIterable, AppIconChoice {
    case classic, midnight, ocean, sunset, plum, daylight, clipboard, stack

    var title: String { rawValue.capitalized }

    func image(px: Int) -> NSImage? {
        self == .classic ? NSImage(named: "AppIcon") : AppIconArt.image(px: px, draw)
    }

    @MainActor func apply(_ defaults: UserDefaults) {
        AppIconArt.install(rawValue, self == .classic ? nil : { draw() }, defaults: defaults)
    }

    private struct Palette {
        let top, bottom, back, backFold, sheet, fold, plus: NSColor

        init(_ top: Int, _ bottom: Int, back: Int, backFold: Int, sheet: Int, fold: Int, plus: Int) {
            let color = { AppIconArt.color($0) }
            (self.top, self.bottom, self.back, self.backFold) = (color(top), color(bottom), color(back), color(backFold))
            (self.sheet, self.fold, self.plus) = (color(sheet), color(fold), color(plus))
        }
    }

    private var palette: Palette {
        switch self {
        case .classic: Palette(0x1F4435, 0x1F4435, back: 0x81AD97, backFold: 0x548E76, sheet: 0xF6F8F4, fold: 0xE9592E, plus: 0x1F4435)
        case .midnight: Palette(0x2C3454, 0x0B0E1C, back: 0x5A6796, backFold: 0x3C4670, sheet: 0xEEF1FA, fold: 0x4FE3F0, plus: 0x151A30)
        case .ocean: Palette(0x3FB4FF, 0x1260E0, back: 0xA5D8FF, backFold: 0x6DB8F5, sheet: 0xFFFFFF, fold: 0xFFC93C, plus: 0x1260E0)
        case .sunset: Palette(0xFFB340, 0xEE3A6A, back: 0xFFD9A8, backFold: 0xF7AE7D, sheet: 0xFFF9F2, fold: 0x6B3A8C, plus: 0xE03A68)
        case .plum: Palette(0x9A6BF5, 0x4B24A8, back: 0xCDB6FF, backFold: 0xA585EE, sheet: 0xFBF8FF, fold: 0xFF7AB8, plus: 0x4B24A8)
        case .daylight: Palette(0xFFFFFF, 0xDDE3EA, back: 0x9FC3B2, backFold: 0x6FA18B, sheet: 0x1F4435, fold: 0xE9592E, plus: 0xFFFFFF)
        case .clipboard: Palette(0x2FC7A0, 0x0A6B63, back: 0xB9773F, backFold: 0xD7DCE2, sheet: 0xFFFFFF, fold: 0x8C96A3, plus: 0x0A6B63)
        case .stack: Palette(0x3A3F4B, 0x17191F, back: 0xFF9F43, backFold: 0xFF5C7A, sheet: 0xFFFFFF, fold: 0xFF5C7A, plus: 0x23262E)
        }
    }

    private func draw() {
        let colors = palette
        AppIconArt.background(colors.top, colors.bottom)
        switch self {
        case .clipboard: drawClipboard(colors)
        case .stack: drawStack(colors)
        default: drawSheets(colors)
        }
    }

    /// Two sheets with a folded corner, as on the classic icon.
    private func drawSheets(_ colors: Palette) {
        sheet(NSRect(x: 252, y: 312, width: 400, height: 480), colors.back, colors.backFold)
        AppIconArt.shadow(0.22, y: -8, blur: 24) {
            sheet(NSRect(x: 362, y: 222, width: 400, height: 480), colors.sheet, nil)
        }
        sheet(NSRect(x: 362, y: 222, width: 400, height: 480), colors.sheet, colors.fold)
        plus(NSPoint(x: 562, y: 440), 220, 56, colors.plus)
    }

    private func sheet(_ rect: NSRect, _ color: NSColor, _ fold: NSColor?) {
        let corner: CGFloat = 116
        color.setFill()
        polygon([NSPoint(x: rect.minX, y: rect.minY), NSPoint(x: rect.maxX, y: rect.minY), NSPoint(x: rect.maxX, y: rect.maxY - corner),
                 NSPoint(x: rect.maxX - corner, y: rect.maxY), NSPoint(x: rect.minX, y: rect.maxY)]).fill()
        guard let fold else { return }
        fold.setFill()
        polygon([NSPoint(x: rect.maxX - corner, y: rect.maxY), NSPoint(x: rect.maxX, y: rect.maxY - corner),
                 NSPoint(x: rect.maxX - corner, y: rect.maxY - corner)]).fill()
    }

    /// A clipboard with a sheet under its clip.
    private func drawClipboard(_ colors: Palette) {
        AppIconArt.shadow(0.28, y: -12, blur: 28) { fill(NSRect(x: 292, y: 206, width: 440, height: 560), 56, colors.back) }
        fill(NSRect(x: 340, y: 254, width: 344, height: 452), 20, colors.sheet)
        AppIconArt.shadow(0.25, y: -6, blur: 14) { fill(NSRect(x: 402, y: 690, width: 220, height: 104), 36, colors.backFold) }
        fill(NSRect(x: 462, y: 742, width: 100, height: 28), 14, colors.fold)
        plus(NSPoint(x: 512, y: 466), 208, 54, colors.plus)
    }

    /// Three clips, one on top of the other.
    private func drawStack(_ colors: Palette) {
        for (rect, color) in [(NSRect(x: 322, y: 512, width: 380, height: 280), colors.back), (NSRect(x: 282, y: 412, width: 460, height: 300), colors.backFold),
                              (NSRect(x: 242, y: 232, width: 540, height: 380), colors.sheet)] {
            AppIconArt.shadow(0.3, y: -8, blur: 24) { fill(rect, 60, color) }
        }
        plus(NSPoint(x: 512, y: 422), 208, 54, colors.plus)
    }

    private func plus(_ center: NSPoint, _ length: CGFloat, _ width: CGFloat, _ color: NSColor) {
        fill(NSRect(x: center.x - length / 2, y: center.y - width / 2, width: length, height: width), 0, color)
        fill(NSRect(x: center.x - width / 2, y: center.y - length / 2, width: width, height: length), 0, color)
    }

    private func fill(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private func polygon(_ points: [NSPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: points[0])
        points.dropFirst().forEach(path.line(to:))
        path.close()
        return path
    }
}
