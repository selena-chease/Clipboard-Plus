import AppKit
import Testing
@testable import ClipboardCore

private func makeStore() throws -> ClipStore {
    try ClipStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("cp-tests-\(UUID().uuidString)"))
}

private func text(_ value: String, age: TimeInterval = 0) -> ClipRecord {
    var record = PasteboardIO.textRecord(value)!
    record.clip.createdAt = Date().addingTimeInterval(-age)
    return record
}

@Suite struct ClassifierTests {
    @Test func colors() {
        #expect(Classifier.hexColor("#1A2B3C") == "#1A2B3C")
        #expect(Classifier.hexColor(" 1a2b3c\n") == "#1A2B3C")
        #expect(Classifier.hexColor("#235442") == "#235442")
        #expect(Classifier.hexColor("235442") == nil, "one-time codes stay text")
        #expect(Classifier.hexColor("#FFF") == nil)
        #expect(Classifier.hexColor("color #1A2B3C") == nil)
    }

    @Test func links() {
        #expect(Classifier.kind(ofText: "https://example.com/a?b=c") == .link)
        #expect(Classifier.kind(ofText: "see https://example.com") == .text)
        #expect(Classifier.kind(ofText: "note: hello") == .text)
        #expect(Classifier.kind(ofText: "https://") == .text)
    }

    @Test func fetchSafety() {
        func safe(_ s: String) -> Bool { Classifier.isSafeToFetch(URL(string: s)!) }
        #expect(safe("https://example.com/articles/swift"))
        #expect(!safe("http://example.com"))
        #expect(!safe("https://192.168.1.1/admin"))
        #expect(!safe("https://printer.local/"))
        #expect(!safe("https://example.com/reset?x=1"))
        #expect(!safe("https://example.com/j/a8f3k2j5h6g7f8d9s0a1p2o3"))
    }
}

@Suite struct StoreTests {
    @Test func repeatedCopyMovesToFront() throws {
        let store = try makeStore()
        try store.add(text("one", age: 30))
        try store.add(text("two", age: 20))
        try store.add(text("one"))
        #expect(try store.fetch(ClipQuery()).map(\.text) == ["one", "two"])
    }

    @Test func searchFoldsAccentsAndFindsImageText() throws {
        let store = try makeStore()
        try store.add(text("Árvíztűrő tükörfúrógép"))
        var image = Clip(kind: .image, text: "")
        image.recognizedText = "Boarding gate 42"
        try store.add(ClipRecord(clip: image, blobs: []))
        #expect(try store.fetch(ClipQuery(words: "arvizturo TUKOR")).count == 1)
        #expect(try store.fetch(ClipQuery(words: "gate boarding")).map(\.kind) == [.image])
        #expect(try store.fetch(ClipQuery(words: "100%")).isEmpty)
    }

    @Test func filtersCombine() throws {
        let store = try makeStore()
        var a = text("https://example.com"); a.clip.sourceID = "browser"
        var b = text("hello example", age: 40 * 86_400); b.clip.sourceID = "notes"
        try store.add(a); try store.add(b)
        var query = ClipQuery(words: "example")
        query.kinds = [.link]
        #expect(try store.fetch(query).count == 1)
        query.sources = ["notes"]
        #expect(try store.fetch(query).isEmpty)
        query = ClipQuery(); query.date = .last30Days
        #expect(try store.fetch(query).map(\.kind) == [.link])
    }

    @Test func retentionKeepsBoards() throws {
        let store = try makeStore()
        let board = try store.createBoard(name: "Keep", color: 0)
        let kept = try store.add(text("kept", age: 10 * 86_400))
        try store.add(text("old", age: 10 * 86_400))
        try store.add(text("new"))
        try store.pin([kept.id], to: board.id)
        #expect(try store.countExpiring(.week) == 1)
        try store.applyRetention(.week)
        #expect(try store.fetch(ClipQuery()).map(\.text) == ["new"])
        #expect(try store.fetch(ClipQuery(scope: .board(board.id))).map(\.text) == ["kept"])
        try store.eraseHistory()
        #expect(try store.fetch(ClipQuery(scope: .everywhere)).map(\.text) == ["kept"])
    }

    @Test func deleteAndUndoKeepContents() throws {
        let store = try makeStore()
        let clip = try store.add(text("bring me back"))
        let saved = try store.records([clip.id])
        try store.remove([clip.id], fromBoard: false)
        #expect(try store.clip(clip.id) == nil)
        #expect(try store.blobs(clip.id).isEmpty)
        try store.restore(saved)
        #expect(try store.blobs(clip.id).count == 1)
    }

    @Test func lockedBoardsAreHidden() throws {
        let store = try makeStore()
        var board = try store.createBoard(name: "Private", color: 0)
        let clip = try store.add(text("secret plan"))
        try store.pin([clip.id], to: board.id)
        board.isLocked = true
        try store.update(board)
        #expect(try store.fetch(ClipQuery()).isEmpty)
        #expect(try store.fetch(ClipQuery(scope: .everywhere, words: "secret")).isEmpty)
        #expect(try store.suggestions(for: nil).isEmpty)
        #expect(try store.fetch(ClipQuery(scope: .board(board.id))).count == 1)
        board.isLocked = false
        try store.update(board)
        #expect(try store.fetch(ClipQuery()).count == 1)
        try store.deleteBoard(board)
        #expect(try store.fetch(ClipQuery()).count == 1, "still in history")
    }

    @Test func boardOrderAndDuplicate() throws {
        let store = try makeStore()
        let board = try store.createBoard(name: "B", color: 0)
        let ids = try ["a", "b", "c"].map { try store.add(text($0)).id }
        try store.pin(ids, to: board.id)
        try store.reorderClips([ids[2], ids[0], ids[1]])
        #expect(try store.fetch(ClipQuery(scope: .board(board.id))).map(\.text) == ["c", "a", "b"])
        let other = try store.createBoard(name: "Copy", color: 1)
        try store.duplicate([ids[0]], to: other.id)
        #expect(try store.fetch(ClipQuery(scope: .board(other.id))).map(\.text) == ["a"])
        #expect(try store.fetch(ClipQuery()).count == 3)
    }

    @Test func suggestionsLearnFromTarget() throws {
        let store = try makeStore()
        let link = try store.add(text("https://example.com", age: 3600))
        try store.add(text("plain note", age: 3000))
        for _ in 0..<3 { try store.recordPaste(link, into: "chat") }
        #expect(try store.suggestions(for: "chat").first?.id == link.id)
        #expect(try store.suggestions(for: "other").first?.text == "plain note")
    }
}

@Suite(.serialized) struct PasteboardTests {
    let board = NSPasteboard(name: .init("cp-tests"))

    private func read(_ rules: CaptureRules = CaptureRules(), app: String = "app") -> ClipRecord? {
        PasteboardIO.read(board, sourceID: app, sourceName: "App", rules: rules)
    }

    @Test func skipsPrivateAndOwnContent() {
        board.clearContents()
        board.setString("hunter2", forType: .string)
        var rules = CaptureRules()
        #expect(read(rules)?.clip.text == "hunter2")
        rules.ignoredApps = ["app"]
        #expect(read(rules) == nil)
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        #expect(read() == nil)
        PasteboardIO.write([PasteboardIO.textRecord("mine")!], plain: false, to: board)
        #expect(read() == nil)
        #expect(board.string(forType: .string) == "mine")
    }

    @Test func formattingSurvivesAndPlainDropsIt() throws {
        let rich = NSAttributedString(string: "Bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        board.clearContents()
        board.writeObjects([rich])
        let record = try #require(read())
        PasteboardIO.write([record], plain: false, to: board)
        #expect(board.data(forType: .rtf) != nil)
        PasteboardIO.write([record], plain: true, to: board)
        #expect(board.data(forType: .rtf) == nil)
        #expect(board.string(forType: .string) == "Bold")
        PasteboardIO.write([record, PasteboardIO.textRecord("two")!], plain: false, to: board)
        #expect(board.string(forType: .string) == "Bold\ntwo")
    }

    @Test func filesAndImages() throws {
        board.clearContents()
        board.writeObjects([URL(fileURLWithPath: "/tmp/a b.txt") as NSURL, URL(fileURLWithPath: "/tmp/c.txt") as NSURL])
        let files = try #require(read())
        #expect(files.clip.kind == .file)
        #expect(files.clip.fileURLs.map(\.lastPathComponent) == ["a b.txt", "c.txt"])
        let image = NSImage(size: .init(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        board.clearContents()
        board.writeObjects([image])
        let copied = try #require(read())
        #expect(copied.clip.kind == .image)
        #expect(copied.blobs.map(\.type) == ["public.png"])
    }
}

@Suite struct QueueTests {
    @Test func ordersAndUndoes() {
        var queue = PasteQueue()
        let clips = ["a", "b", "c"].map { Clip(kind: .text, text: $0) }
        queue.add(clips)
        #expect(queue.take()?.text == "a")
        queue.undo()
        #expect(queue.clips.map(\.text) == ["a", "b", "c"])
        queue.reverse()
        queue.add([Clip(kind: .text, text: "d")])
        #expect(queue.clips.map(\.text) == ["d", "c", "b", "a"])
        queue.move(clips[0].id, before: clips[2].id)
        #expect(queue.clips.map(\.text) == ["d", "a", "c", "b"])
        #expect(queue.takeAll().count == 4)
        #expect(queue.next == nil)
    }
}

@Suite struct MCPTests {
    private func call(_ server: MCPServer, _ name: String, _ args: [String: Any] = [:]) throws -> (text: String, isError: Bool) {
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": args]]
        let reply = try #require(server.handle(JSONSerialization.data(withJSONObject: request)))
        let result = try #require((JSONSerialization.jsonObject(with: reply) as? [String: Any])?["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        return (content[0]["text"] as? String ?? "", result["isError"] as? Bool ?? false)
    }

    @Test func respectsSwitchAndLocks() throws {
        let store = try makeStore()
        var board = try store.createBoard(name: "Private", color: 0)
        let clip = try store.add(text("locked words"))
        try store.pin([clip.id], to: board.id)
        board.isLocked = true
        try store.update(board)
        try store.add(text("open words"))
        var enabled = false
        let server = MCPServer(store: store) { enabled }
        #expect(try call(server, "search_clips").isError)
        enabled = true
        let found = try call(server, "search_clips", ["query": "words"])
        #expect(found.text.contains("open words") && !found.text.contains("locked words"))
        #expect(try call(server, "get_clip", ["id": clip.id.uuidString]).isError)
        #expect(try call(server, "add_to_board", ["clip_id": clip.id.uuidString, "board_id": board.id.uuidString]).isError)
        #expect(try !call(server, "list_boards").text.contains("Private"))
    }
}
