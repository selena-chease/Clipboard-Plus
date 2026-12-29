// Draws the app icon and writes the asset catalog. Usage: swift Scripts/make-icon.swift App/Assets.xcassets
import AppKit

let catalog = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = catalog.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ pixels: Int) -> Data {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil))
    c.setFillColor(color(0x1E4435))
    c.fillPath()

    func slip(_ x: CGFloat, _ y: CGFloat, _ fill: Int, _ flap: Int) {
        let w: CGFloat = 400, h: CGFloat = 480, fold: CGFloat = 116
        c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + w, y: y))
        c.addLine(to: CGPoint(x: x + w, y: y + h - fold)); c.addLine(to: CGPoint(x: x + w - fold, y: y + h))
        c.addLine(to: CGPoint(x: x, y: y + h)); c.closePath()
        c.setFillColor(color(fill)); c.fillPath()
        c.move(to: CGPoint(x: x + w - fold, y: y + h)); c.addLine(to: CGPoint(x: x + w - fold, y: y + h - fold))
        c.addLine(to: CGPoint(x: x + w, y: y + h - fold)); c.closePath()
        c.setFillColor(color(flap)); c.fillPath()
    }
    slip(252, 312, 0x7FAE95, 0x5C8F75)
    slip(362, 222, 0xF6F8F3, 0xE8592B)
    c.setFillColor(color(0x1E4435))
    c.fill(CGRect(x: 534, y: 330, width: 56, height: 220))
    c.fill(CGRect(x: 452, y: 412, width: 220, height: 56))
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)@\(scale)x.png"
        try draw(size * scale).write(to: iconset.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let info: [String: Any] = ["version": 1, "author": "xcode"]
try JSONSerialization.data(withJSONObject: ["images": images, "info": info], options: .prettyPrinted).write(to: iconset.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": info], options: .prettyPrinted).write(to: catalog.appendingPathComponent("Contents.json"))
