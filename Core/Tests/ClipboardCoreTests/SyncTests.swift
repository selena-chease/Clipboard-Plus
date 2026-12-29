import Foundation
import SQLite3
import Testing
@testable import ClipboardCore

/// A Mac with its own store. Macs that share a `root` see the same folder.
private struct Mac {
    let store: ClipStore
    let folder: SyncFolder

    init(_ root: URL, _ key: SyncKey) throws {
        store = try ClipStore(directory: temporary())
        if !SyncFolder.exists(at: root) { _ = try SyncFolder.create(at: root, key: key) }
        folder = try SyncFolder(store: store, root: root, key: key)
        try store.addSyncFolder(SyncFolderInfo(vault: "", path: root.path, boardID: nil))
    }

    var history: [String] { get throws { try store.fetch(ClipQuery()).map(\.text) } }

    @discardableResult
    func copy(_ value: String, age: TimeInterval = 0) throws -> Clip {
        var record = PasteboardIO.textRecord(value)!
        record.clip.createdAt = Date().addingTimeInterval(-age)
        record.clip.deviceName = "Mac"
        return try store.add(record)
    }
}

private func temporary() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("cp-sync-\(UUID().uuidString)") }

private func pair() throws -> (a: Mac, b: Mac, root: URL, key: SyncKey) {
    let root = temporary(), key = SyncKey()
    return (try Mac(root, key), try Mac(root, key), root, key)
}

private func files(_ root: URL, _ suffix: String) -> [String] {
    (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(suffix) }
}

@Suite struct SyncTests {
    @Test func codeRoundTripsAndCatchesTypos() throws {
        for _ in 0..<200 {
            let key = SyncKey()
            #expect(SyncKey(code: key.code.lowercased().replacingOccurrences(of: "-", with: " ")) == key)
        }
        var code = Array(SyncKey().code)
        code[3] = code[3] == "A" ? "B" : "A"
        #expect(SyncKey(code: String(code)) == nil)
        #expect(SyncKey(code: "") == nil)
    }

    @Test func clipsBoardsAndEditsTravelBothWays() throws {
        let (a, b, _, _) = try pair()
        var clip = try a.copy("from a", age: 5)
        let board = try a.store.createBoard(name: "Work", color: 2)
        try a.store.pin([clip.id], to: board.id)
        try b.copy("from b")
        try a.folder.sync(); try b.folder.sync(); try a.folder.sync()
        #expect(try a.history == ["from b", "from a"])
        #expect(try b.history == ["from b", "from a"])
        #expect(try b.store.fetch(ClipQuery(scope: .board(board.id))).map(\.deviceName) == ["Mac"])
        #expect(try b.store.blobs(clip.id) == a.store.blobs(clip.id))

        clip = try #require(try b.store.clip(clip.id))
        clip.title = "Renamed"
        try b.store.update(clip)
        try b.folder.sync(); try a.folder.sync()
        #expect(try a.store.clip(clip.id)?.title == "Renamed")
        #expect(try a.folder.sync() == SyncFolder.Summary(), "nothing left to do")
        #expect(try b.folder.sync() == SyncFolder.Summary())
    }

    @Test func deletionsTravelAndUndoWins() throws {
        let (a, b, root, _) = try pair()
        let clip = try a.copy("short lived")
        try a.folder.sync(); try b.folder.sync()
        let saved = try b.store.records([clip.id])
        try b.store.remove([clip.id], fromBoard: false)
        try b.folder.sync(); try a.folder.sync()
        #expect(try a.history.isEmpty)
        #expect(files(root, ".content").isEmpty, "deleted content leaves the folder")
        try b.store.restore(saved)
        try b.folder.sync(); try a.folder.sync()
        #expect(try a.history == ["short lived"])
    }

    @Test func latestOfTwoConflictingEditsWins() throws {
        let (a, b, root, _) = try pair()
        var clip = try a.copy("x")
        try a.folder.sync(); try b.folder.sync()
        clip.title = "first"; try a.store.update(clip)
        Thread.sleep(forTimeInterval: 0.01)
        clip.title = "second"; try b.store.update(clip)
        try b.folder.sync(); try a.folder.sync(); try b.folder.sync()
        #expect(try a.store.clip(clip.id)?.title == "second")
        #expect(try b.store.clip(clip.id)?.title == "second")
        #expect(files(root, ".record").filter { $0.contains(clip.id.uuidString) }.count == 1)
    }

    @Test func missingOrEmptyFolderDeletesNothing() throws {
        let (a, _, root, _) = try pair()
        try a.copy("keep me")
        try a.folder.sync()
        try FileManager.default.removeItem(at: root.appendingPathComponent("records"))
        try a.folder.sync()
        #expect(try a.history == ["keep me"])
        try FileManager.default.removeItem(at: root)
        #expect(throws: SyncFolderError.notFound) { try a.folder.sync() }
        #expect(try a.history == ["keep me"])
        #expect(!FileManager.default.fileExists(atPath: root.path), "a lost folder is not quietly recreated")
    }

    @Test func contentThatIsStillArrivingWaits() throws {
        let (a, b, root, _) = try pair()
        try a.copy("late")
        try a.folder.sync()
        let content = root.appendingPathComponent("content"), aside = temporary()
        try FileManager.default.moveItem(at: content, to: aside)
        #expect(try b.folder.sync().waiting == 1)
        #expect(try b.history.isEmpty)
        try FileManager.default.moveItem(at: aside, to: content)
        #expect(try b.folder.sync().waiting == 0)
        #expect(try b.history == ["late"])
    }

    @Test func expiredClipsLeaveWithoutDeletionRecords() throws {
        let (a, b, root, _) = try pair()
        let old = try a.copy("old", age: 40 * 86_400)
        try a.copy("new")
        try a.folder.sync(); try b.folder.sync()
        try a.store.applyRetention(.month)
        try a.folder.sync()
        #expect(files(root, ".record").allSatisfy { !$0.contains(old.id.uuidString) })
        try b.folder.sync()
        #expect(try b.history == ["new", "old"], "the other Mac expires it by its own clock")
        try b.store.applyRetention(.month)
        try b.folder.sync(); try a.folder.sync()
        #expect(try a.history == ["new"])
        #expect(try b.history == ["new"])
    }

    @Test func joiningKeepsTheLongerHistorySetting() throws {
        let root = temporary(), key = SyncKey()
        let a = try Mac(root, key)
        try a.store.setSetting("retention", "1")
        try a.folder.sync()
        let b = try Mac(root, key)
        try b.store.setSetting("retention", "0")
        // Make the shorter setting the newer one.
        try a.store.setSetting("retention", "7")
        try a.folder.sync(); try b.folder.sync(); try a.folder.sync()
        #expect(try a.store.setting("retention") == "0")
        #expect(try b.store.setting("retention") == "0")
        try a.store.setSetting("retention", "7")
        try a.folder.sync(); try b.folder.sync()
        #expect(try b.store.setting("retention") == "7", "later changes apply as usual")
    }

    @Test func clipAddedToADeletedBoardSurvives() throws {
        let (a, b, _, _) = try pair()
        let board = try a.store.createBoard(name: "Going", color: 0)
        try a.folder.sync(); try b.folder.sync()
        let clip = try b.copy("rescued")
        try b.store.pin([clip.id], to: board.id)
        try a.store.deleteBoard(board)
        try a.folder.sync(); try b.folder.sync(); try a.folder.sync()
        #expect(try a.store.boards().isEmpty && b.store.boards().isEmpty)
        #expect(try a.history == ["rescued"])
        #expect(try b.history == ["rescued"])
    }

    @Test func folderRevealsNothingWithoutTheCode() throws {
        let (a, _, root, _) = try pair()
        try a.copy("TOPSECRET words")
        _ = try a.store.createBoard(name: "TOPSECRET board", color: 0)
        try a.folder.sync()
        for name in files(root, "") {
            #expect(!name.contains("TOPSECRET"))
            let url = root.appendingPathComponent(name)
            if let data = try? Data(contentsOf: url) { #expect(data.range(of: Data("TOPSECRET".utf8)) == nil) }
        }
        #expect(throws: SyncFolderError.wrongCode) { try SyncFolder(store: a.store, root: root, key: SyncKey()) }
    }

    @Test func swappedFilesAreRejected() throws {
        let (a, b, root, _) = try pair()
        let one = try a.copy("one"), two = try a.copy("two")
        try a.folder.sync()
        let names = files(root, ".record")
        let first = root.appendingPathComponent(try #require(names.first { $0.contains(one.id.uuidString) }))
        let second = root.appendingPathComponent(try #require(names.first { $0.contains(two.id.uuidString) }))
        try Data(contentsOf: first).write(to: second)
        #expect(try b.folder.sync().waiting == 1)
        #expect(try b.history == ["one"])
    }
}

@Suite struct SharedBoardTests {
    /// Two people who share only one board.
    private func share() throws -> (owner: ClipStore, guest: ClipStore, ownerFolder: SyncFolder, guestFolder: SyncFolder, board: Board) {
        let owner = try ClipStore(directory: temporary()), guest = try ClipStore(directory: temporary())
        let root = temporary(), key = SyncKey(), id = UUID()
        var clip = PasteboardIO.textRecord("on the board")!
        clip.clip.deviceName = "Private Mac name"
        let saved = try owner.add(clip)
        try owner.add(PasteboardIO.textRecord("private history")!)
        let board = try owner.createBoard(name: "Team", color: 1)
        try owner.pin([saved.id], to: board.id)
        let vault = try SyncFolder.create(at: root, key: key, boardID: id)
        try owner.addSyncFolder(SyncFolderInfo(vault: vault, path: root.path, boardID: id))
        let shared = try owner.moveBoard(board, toVault: vault, id: id)
        try guest.addSyncFolder(SyncFolderInfo(vault: vault, path: root.path, boardID: id))
        return (owner, guest, try SyncFolder(store: owner, root: root, key: key), try SyncFolder(store: guest, root: root, key: key), shared)
    }

    private func texts(_ store: ClipStore, _ board: Board) throws -> [String] { try store.fetch(ClipQuery(scope: .board(board.id))).map(\.text) }

    @Test func onlyTheBoardIsShared() throws {
        let (owner, guest, ownerFolder, guestFolder, board) = try share()
        try ownerFolder.sync(); try guestFolder.sync()
        #expect(try texts(guest, board) == ["on the board"])
        #expect(try guest.fetch(ClipQuery(scope: .everywhere)).count == 1)
        #expect(try guest.fetch(ClipQuery()).isEmpty, "shared clips stay out of history")
        #expect(try guest.fetch(ClipQuery(scope: .everywhere)).first?.deviceName == nil)
        #expect(try owner.fetch(ClipQuery()).count == 2, "the owner's history is untouched")
        #expect(try guest.boards().first?.isShared == true)
    }

    @Test func suggestionsListSharedCopiesOnce() throws {
        let (owner, _, _, _, board) = try share()
        let original = try #require(try owner.fetch(ClipQuery(words: "on the board")).first)
        let shared = try #require(try owner.fetch(ClipQuery(scope: .board(board.id))).first)
        #expect(original.id != shared.id)
        #expect(try owner.suggestions(for: nil).map(\.text).sorted() == ["on the board", "private history"])
        #expect(try owner.suggestions(for: nil).contains { $0.id == original.id }, "the private copy is the one listed")
        // Pastes of either copy count for the same suggestion.
        try owner.add(PasteboardIO.textRecord("newer")!)
        try owner.recordPaste(shared, into: "chat")
        #expect(try owner.suggestions(for: "chat").first?.id == original.id)
        #expect(try owner.suggestions(for: "chat").count == 3)
    }

    @Test func bothSidesCanAddAndRemove() throws {
        let (owner, guest, ownerFolder, guestFolder, board) = try share()
        try ownerFolder.sync(); try guestFolder.sync()
        let mine = try guest.add(PasteboardIO.textRecord("from guest")!)
        try guest.pin([mine.id], to: board.id)
        #expect(try guest.fetch(ClipQuery()).map(\.text) == ["from guest"], "pinning to a shared board copies")
        try guestFolder.sync(); try ownerFolder.sync()
        #expect(try texts(owner, board) == ["on the board", "from guest"])
        let first = try #require(try owner.fetch(ClipQuery(scope: .board(board.id))).first)
        try owner.remove([first.id], fromBoard: true)
        try ownerFolder.sync(); try guestFolder.sync()
        #expect(try texts(guest, board) == ["from guest"])
    }

    @Test func leavingAndStopping() throws {
        let (owner, guest, ownerFolder, guestFolder, board) = try share()
        try ownerFolder.sync(); try guestFolder.sync()
        try guest.leaveSharedBoard(vault: guestFolder.folderID)
        #expect(try guest.boards().isEmpty)
        try ownerFolder.sync()
        #expect(try texts(owner, board).count == 1, "leaving affects nobody else")

        try guest.addSyncFolder(SyncFolderInfo(vault: guestFolder.folderID, path: "", boardID: board.id))
        try guestFolder.sync()
        #expect(try texts(guest, board).count == 1)
        let own = try owner.moveBoard(board, toVault: nil)
        try ownerFolder.sync(); try guestFolder.sync()
        #expect(try guest.boards().isEmpty)
        #expect(try guest.fetch(ClipQuery(scope: .everywhere)).isEmpty)
        #expect(try texts(owner, own) == ["on the board"])
    }

    @Test func sharedFolderCannotTouchPrivateClips() throws {
        let (owner, guest, ownerFolder, guestFolder, board) = try share()
        try ownerFolder.sync(); try guestFolder.sync()
        let target = try owner.add(PasteboardIO.textRecord("victim")!)
        // A guest forges a newer record that reuses the id of one of the owner's private clips.
        var forged = PasteboardIO.textRecord("overwritten")!
        forged.clip.id = target.id
        forged.clip.boardID = board.id
        forged.clip.inHistory = false
        Thread.sleep(forTimeInterval: 0.01)
        try guest.restore([forged])
        try guestFolder.sync(); try ownerFolder.sync()
        #expect(try owner.clip(target.id)?.text == "victim")
    }

    @Test func aiToolsCannotPublishToSharedBoards() throws {
        let (owner, _, _, _, board) = try share()
        let server = MCPServer(store: owner) { true }
        let request = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"create_clip","arguments":{"text":"zebra","board_id":"\#(board.id.uuidString)"}}}"#
        #expect(String(decoding: try #require(server.handle(Data(request.utf8))), as: UTF8.self).contains("shared with other people"))
        #expect(try owner.fetch(ClipQuery(scope: .everywhere, words: "zebra")).isEmpty)
    }
}

@Suite struct MigrationTests {
    @Test func firstVersionDatabaseOpens() throws {
        let directory = temporary()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        do {
            let old = try Database(path: directory.appendingPathComponent("clips.sqlite").path)
            try old.script("""
                CREATE TABLE boards (id TEXT PRIMARY KEY, name TEXT NOT NULL, color INTEGER NOT NULL, position REAL NOT NULL, locked INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE clips (id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT, text TEXT NOT NULL, recognized TEXT, link_title TEXT,
                    source_id TEXT, source_name TEXT, created REAL NOT NULL, board TEXT REFERENCES boards(id), position REAL NOT NULL,
                    in_history INTEGER NOT NULL, fingerprint TEXT NOT NULL, search TEXT NOT NULL);
                INSERT INTO clips VALUES ('\(id.uuidString)', 'text', NULL, 'old clip', NULL, NULL, NULL, NULL, 1000, NULL, 0, 1, 'f', 'old clip');
                PRAGMA user_version = 1;
                """)
        }
        let store = try ClipStore(directory: directory)
        #expect(try store.fetch(ClipQuery()).map(\.text) == ["old clip"])
        #expect(try store.dirtyEntries(vault: "").map(\.id) == [id.uuidString])
        #expect(try ClipStore(directory: directory).fetch(ClipQuery()).count == 1, "opens again")
    }
}
