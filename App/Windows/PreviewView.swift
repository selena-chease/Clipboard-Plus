import ClipboardCore
import Quartz
import SwiftUI
import WebKit

struct PreviewView: View {
    let clip: Clip
    @Environment(AppModel.self) private var model
    @State private var record: ClipRecord?
    @State private var extracted: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: clip.kind.symbol).foregroundStyle(clip.kind.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(clip.displayTitle ?? clip.kind.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(details).font(.system(size: 11)).foregroundStyle(Theme.faded).lineLimit(1)
                }
                Spacer()
                if clip.kind == .image {
                    Button(extracted == nil ? "Show text" : "Show image") {
                        extracted = extracted == nil ? clip.recognizedText ?? "No text found in this image." : nil
                    }
                }
                if clip.kind == .link || clip.kind == .file { Button("Open") { model.open([clip]) } }
                if clip.kind != .file { Button("Edit") { model.windows?.openEditor(for: clip) } }
                Button("Rename") { model.isPreviewing = false; model.renamingClip = clip.id }
                Menu("Add to board") {
                    ForEach(model.boards) { board in Button(board.name) { model.pin([clip], to: board) } }
                }
                .fixedSize()
                Button { model.isPreviewing = false } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Close preview")
            }
            .controlSize(.small).padding(.horizontal, 16).frame(height: 48)
            Theme.line.frame(height: 1)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Theme.ink).background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line))
        .onAppear { record = try? model.store.records([clip.id]).first }
    }

    private var details: String {
        var parts = [clip.sourceName, clip.createdAt.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }
        if clip.kind == .text { parts.append("\(clip.text.count.formatted()) characters") }
        if let data = record.flatMap({ PasteboardIO.imageData($0.blobs) }), clip.kind == .image, let size = ImageTools.pixelSize(data) {
            parts.append("\(Int(size.width)) × \(Int(size.height))")
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var content: some View {
        switch clip.kind {
        case .text:
            if let record { RichText(text: .constant(PasteboardIO.attributedString(record)), isEditable: false) }
        case .image:
            if let extracted {
                RichText(text: .constant(NSAttributedString(string: extracted)), isEditable: false)
            } else if let data = record.flatMap({ PasteboardIO.imageData($0.blobs) }), let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit().padding(16)
            }
        case .link:
            if let url = URL(string: clip.text), url.scheme?.hasPrefix("http") == true { WebPage(url: url) } else { Text(clip.text).textSelection(.enabled) }
        case .file:
            if let url = clip.fileURLs.first, FileManager.default.fileExists(atPath: url.path) { FilePreview(url: url) } else { Text("This file can't be found on this Mac.") }
        case .color:
            let color = (NSColor(hexText: clip.text) ?? .gray).usingColorSpace(.sRGB) ?? .gray
            Color(nsColor: color).overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(clip.text).font(.system(size: 26, weight: .semibold))
                    Text("rgb(\(Int(round(color.redComponent * 255))), \(Int(round(color.greenComponent * 255))), \(Int(round(color.blueComponent * 255))))")
                    Text("hsb(\(Int(round(color.hueComponent * 360))), \(Int(round(color.saturationComponent * 100)))%, \(Int(round(color.brightnessComponent * 100)))%)")
                }
                .monospaced().textSelection(.enabled).foregroundStyle(color.isLight ? Color.black : .white).padding(20)
            }
        }
    }
}

private struct WebPage: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.load(URLRequest(url: url))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    static func dismantleNSView(_ view: WKWebView, coordinator: ()) {
        view.stopLoading()
        view.pauseAllMediaPlayback()
    }
}

private struct FilePreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

struct RichText: NSViewRepresentable {
    @Binding var text: NSAttributedString
    let isEditable: Bool
    var isRich = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isRichText = isRich
        view.isEditable = isEditable
        view.allowsUndo = true
        view.writingToolsBehavior = .complete
        view.textContainerInset = NSSize(width: 14, height: 14)
        view.drawsBackground = false
        // Shows black text as white on a dark window and leaves the text itself as it is.
        view.usesAdaptiveColorMappingForDarkAppearance = true
        scroll.drawsBackground = false
        view.textStorage?.setAttributedString(readable(text))
        view.delegate = context.coordinator
        if isEditable { DispatchQueue.main.async { view.window?.makeFirstResponder(view) } }
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}

    /// Text that names no font would be small.
    private func readable(_ source: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: source)
        let all = NSRange(location: 0, length: result.length)
        result.enumerateAttributes(in: all) { attributes, range, _ in
            if attributes[.font] == nil { result.addAttribute(.font, value: NSFont.systemFont(ofSize: 14), range: range) }
        }
        return result
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: RichText
        init(_ parent: RichText) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.attributedString().copy() as! NSAttributedString
        }
    }
}
