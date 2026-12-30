import AppKit
import Testing
@testable import ClipboardCore

/// One test for each problem that was found in use, so it can't come back.
@Suite struct RegressionTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cp-regression-\(UUID().uuidString)")

    private func makeStore() throws -> ClipStore { try ClipStore(directory: directory) }

    private func text(_ value: String, age: TimeInterval = 0) -> ClipRecord {
        var record = PasteboardIO.textRecord(value)!
        record.clip.createdAt = Date().addingTimeInterval(-age)
        return record
    }

    @Test func ordinaryWordsAreNotColors() {
        for word in ["decade", "facade", "Beaded"] { #expect(Classifier.kind(ofText: word) == .text) }
        #expect(Classifier.kind(ofText: "#facade") == .color)
        #expect(Classifier.kind(ofText: "1a2b3c") == .color)
    }

    @Test func copyingALinkAgainKeepsItsPicture() throws {
        let store = try makeStore()
        var link = text("https://example.com")
        let clip = try store.add(link)
        try store.setThumbnail(Data("picture".utf8), for: clip.id)
        // Another browser puts other representations of the same link on the pasteboard.
        link.blobs.append(Blob(type: "public.url", data: Data("https://example.com".utf8)))
        try store.add(link)
        #expect(try store.thumbnail(clip.id) == Data("picture".utf8))
    }

    @Test func textWithNullCharactersIsKeptWhole() throws {
        let store = try makeStore()
        let clip = try store.add(text("before\0after"))
        #expect(try store.clip(clip.id)?.text == "before\0after")
        #expect(try store.fetch(ClipQuery(words: "after")).count == 1)
    }

    @Test func oldPastesAreForgottenEvenIfHistoryIsKeptForever() throws {
        let store = try makeStore()
        try store.recordPaste(store.add(text("a")), into: "app")
        try store.applyRetention(.forever, now: Date().addingTimeInterval(100 * 86_400))
        #expect(try store.db.rows("SELECT count(*) FROM pastes") { $0.int(0) } == [0])
        #expect(try store.fetch(ClipQuery()).count == 1)
    }

    @Test func movingOneClipSyncsOnlyWhatMoved() throws {
        let store = try makeStore()
        let board = try store.createBoard(name: "Board", color: 0)
        let ids = try (0..<20).map { try store.add(text("clip \($0)")).id }
        try store.pin(ids, to: board.id)
        try store.dirtyEntries(vault: "").forEach(store.markSent)
        var order = ids
        order.swapAt(18, 19)
        try store.reorderClips(order)
        #expect(try store.fetch(ClipQuery(scope: .board(board.id))).map(\.id) == order)
        #expect(try store.dirtyEntries(vault: "").count == 2)
    }

    @Test func orderingBoardsDoesNotWriteToSharedFolders() throws {
        let store = try makeStore()
        let mine = try store.createBoard(name: "Mine", color: 0)
        let shared = try store.createBoard(name: "Shared", color: 0, sharedVault: "vault")
        try (store.dirtyEntries(vault: "vault") + store.dirtyEntries(vault: "")).forEach(store.markSent)
        try store.reorderBoards([shared.id, mine.id])
        #expect(try store.boards().map(\.id) == [shared.id, mine.id])
        #expect(try store.dirtyEntries(vault: "vault").isEmpty)
        #expect(try store.dirtyEntries(vault: "").map(\.id) == [mine.id.uuidString])
    }

    @Test func erasedHistoryLeavesTheDisk() throws {
        let store = try makeStore()
        try store.add(text("very-secret-" + String(repeating: "x", count: 500_000)))
        try store.eraseHistory()
        var size = 0
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let data = try Data(contentsOf: file)
            size += data.count
            #expect(data.range(of: Data("very-secret-".utf8)) == nil, "\(file.lastPathComponent)")
        }
        #expect(size < 300_000)
    }

    @Test func savingKnownTextKeepsItsTitleAndItsOtherBoard() throws {
        let store = try makeStore()
        let home = try store.createBoard(name: "Home", color: 0), work = try store.createBoard(name: "Work", color: 0)
        let known = try store.add(text("address"))
        try store.pin([known.id], to: home.id)
        let server = MCPServer(store: store) { true }
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": [
            "name": "create_clip", "arguments": ["text": "address", "title": "Office", "board_id": work.id.uuidString]]]
        let reply = try #require(server.handle(JSONSerialization.data(withJSONObject: request)))
        #expect(String(decoding: reply, as: UTF8.self).contains(work.id.uuidString))
        #expect(try store.fetch(ClipQuery(scope: .board(home.id))).count == 1)
        #expect(try store.fetch(ClipQuery(scope: .board(work.id))).map(\.title) == ["Office"])
    }
}
