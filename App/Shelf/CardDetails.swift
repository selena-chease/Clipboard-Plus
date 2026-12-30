import AppKit
import ClipboardCore
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// What a card shows besides the clip's own fields. Read once per clip, when its card first appears.
final class CardDetails {
    var text: AttributedString?
    var background: NSColor?
    var pixels: CGSize?
    /// Counting the characters of a long text takes a moment, too long for every redraw.
    var characters = 0
}

extension AppModel {
    static func detailsKey(_ clip: Clip) -> NSString { "\(clip.id) \(clip.fingerprint)" as NSString }

    func details(for clip: Clip) -> CardDetails {
        _ = contentRevision // Redraws the card when this changes.
        let key = Self.detailsKey(clip)
        if let cached = cardDetails.object(forKey: key) { return cached }
        let details = CardDetails()
        if clip.kind == .text { details.characters = clip.text.count }
        if clip.kind == .image, let data = (try? store.blobs(clip.id)).flatMap(PasteboardIO.imageData) {
            details.pixels = ImageTools.pixelSize(data)
        } else if clip.kind == .text, let rtf = (try? store.blobs(clip.id))?.first(where: { $0.type == UTType.rtf.identifier }), rtf.data.count < 300_000 {
            var attributes: NSDictionary?
            if let rich = NSAttributedString(rtf: rtf.data, documentAttributes: &attributes), rich.length > 0 {
                let page = attributes?[NSAttributedString.DocumentAttributeKey.backgroundColor] as? NSColor
                let marked = rich.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor
                // Plain white paper is what a card looks like anyway.
                details.background = [page, marked].compactMap { $0?.usingColorSpace(.sRGB) }.first { $0.alphaComponent > 0.9 && $0.brightness < 0.97 }
                details.text = Self.cardText(rich, on: details.background)
            }
        }
        cardDetails.setObject(details, forKey: key)
        return details
    }

    /// The start of a formatted text, with its fonts and colors, at sizes that suit a card.
    private static func cardText(_ rich: NSAttributedString, on background: NSColor?) -> AttributedString {
        let text = NSMutableAttributedString(attributedString: rich.attributedSubstring(from: NSRange(location: 0, length: min(rich.length, 900))))
        for (pattern, replacement) in [("\u{FFFC}", ""), ("(?m)^[ \\t]*\\t", ""), ("\\t", "  "), ("\\A\\s+", "")] {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in expression.matches(in: text.string, range: NSRange(location: 0, length: text.length)).reversed() {
                text.replaceCharacters(in: match.range, with: replacement)
            }
        }
        var sizes: Set<CGFloat> = [], runs: [(NSRange, [NSAttributedString.Key: Any])] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            sizes.insert((attributes[.font] as? NSFont)?.pointSize ?? 12)
            runs.append((range, attributes))
        }
        var result = AttributedString()
        for (range, attributes) in runs {
            var part = AttributedString((text.string as NSString).substring(with: range))
            let font = attributes[.font] as? NSFont ?? .systemFont(ofSize: 12)
            // Text in a single size carries no hierarchy to keep.
            let size = sizes.count == 1 ? 12.5 : min(max(font.pointSize, 11), 21)
            part.font = cardFont(font, size: size)
            part.foregroundColor = color(attributes[.foregroundColor] as? NSColor, on: background)
            if attributes[.underlineStyle] as? Int ?? 0 != 0 { part.underlineStyle = .single }
            if attributes[.strikethroughStyle] as? Int ?? 0 != 0 { part.strikethroughStyle = .single }
            result += part
        }
        return result
    }

    /// Rich text without a font of its own arrives as Helvetica. The card then uses the system font.
    private static func cardFont(_ font: NSFont, size: CGFloat) -> Font {
        guard font.familyName == nil || font.familyName!.hasPrefix(".") || ["Helvetica", "Helvetica Neue"].contains(font.familyName!) else {
            return Font(NSFont(descriptor: font.fontDescriptor, size: size) ?? .systemFont(ofSize: size))
        }
        let traits = font.fontDescriptor.symbolicTraits
        let base = Font.system(size: size, weight: traits.contains(.bold) ? .semibold : .regular)
        return traits.contains(.italic) ? base.italic() : base
    }

    /// The text's own color, unless it would be hard to see on the card.
    private static func color(_ color: NSColor?, on background: NSColor?) -> Color {
        let color = color?.usingColorSpace(.sRGB)
        if let background {
            let ink: NSColor = background.isLight ? .black : .white
            return Color(nsColor: color.map { abs($0.brightness - background.brightness) > 0.25 ? $0 : ink } ?? ink)
        }
        guard let color, color.brightness > 0.08, color.brightness < 0.95 else { return Theme.ink }
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            if isDark { return color.brightness < 0.4 ? .white : color }
            return color.brightness > 0.75 ? .black : color
        })
    }
}

/// A file's artwork, such as an album cover, or its icon.
struct FileArtwork: View {
    let url: URL
    let side: CGFloat
    @State private var artwork: NSImage?

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
            }
        }
        .frame(width: side, height: side)
        .task(id: url) {
            guard Self.canRead(url) else { return }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 160, height: 160), scale: 2, representationTypes: .thumbnail)
            artwork = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }

    /// Reading these places can make macOS ask for permission, which just showing a card should not do.
    private static func canRead(_ url: URL) -> Bool {
        let home = URL.homeDirectory.path
        let guarded = ["Desktop", "Documents", "Downloads", "Library"].map { "\(home)/\($0)" } + ["/Volumes", "/Network"]
        return !guarded.contains { url.path == $0 || url.path.hasPrefix($0 + "/") }
    }
}

extension Clip {
    /// The word in the card's header.
    var cardLabel: String {
        guard kind == .file else { return kind.label }
        guard fileURLs.count == 1, let url = fileURLs.first else { return "\(fileURLs.count) Files" }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return url.pathExtension.isEmpty && url.hasDirectoryPath ? "Folder" : "File" }
        if type.conforms(to: .audio) { return "Audio" }
        if type.conforms(to: .audiovisualContent) { return "Video" }
        if type.conforms(to: .image) { return "Image" }
        return type.conforms(to: .pdf) ? "PDF" : "File"
    }
}
