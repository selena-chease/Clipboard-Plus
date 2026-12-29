import AppKit
import ClipboardCore
import SwiftUI

struct EditorView: View {
    let record: ClipRecord?
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @State private var text: NSAttributedString
    @State private var color: Color
    @State private var imageData: Data?

    init(record: ClipRecord?, close: @escaping () -> Void) {
        self.record = record
        self.close = close
        _text = State(initialValue: record.map(PasteboardIO.attributedString) ?? NSAttributedString())
        _color = State(initialValue: Color(nsColor: record.flatMap { NSColor(hexText: $0.clip.text) } ?? .gray))
        _imageData = State(initialValue: record.flatMap { PasteboardIO.imageData($0.blobs) })
    }

    private var kind: ClipKind { record?.clip.kind ?? .text }
    private var isRich: Bool { record?.blobs.contains { $0.type == "public.rtf" } == true }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch kind {
                case .image:
                    if let image = imageData.flatMap(NSImage.init(data:)) { Image(nsImage: image).resizable().scaledToFit().padding(16) }
                case .color:
                    VStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 10).fill(color)
                        HStack {
                            ColorPicker("Color", selection: $color, supportsOpacity: false)
                            Text(NSColor(color).hexText).monospaced().textSelection(.enabled)
                        }
                    }
                    .padding(20)
                default: RichText(text: $text, isEditable: true, isRich: isRich)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                if kind == .image {
                    Button { rotate(clockwise: false) } label: { Label("Rotate left", systemImage: "rotate.left") }
                    Button { rotate(clockwise: true) } label: { Label("Rotate right", systemImage: "rotate.right") }
                }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut("s").buttonStyle(.borderedProminent).tint(Theme.accent)
                    .disabled(kind == .text && text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
        }
    }

    private func rotate(clockwise: Bool) {
        if let rotated = imageData.flatMap({ ImageTools.rotated($0, clockwise: clockwise) }) { imageData = rotated }
    }

    private func save() {
        var blobs: [Blob] = []
        switch kind {
        case .image: if let imageData { blobs = [Blob(type: "public.png", data: rotatedOrOriginal(imageData))] }
        case .color: blobs = [Blob(type: "public.utf8-plain-text", data: Data(NSColor(color).hexText.utf8))]
        default:
            blobs = [Blob(type: "public.utf8-plain-text", data: Data(text.string.utf8))]
            if isRich, let rtf = text.rtf(from: NSRange(location: 0, length: text.length)) { blobs.append(Blob(type: "public.rtf", data: rtf)) }
        }
        if let record {
            model.replaceContents(of: record.clip, with: blobs)
        } else if let new = PasteboardIO.record(blobs: blobs) {
            model.add(new)
        }
        close()
    }

    private func rotatedOrOriginal(_ data: Data) -> Data {
        NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) ?? data
    }
}
