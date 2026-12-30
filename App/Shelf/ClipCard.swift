import ClipboardCore
import SwiftUI
import UniformTypeIdentifiers

struct ClipCard: View {
    let clip: Clip
    let index: Int
    let size: CGSize
    let isCompact: Bool
    @Environment(AppModel.self) private var model
    @State private var isDropTarget = false

    private var isSelected: Bool { model.selection.contains(clip.id) }
    private var headerHeight: CGFloat { isCompact ? 34 : 52 }

    var body: some View {
        let details = model.details(for: clip)
        VStack(spacing: 0) {
            header
            ClipContent(clip: clip, details: details, isCompact: isCompact)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
        .frame(width: size.width, height: size.height)
        .background(details.background.map(Color.init(nsColor:)) ?? Theme.card)
        .overlay(alignment: .bottomTrailing) { if model.showsNumbers, index < 9 { number } }
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.07), radius: 3, y: 1)
        .overlay {
            // Around the card, so it covers none of it.
            RoundedRectangle(cornerRadius: Theme.cardRadius + 3.5, style: .continuous)
                .strokeBorder(Theme.accent, lineWidth: isSelected ? 4 : 0).padding(-3.5)
        }
        .overlay(alignment: .leading) {
            if isDropTarget { Theme.accent.frame(width: 4).clipShape(Capsule()).offset(x: isCompact ? -9 : -14) }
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
        .accessibilityLabel("\(clip.cardLabel), \(clip.displayTitle ?? String(clip.text.prefix(80)))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.paste([clip]) }
    }

    private var header: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                if model.renamingClip == clip.id {
                    RenameField(text: clip.title ?? "", prompt: "Title") { model.rename(clip, to: $0) }
                } else {
                    Text(clip.title ?? clip.cardLabel).font(.system(size: isCompact ? 12.5 : 14.5, weight: .semibold))
                        .onTapGesture(count: 2) { model.renamingClip = clip.id }
                }
                if !isCompact {
                    HStack(spacing: 5) {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(age(at: context.date)).font(.system(size: 11.5)).opacity(0.85)
                        }
                        if model.isSearching, let board = model.boards.first(where: { $0.id == clip.boardID }) {
                            Circle().fill(Theme.board(board)).stroke(.white, lineWidth: 1.5).frame(width: 9, height: 9).help(board.name)
                        }
                    }
                }
            }
            .lineLimit(1)
            Spacer(minLength: headerHeight + 8)
        }
        .foregroundStyle(.white)
        .padding(.leading, 12)
        .frame(height: headerHeight)
        .background(alignment: .trailing) { source }
        .background(AppIcons.color(for: clip.sourceID).map(Color.init(nsColor:)) ?? clip.kind.tint)
        .clipped()
    }

    /// The icon of the app the clip came from, large enough for its tile to fill the header.
    @ViewBuilder private var source: some View {
        if let icon = AppIcons.icon(for: clip.sourceID) {
            let side = headerHeight * 1.5
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: side, height: side)
                .offset(x: side * 0.1).help(clip.sourceName ?? "")
        } else {
            Image(systemName: clip.kind.symbol).font(.system(size: headerHeight * 0.42, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                .frame(width: headerHeight).help(clip.sourceName ?? "")
        }
    }

    private var number: some View {
        Text("\(index + 1)").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
            .frame(width: 22, height: 22).background(.black.opacity(0.55), in: Circle()).padding(8)
    }

    private func age(at now: Date) -> String {
        now.timeIntervalSince(clip.createdAt) < 60 ? "just now" : clip.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .wide))
    }
}

struct ClipContent: View {
    let clip: Clip
    let details: CardDetails
    let isCompact: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        switch clip.kind {
        case .text:
            text.lineSpacing(1.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 26)
                    }
                }
                .padding(EdgeInsets(top: isCompact ? 7 : 12, leading: 12, bottom: isCompact ? 0 : 27, trailing: 12))
                .overlay(alignment: .bottom) {
                    if !isCompact {
                        Text(details.characters == 1 ? "1 character" : "\(details.characters.formatted()) characters").font(.system(size: 11.5))
                            .foregroundStyle(details.background.map { $0.isLight ? Color.black.opacity(0.5) : .white.opacity(0.6) } ?? Theme.faded)
                            .padding(.bottom, 9)
                    }
                }
        case .color:
            let color = NSColor(hexText: clip.text) ?? .gray
            Color(nsColor: color).overlay {
                Text(clip.text).font(.system(size: isCompact ? 14 : 19, weight: .semibold).monospaced())
                    .foregroundStyle(color.isLight ? Color.black.opacity(0.8) : .white)
            }
        case .image:
            if let image = model.image(for: clip) {
                Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }.clipped()
                    .overlay(alignment: .bottom) {
                        if !isCompact, let size = details.pixels {
                            Text(verbatim: "\(Int(size.width)) × \(Int(size.height))").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.9))
                                .padding(.horizontal, 6).frame(height: 18)
                                .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 6)).padding(.bottom, 8)
                        }
                    }
            } else {
                symbol("photo")
            }
        case .link:
            VStack(alignment: .leading, spacing: 0) {
                if !isCompact {
                    if let image = model.image(for: clip) {
                        Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }.clipped()
                    } else {
                        symbol("globe")
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(clip.linkTitle ?? address).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(address).font(.system(size: 11.5)).foregroundStyle(Theme.faded)
                }
                .lineLimit(1).padding(.horizontal, 12).padding(.vertical, isCompact ? 8 : 10)
            }
        case .file:
            let urls = clip.fileURLs
            if let url = urls.first {
                VStack(spacing: isCompact ? 4 : 0) {
                    Spacer(minLength: 0)
                    FileArtwork(url: url, side: isCompact ? 36 : 112)
                    Spacer(minLength: 0)
                    Text(urls.count == 1 ? (["Audio", "Video"].contains(clip.cardLabel) ? url.deletingPathExtension() : url).lastPathComponent : urls.map(\.lastPathComponent).joined(separator: ", "))
                        .font(.system(size: 12)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.bottom, isCompact ? 6 : 10)
            }
        }
    }

    private var text: Text {
        if let rich = details.text { return Text(rich) }
        return Text(clip.text.prefix(900).trimmingCharacters(in: .whitespacesAndNewlines))
            .font(.system(size: isCompact ? 11.5 : 12.5)).foregroundStyle(Theme.ink)
    }

    /// The address as people write it: without the scheme and "www.".
    private var address: String {
        var address = clip.text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "www."] where address.lowercased().hasPrefix(prefix) { address = String(address.dropFirst(prefix.count)) }
        return address.hasSuffix("/") ? String(address.dropLast()) : address
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 40, weight: .light)).foregroundStyle(Theme.faded.opacity(0.7))
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.pill)
    }
}

struct RenameField: View {
    @State var text: String
    let prompt: String
    let commit: (String) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain).font(.system(size: 13, weight: .medium))
            .focused($isFocused)
            .onAppear { isFocused = true }
            // Clicking elsewhere keeps the new name, like in Finder.
            .onChange(of: isFocused) { old, new in if old, !new { commit(text) } }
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
            Button("Show in \(clip.inHistory ? "Clipboard" : model.boards.first { $0.id == clip.boardID }?.name ?? "Board")") { model.jumpToList(of: clip) }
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
