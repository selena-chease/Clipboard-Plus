import ClipboardCore
import SwiftUI
import UniformTypeIdentifiers

/// A paper slip with its top-right corner folded down.
struct SlipShape: InsettableShape {
    var fold: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset), radius = 7 - inset / 2
        var path = Path()
        path.move(to: CGPoint(x: r.minX + radius, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX - fold, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY + fold))
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: radius)
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> SlipShape { SlipShape(fold: fold, inset: inset + amount) }
}

struct FoldedCorner: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + 4, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - 4), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

struct ClipCard: View {
    let clip: Clip
    let index: Int
    let size: CGSize
    let isCompact: Bool
    @Environment(AppModel.self) private var model
    @State private var isDropTarget = false

    private var isSelected: Bool { model.selection.contains(clip.id) }
    private var fold: CGFloat { isCompact ? 16 : 22 }

    var body: some View {
        VStack(spacing: 0) {
            ClipContent(clip: clip, isCompact: isCompact)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            if !isCompact || model.renamingClip == clip.id { footer }
        }
        .frame(width: size.width, height: size.height)
        .background(Theme.slip)
        .clipShape(SlipShape(fold: fold))
        .overlay(alignment: .topTrailing) {
            FoldedCorner().fill(clip.kind.tint).frame(width: fold, height: fold)
        }
        .overlay(SlipShape(fold: fold).strokeBorder(isSelected ? Theme.accent : Theme.line, lineWidth: isSelected ? 3 : 1))
        .overlay(alignment: .leading) {
            if isDropTarget { Theme.accent.frame(width: 4).offset(x: -8) }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.paste([clip]) }
        .simultaneousGesture(TapGesture().onEnded { model.click(clip) })
        .onDrag {
            model.dragged = model.group(for: clip).map(\.id)
            return model.itemProvider(for: clip)
        }
        .onDrop(of: [.clip], isTargeted: model.currentBoard != nil && !model.isSearching ? $isDropTarget : nil) { _ in
            model.dropClips(before: clip)
            return true
        }
        .contextMenu { ClipMenu(clip: clip) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(clip.kind.label), \(clip.displayTitle ?? String(clip.text.prefix(80)))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.paste([clip]) }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if let icon = AppIcons.icon(for: clip.sourceID) {
                Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            } else {
                Image(systemName: clip.kind.symbol).font(.system(size: 11)).foregroundStyle(clip.kind.tint)
            }
            if model.renamingClip == clip.id {
                RenameField(text: clip.title ?? "", prompt: "Title") { model.rename(clip, to: $0) }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if let title = clip.title {
                        Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    }
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(age(at: context.date)).font(.system(size: 10.5)).foregroundStyle(Theme.faded)
                    }
                }
                .lineLimit(1)
                .onTapGesture(count: 2) { model.renamingClip = clip.id }
            }
            Spacer(minLength: 0)
            if model.isSearching, let board = model.boards.first(where: { $0.id == clip.boardID }) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.board(board)).frame(width: 9, height: 9).help(board.name)
            }
            if index < 9, model.renamingClip != clip.id {
                Text("\(index + 1)").font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(Theme.faded)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .overlay(alignment: .top) { Theme.line.opacity(0.6).frame(height: 1) }
    }

    private func age(at now: Date) -> String {
        let seconds = now.timeIntervalSince(clip.createdAt)
        let time = seconds < 60 ? "just now" : clip.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
        return [clip.sourceName, time].compactMap { $0 }.joined(separator: ", ")
    }
}

struct ClipContent: View {
    let clip: Clip
    let isCompact: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        switch clip.kind {
        case .text:
            Text(clip.text.prefix(900).trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: isCompact ? 11.5 : 12.5)).lineSpacing(2).foregroundStyle(Theme.ink)
                .padding(EdgeInsets(top: 11, leading: 12, bottom: 4, trailing: 20))
        case .color:
            let color = NSColor(hexText: clip.text) ?? .gray
            Color(nsColor: color).overlay(alignment: .bottomLeading) {
                Text(clip.text).font(.system(size: isCompact ? 13 : 17, weight: .semibold).monospaced())
                    .foregroundStyle(color.isLight ? Color.black : .white).padding(12)
            }
        case .image:
            if let image = model.image(for: clip) {
                Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }.clipped()
            } else {
                placeholder("photo", "Image")
            }
        case .link:
            VStack(alignment: .leading, spacing: 0) {
                if !isCompact, let image = model.image(for: clip) {
                    Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }.clipped()
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(clip.linkTitle ?? host).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(clip.linkTitle == nil ? clip.text : host).font(.system(size: 11)).foregroundStyle(ClipKind.link.tint).lineLimit(isCompact ? 1 : 2)
                }
                .padding(EdgeInsets(top: 10, leading: 12, bottom: 8, trailing: 20))
            }
        case .file:
            let urls = clip.fileURLs
            VStack(alignment: .leading, spacing: 7) {
                if let url = urls.first {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                        .frame(width: isCompact ? 32 : 52, height: isCompact ? 32 : 52)
                    Text(urls.count == 1 ? url.lastPathComponent : "\(urls.count) files")
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                    if !isCompact {
                        Text(urls.count == 1 ? url.deletingLastPathComponent().path : urls.map(\.lastPathComponent).joined(separator: ", "))
                            .font(.system(size: 11)).foregroundStyle(Theme.faded).lineLimit(3)
                    }
                }
            }
            .padding(12)
        }
    }

    private var host: String { URL(string: clip.text)?.host() ?? clip.text }

    private func placeholder(_ symbol: String, _ label: String) -> some View {
        Label(label, systemImage: symbol).foregroundStyle(Theme.faded).padding(12)
    }
}

struct RenameField: View {
    @State var text: String
    let prompt: String
    let commit: (String) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink)
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onSubmit { commit(text) }
    }
}

struct ClipMenu: View {
    let clip: Clip
    @Environment(AppModel.self) private var model

    var body: some View {
        let clips = model.group(for: clip)
        Button("Paste\(model.targetApp?.localizedName.map { " to \($0)" } ?? "")") { model.paste(clips) }
        Button("Paste as Plain Text") { model.paste(clips, plain: true) }
        Button("Copy") { model.copy(clips) }
        if clips.allSatisfy({ $0.kind == .image }) {
            Button("Paste as Image File") { model.transferImagesAsFiles(clips, paste: true) }
            Button("Copy as Image File") { model.transferImagesAsFiles(clips, paste: false) }
        }
        Button("Add to Queue") { model.startQueue(with: clips) }
        Divider()
        Menu("Add to Board") {
            ForEach(model.boards) { board in
                Button(board.name) { model.pin(clips, to: board) }.disabled(clips.allSatisfy { $0.boardID == board.id })
            }
            Divider()
            Button("New Board") { model.createBoard(with: clips) }
        }
        if clips.contains(where: { $0.boardID != nil }) { Button("Remove from Board") { model.unpin(clips) } }
        if model.isSearching, clips.count == 1 {
            Button("Show in \(clip.inHistory ? "History" : model.boards.first { $0.id == clip.boardID }?.name ?? "Board")") { model.jumpToList(of: clip) }
        }
        Divider()
        if clips.count == 1 {
            Button("Preview") { model.select(clip.id); model.isPreviewing = true }
            if clip.kind != .file { Button("Edit") { model.windows?.openEditor(for: clip) } }
            Button("Rename") { model.renamingClip = clip.id }
        }
        if clips.contains(where: { $0.kind == .link || $0.kind == .file }) { Button("Open") { model.open(clips) } }
        Button("Share…") { model.windows?.share(clips) }
        Divider()
        Button("Delete", role: .destructive) { model.delete(clips) }
    }
}

extension AppModel {
    func itemProvider(for clip: Clip) -> NSItemProvider {
        let provider: NSItemProvider
        switch clip.kind {
        case .link: provider = URL(string: clip.text).map { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider(object: clip.text as NSString)
        case .file: provider = clip.fileURLs.first.map { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider()
        case .image:
            provider = NSItemProvider()
            if let blob = (try? store.blobs(clip.id))?.first(where: { UTType($0.type)?.conforms(to: .image) == true }) {
                provider.suggestedName = clip.title ?? "Image"
                provider.registerDataRepresentation(forTypeIdentifier: blob.type, visibility: .all) { $0(blob.data, nil); return nil }
                provider.registerFileRepresentation(forTypeIdentifier: blob.type, fileOptions: [], visibility: .all) { completion in
                    do {
                        let record = ClipRecord(clip: clip, blobs: [blob])
                        let files = try PasteboardIO.exportImageFiles(record, to: AppEnvironment.dataDirectory.appendingPathComponent("Temporary Image Exports", isDirectory: true))
                        completion(files.first, false, nil)
                    } catch { completion(nil, false, error) }
                    return nil
                }
            }
        case .text, .color:
            provider = NSItemProvider()
            if let rtf = (try? store.blobs(clip.id))?.first(where: { $0.type == UTType.rtf.identifier }) {
                provider.registerDataRepresentation(forTypeIdentifier: rtf.type, visibility: .all) { $0(rtf.data, nil); return nil }
            }
            provider.registerObject(clip.text as NSString, visibility: .all)
        }
        provider.registerDataRepresentation(forTypeIdentifier: UTType.clip.identifier, visibility: .ownProcess) {
            $0(Data(clip.id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }
}
