import ClipboardCore
import SwiftUI
import UniformTypeIdentifiers

struct BoardRail: View {
    let isCompact: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row(.history, "History", "clock")
            if model.preferences.showsSuggestions { row(.suggested, "Suggested", "sparkles") }
            ScrollView(.vertical) {
                VStack(spacing: 2) { ForEach(model.boards) { BoardRow(board: $0) } }
            }
            .scrollIndicators(.never)
            .padding(.top, 6)
            HStack {
                Button { model.createBoard() } label: { Label("New board", systemImage: "plus") }
                    .help("New board (⇧⌘N)")
                Spacer()
                if model.pausedUntil != nil {
                    Button { model.resume() } label: { Image(systemName: "pause.circle.fill").foregroundStyle(Theme.accent) }
                        .help("Paused. Click to resume saving copies.").accessibilityLabel("Resume")
                }
            }
            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.faded).padding(.horizontal, 8)
        }
        .padding(EdgeInsets(top: 12, leading: 8, bottom: 12, trailing: 8))
        .frame(width: 172)
        .background(Theme.rail)
    }

    private func row(_ list: ListID, _ name: String, _ symbol: String) -> some View {
        Button { model.clearSearch(); model.list = list } label: {
            RailLabel(name: name, isActive: model.list == list && !model.isSearching) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: 14)
            }
        }
        .buttonStyle(.plain)
    }
}

struct RailLabel<Mark: View>: View {
    let name: String
    let isActive: Bool
    @ViewBuilder let mark: Mark

    var body: some View {
        HStack(spacing: 8) {
            mark
            Text(name).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: isActive ? .semibold : .regular))
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 8).frame(height: 27)
        .background(isActive ? Theme.slip : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
}

struct BoardRow: View {
    let board: Board
    @Environment(AppModel.self) private var model
    @State private var isDropTarget = false

    private var isActive: Bool { model.list == .board(board.id) && !model.isSearching }

    var body: some View {
        Button { model.clearSearch(); model.list = .board(board.id) } label: {
            if model.renamingBoard == board.id {
                HStack(spacing: 8) {
                    mark
                    RenameField(text: board.name, prompt: "Board name") { name in
                        model.renamingBoard = nil
                        var board = board
                        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty { board.name = name }
                        model.update(board)
                    }
                }
                .padding(.horizontal, 8).frame(height: 27)
                .background(Theme.slip, in: RoundedRectangle(cornerRadius: 6))
            } else {
                RailLabel(name: board.name, isActive: isActive) { mark }
                    .overlay(alignment: .trailing) {
                        if board.isShared {
                            Image(systemName: "person.2.fill").font(.system(size: 9)).foregroundStyle(Theme.faded).padding(.trailing, 8)
                                .help("Shared board").accessibilityLabel("Shared")
                        }
                    }
            }
        }
        .buttonStyle(.plain)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent, lineWidth: isDropTarget ? 2 : 0))
        .onDrag {
            NSItemProvider(item: Data(board.id.uuidString.utf8) as NSData, typeIdentifier: UTType.board.identifier)
        }
        .onDrop(of: [.clip, .board], isTargeted: $isDropTarget) { providers in
            guard let provider = providers.first else { return false }
            if provider.hasItemConformingToTypeIdentifier(UTType.board.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.board.identifier) { data, _ in
                    guard let id = data.flatMap({ UUID(uuidString: String(decoding: $0, as: UTF8.self)) }) else { return }
                    Task { @MainActor in model.dropBoard(id, before: board) }
                }
            } else {
                let ids = model.dragged
                model.pin(model.clips.filter { ids.contains($0.id) }, to: board)
            }
            return true
        }
        .contextMenu {
            Button("Rename") { model.renamingBoard = board.id }
            Menu("Color") {
                ForEach(Theme.boardColorNames.indices, id: \.self) { index in
                    Button(Theme.boardColorNames[index]) {
                        var board = board
                        board.color = index
                        model.update(board)
                    }
                }
            }
            Divider()
            if board.isShared {
                Button("Invite People…") { model.windows?.openCode(for: board.sharedVault ?? "", title: "Invite people to “\(board.name)”") }
                if model.sync.owns(board) { Button("Stop Sharing…") { SyncDialogs.stopSharing(board) } }
                else { Button("Leave Board…") { SyncDialogs.leave(board) } }
            } else if board.isLocked {
                if model.lock.isUnlocked { Button("Lock Now") { model.lock.lock() } }
                Button("Remove Lock…") { model.setLocked(board, false) }
            } else {
                Button("Lock…") { model.setLocked(board, true) }
                Button("Share…") { SyncDialogs.share(board) }
            }
            Button("Export…") {
                Task {
                    if board.isLocked { guard await model.lock.unlock() else { return } }
                    model.export(board)
                }
            }
            if !board.isShared || model.sync.owns(board) {
                Divider()
                Button(board.isShared ? "Delete for Everyone…" : "Delete…", role: .destructive) { model.delete(board) }
            }
        }
    }

    private var mark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Theme.board(board)).frame(width: 12, height: 12)
            if board.isLocked {
                Image(systemName: model.lock.isUnlocked ? "lock.open.fill" : "lock.fill").font(.system(size: 6.5, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: 14)
    }
}
