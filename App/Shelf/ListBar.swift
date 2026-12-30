import ClipboardCore
import SwiftUI
import UniformTypeIdentifiers

/// The lists along the top of the shelf.
struct ListBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            row(.history, "Clipboard", "clock.arrow.circlepath")
            // Reached from the More menu or with the list shortcuts.
            if model.list == .suggested, !model.isSearching { row(.suggested, "Suggested", "sparkles") }
            ForEach(model.boards) { BoardRow(board: $0).id($0.id) }
            Button { model.createBoard() } label: {
                Image(systemName: "plus").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Theme.ink).help("New board (⇧⌘N)").accessibilityLabel("New board")
        }
    }

    private func row(_ list: ListID, _ name: String, _ symbol: String) -> some View {
        Button { model.clearSearch(); model.list = list } label: {
            ListLabel(name: name, isActive: model.list == list && !model.isSearching) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 14)
            }
        }
        .buttonStyle(.plain)
    }
}

struct ListLabel<Mark: View>: View {
    let name: String
    let isActive: Bool
    @ViewBuilder let mark: Mark

    var body: some View {
        HStack(spacing: 6) {
            mark
            Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(maxWidth: 180).fixedSize()
        }
        .foregroundStyle(Theme.ink)
        .padding(.leading, 10).padding(.trailing, 12).frame(height: 28)
        .background(isActive ? Theme.pill : .clear, in: Capsule())
        .contentShape(Capsule())
        .accessibilityAddTraits(isActive ? .isSelected : [])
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
                HStack(spacing: 6) {
                    mark
                    RenameField(text: board.name, prompt: "Board name") { name in
                        model.renamingBoard = nil
                        var board = board
                        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty { board.name = name }
                        model.update(board)
                    }
                    .frame(width: 120)
                }
                .padding(.leading, 10).padding(.trailing, 12).frame(height: 28)
                .background(Theme.pill, in: Capsule())
            } else {
                ListLabel(name: board.name, isActive: isActive) { mark }
                    .help(board.isShared ? "Shared board" : "")
                    .accessibilityHint(board.isShared ? "Shared" : "")
            }
        }
        .buttonStyle(.plain)
        .overlay(Capsule().strokeBorder(Theme.accent, lineWidth: isDropTarget ? 2 : 0))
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
            if board.isShared {
                // A second circle behind the first: other people have this board too.
                Circle().fill(Theme.board(board)).frame(width: 12, height: 12)
                    .mask { Rectangle().overlay { Circle().frame(width: 15, height: 15).offset(x: -6).blendMode(.destinationOut) }.compositingGroup() }
                    .offset(x: 6)
            }
            Circle().fill(Theme.board(board)).frame(width: 12, height: 12)
            if board.isLocked {
                Image(systemName: model.lock.isUnlocked ? "lock.open.fill" : "lock.fill").font(.system(size: 6.5, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: 12).padding(.trailing, board.isShared ? 6 : 0)
    }
}
