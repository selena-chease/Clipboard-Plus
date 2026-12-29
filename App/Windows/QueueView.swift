import ClipboardCore
import SwiftUI
import UniformTypeIdentifiers

struct QueueView: View {
    @Environment(AppModel.self) private var model
    @State private var isDropTarget = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Queue").font(.system(size: 14, weight: .semibold))
                Text("\(model.queue.clips.count)").foregroundStyle(Theme.faded).monospacedDigit()
                Spacer()
                Button { model.queue.undo(); model.armQueue() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.queue.canUndo).help("Undo").accessibilityLabel("Undo")
                Menu {
                    Button("Paste All  ⌃⌥⌘V") { model.pasteWholeQueue() }
                    Button("Reverse Order") { model.queue.reverse(); model.armQueue() }
                    Toggle("Paste as Plain Text", isOn: Binding(get: { model.queue.pastesPlainText }, set: { model.queue.pastesPlainText = $0; model.armQueue() }))
                    Divider()
                    Button("Remove All", role: .destructive) { _ = model.queue.takeAll() }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
                Button { model.closeQueue() } label: { Image(systemName: "xmark") }.help("Empty and close").accessibilityLabel("Close queue")
            }
            .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).padding(.horizontal, 14).frame(height: 42).background(Theme.rail)

            if model.queue.clips.isEmpty {
                VStack(spacing: 6) {
                    Text("Copy a few things").font(.system(size: 13, weight: .semibold))
                    Text("Then press ⌘V for each one. They paste in the order you copied them.").font(.system(size: 12)).foregroundStyle(Theme.faded)
                }
                .multilineTextAlignment(.center).padding(24).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.queue.clips) { QueueRow(clip: $0, isNext: $0.id == model.queue.next?.id) }
                    }
                    .padding(10)
                }
            }
            if !DirectPaste.isAllowed {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Without permission, the queue can't see ⌘V. Use Next after each paste.").font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Next") { model.advanceQueue() }.disabled(model.queue.next == nil)
                        Button("Give permission") { model.windows?.openWelcome() }
                    }
                    .controlSize(.small)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.rail)
            }
        }
        .foregroundStyle(Theme.ink).background(Theme.shelf)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(isDropTarget ? Theme.accent : Theme.line, lineWidth: isDropTarget ? 2 : 1))
        .onDrop(of: [.clip, .fileURL, .url, .image, .rtf, .plainText], isTargeted: $isDropTarget) { providers in
            if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.clip.identifier) }) {
                model.startQueue(with: model.clips.filter { model.dragged.contains($0.id) })
            } else {
                Task { await receive(providers) }
            }
            return true
        }
    }

    private func receive(_ providers: [NSItemProvider]) async {
        for provider in providers {
            var blobs: [Blob] = []
            for type in ["public.file-url", "public.utf8-plain-text", "public.rtf", "public.url", "public.png", "public.jpeg", "public.tiff"]
            where provider.registeredTypeIdentifiers.contains(type) {
                let data: Data? = await withCheckedContinuation { continuation in
                    provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in continuation.resume(returning: data) }
                }
                if let data { blobs.append(Blob(type: type, data: data)) }
            }
            guard let record = PasteboardIO.record(blobs: blobs), let clip = try? model.store.add(record) else { continue }
            model.enrich(clip, blobs: blobs)
            model.startQueue(with: [clip])
        }
        model.reload()
    }
}

private struct QueueRow: View {
    let clip: Clip
    let isNext: Bool
    @Environment(AppModel.self) private var model
    @State private var isHovered = false
    @State private var isDropTarget = false

    var body: some View {
        HStack(spacing: 9) {
            if clip.kind == .image, let image = model.image(for: clip) {
                Image(nsImage: image).resizable().scaledToFill().frame(width: 44, height: 32).clipShape(RoundedRectangle(cornerRadius: 4))
            } else if clip.kind == .color, let color = NSColor(hexText: clip.text) {
                RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: color)).frame(width: 20, height: 20)
            } else {
                Image(systemName: clip.kind.symbol).foregroundStyle(clip.kind.tint).frame(width: 20)
            }
            Text(label).font(.system(size: 12.5)).lineLimit(2)
            Spacer(minLength: 0)
            if isHovered {
                Button { model.removeFromQueue(clip) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).accessibilityLabel("Remove")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.slip, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isNext ? Theme.accent : Theme.line, lineWidth: isNext ? 2 : 1))
        .overlay(alignment: .top) { if isDropTarget { Theme.accent.frame(height: 3).offset(y: -5) } }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { model.pasteFromQueue(clip) }
        .onDrag {
            model.dragged = [clip.id]
            return model.itemProvider(for: clip)
        }
        .onDrop(of: [.clip], isTargeted: $isDropTarget) { _ in
            guard let id = model.dragged.first else { return false }
            if model.queue.clips.contains(where: { $0.id == id }) {
                model.queue.move(id, before: clip.id)
                model.armQueue()
            } else {
                model.startQueue(with: model.clips.filter { model.dragged.contains($0.id) })
            }
            return true
        }
        .contextMenu {
            Button("Paste Now") { model.pasteFromQueue(clip) }
            Button("Remove", role: .destructive) { model.removeFromQueue(clip) }
        }
        .accessibilityElement(children: .combine)
    }

    private var label: String {
        if let title = clip.displayTitle { return title }
        if clip.kind == .file { return clip.fileURLs.map(\.lastPathComponent).joined(separator: ", ") }
        return clip.kind == .image ? "Image" : clip.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
