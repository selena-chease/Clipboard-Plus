import Foundation

public struct ClipRecord: Codable, Sendable {
    public var clip: Clip
    public var blobs: [Blob]
    public init(clip: Clip, blobs: [Blob]) {
        self.clip = clip
        self.blobs = blobs
    }
}

public final class ClipStore {
    let db: Database
    private static let columns = """
        c.id, c.kind, c.title, c.text, c.recognized, c.link_title, c.source_id, c.source_name, \
        c.created, c.board, c.position, c.in_history, c.fingerprint, c.device
        """
    private static let notLocked = "(c.board IS NULL OR c.board NOT IN (SELECT id FROM boards WHERE locked = 1))"

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        db = try Database(path: directory.appendingPathComponent("clips.sqlite").path)
        try db.script("""
            PRAGMA journal_mode = WAL;
            PRAGMA foreign_keys = ON;
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS boards (
                id TEXT PRIMARY KEY, name TEXT NOT NULL, color INTEGER NOT NULL,
                position REAL NOT NULL, locked INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS clips (
                id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT, text TEXT NOT NULL,
                recognized TEXT, link_title TEXT, source_id TEXT, source_name TEXT,
                created REAL NOT NULL, board TEXT REFERENCES boards(id), position REAL NOT NULL,
                in_history INTEGER NOT NULL, fingerprint TEXT NOT NULL, search TEXT NOT NULL);
            CREATE INDEX IF NOT EXISTS clips_created ON clips(in_history, created DESC);
            CREATE INDEX IF NOT EXISTS clips_board ON clips(board, position);
            CREATE INDEX IF NOT EXISTS clips_fingerprint ON clips(fingerprint);
            CREATE INDEX IF NOT EXISTS clips_source ON clips(source_id, source_name, board);
            CREATE TABLE IF NOT EXISTS blobs (
                clip TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                item INTEGER NOT NULL, type TEXT NOT NULL, data BLOB NOT NULL,
                PRIMARY KEY (clip, item, type));
            CREATE TABLE IF NOT EXISTS thumbnails (
                clip TEXT PRIMARY KEY REFERENCES clips(id) ON DELETE CASCADE, data BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS pastes (target TEXT NOT NULL, clip TEXT NOT NULL, kind TEXT NOT NULL, at REAL NOT NULL);
            """)
        try prepareSync()
        try db.script("CREATE INDEX IF NOT EXISTS clips_device ON clips(device, board)")
    }

    // MARK: Clips

    /// Saves a new copy. An identical clip already in history moves to the front instead.
    @discardableResult
    public func add(_ record: ClipRecord) throws -> Clip {
        if record.clip.inHistory, record.clip.boardID == nil {
            let same = try db.rows("""
                SELECT \(Self.columns) FROM clips c
                WHERE c.fingerprint = ? AND c.in_history = 1 AND \(Self.notLocked) LIMIT 1
                """, [.text(record.clip.fingerprint)], Self.clip)
            if var existing = same.first {
                existing.createdAt = record.clip.createdAt
                existing.sourceID = record.clip.sourceID
                existing.sourceName = record.clip.sourceName
                existing.deviceName = record.clip.deviceName
                // A second copy can have the same visible text but different formatting.
                // Keep the user's title/board and refresh the actual pasteboard payload.
                if try blobs(existing.id) == record.blobs { try update(existing) }
                else { try update(existing, blobs: record.blobs, keepsThumbnail: true) }
                return existing
            }
        }
        try db.transaction { try insert(record) }
        return record.clip
    }

    /// Saves a copy and puts it on a board. If the same content is already on another board, it stays there
    /// and this board gets a clip of its own.
    @discardableResult
    public func add(_ record: ClipRecord, to board: UUID) throws -> Clip {
        let saved = try add(record)
        if saved.boardID == board { return saved }
        if saved.boardID != nil, let copy = try duplicate([saved.id], to: board).first { return try clip(copy) ?? saved }
        try pin([saved.id], to: board)
        return try clip(saved.id) ?? saved
    }

    func insert(_ record: ClipRecord) throws {
        let c = record.clip
        try db.run("INSERT OR REPLACE INTO clips VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", [
            .init(c.id), .text(c.kind.rawValue), .init(c.title), .text(c.text), .init(c.recognizedText),
            .init(c.linkTitle), .init(c.sourceID), .init(c.sourceName), .real(c.createdAt.timeIntervalSince1970),
            .init(c.boardID), .real(c.position), .int(c.inHistory ? 1 : 0), .text(c.fingerprint), .text(c.searchText), .init(c.deviceName)])
        try write(record.blobs, for: c.id)
    }

    private func write(_ blobs: [Blob], for id: UUID) throws {
        for blob in blobs {
            try db.run("INSERT OR REPLACE INTO blobs VALUES (?,?,?,?)",
                       [.init(id), .int(blob.item), .text(blob.type), .blob(blob.data)])
        }
    }

    /// Updates a clip's fields; pass `blobs` to replace its contents too. The picture goes with the old
    /// contents, unless the new ones look the same.
    public func update(_ c: Clip, blobs: [Blob]? = nil, keepsThumbnail: Bool = false) throws {
        try db.transaction {
            try db.run("""
                UPDATE clips SET kind=?, title=?, text=?, recognized=?, link_title=?, source_id=?, source_name=?,
                created=?, board=?, position=?, in_history=?, fingerprint=?, search=?, device=? WHERE id=?
                """, [
                .text(c.kind.rawValue), .init(c.title), .text(c.text), .init(c.recognizedText), .init(c.linkTitle),
                .init(c.sourceID), .init(c.sourceName), .real(c.createdAt.timeIntervalSince1970), .init(c.boardID),
                .real(c.position), .int(c.inHistory ? 1 : 0), .text(c.fingerprint), .text(c.searchText), .init(c.deviceName), .init(c.id)])
            if let blobs {
                try db.run("DELETE FROM blobs WHERE clip = ?", [.init(c.id)])
                if !keepsThumbnail { try db.run("DELETE FROM thumbnails WHERE clip = ?", [.init(c.id)]) }
                try write(blobs, for: c.id)
            }
        }
    }

    public func clip(_ id: UUID) throws -> Clip? {
        try db.rows("SELECT \(Self.columns) FROM clips c WHERE c.id = ?", [.init(id)], Self.clip).first
    }

    public func blobs(_ id: UUID) throws -> [Blob] {
        try db.rows("SELECT item, type, data FROM blobs WHERE clip = ? ORDER BY item, rowid", [.init(id)]) {
            Blob(item: $0.int(0), type: $0.string(1) ?? "", data: $0.data(2))
        }
    }

    public func thumbnail(_ id: UUID) throws -> Data? {
        try db.rows("SELECT data FROM thumbnails WHERE clip = ?", [.init(id)]) { $0.data(0) }.first
    }

    public func setThumbnail(_ data: Data, for id: UUID) throws {
        try db.run("INSERT OR REPLACE INTO thumbnails SELECT id, ? FROM clips WHERE id = ?", [.blob(data), .init(id)])
    }

    public func fetch(_ query: ClipQuery) throws -> [Clip] {
        var conditions: [String] = []
        var values: [Database.Value] = []
        func anyOf(_ column: String, _ options: [String]) {
            guard !options.isEmpty else { return }
            conditions.append("\(column) IN (\(options.map { _ in "?" }.joined(separator: ",")))")
            values += options.map(Database.Value.text)
        }
        var order = "c.created DESC"
        switch query.scope {
        case .history: conditions += ["c.in_history = 1", Self.notLocked]
        case .everywhere: conditions.append(Self.notLocked)
        case .board(let id):
            conditions.append("c.board = ?")
            values.append(.init(id))
            order = "c.position, c.created DESC"
        }
        for word in query.words.foldedForSearch.split(whereSeparator: \.isWhitespace) {
            conditions.append("instr(c.search, ?) > 0")
            values.append(.text(String(word)))
        }
        anyOf("c.kind", query.kinds.map(\.rawValue))
        anyOf("c.source_id", Array(query.sources))
        anyOf("c.board", query.boards.map(\.uuidString))
        anyOf("c.device", Array(query.devices))
        if let range = query.date?.range() {
            conditions.append("c.created BETWEEN ? AND ?")
            values += [.real(range.lowerBound.timeIntervalSince1970), .real(range.upperBound.timeIntervalSince1970)]
        }
        values.append(.int(query.limit))
        return try db.rows("""
            SELECT \(Self.columns) FROM clips c WHERE \(conditions.joined(separator: " AND "))
            ORDER BY \(order) LIMIT ?
            """, values, Self.clip)
    }

    /// Apps that clips came from, most used first.
    public func sources() throws -> [(id: String, name: String)] {
        try db.rows("""
            SELECT c.source_id, max(c.source_name) FROM clips c
            WHERE c.source_id IS NOT NULL AND \(Self.notLocked) GROUP BY c.source_id ORDER BY count(*) DESC
            """) { (id: $0.string(0) ?? "", name: $0.string(1) ?? $0.string(0) ?? "") }
    }

    /// Macs that clips came from.
    public func devices() throws -> [String] {
        try db.rows("SELECT DISTINCT c.device FROM clips c WHERE c.device IS NOT NULL AND \(Self.notLocked) ORDER BY 1") { $0.string(0) ?? "" }
    }

    public func records(_ ids: [UUID]) throws -> [ClipRecord] {
        try ids.compactMap { id in try clip(id).map { ClipRecord(clip: $0, blobs: try blobs(id)) } }
    }

    /// Puts records back exactly as they were (undo).
    public func restore(_ records: [ClipRecord]) throws {
        try db.transaction {
            for var record in records {
                if let board = record.clip.boardID, try !hasBoard(board) {
                    record.clip.boardID = nil
                    record.clip.inHistory = true
                }
                try insert(record)
            }
        }
    }

    /// Removes a clip from history (keeping its board copy) or from its board (keeping history).
    public func remove(_ ids: [UUID], fromBoard: Bool) throws {
        try db.transaction {
            for id in ids {
                if fromBoard {
                    try db.run("UPDATE clips SET board = NULL WHERE id = ?", [.init(id)])
                } else {
                    try db.run("UPDATE clips SET in_history = 0 WHERE id = ?", [.init(id)])
                }
            }
            try dropOrphans()
        }
    }

    func dropOrphans() throws {
        try db.run("DELETE FROM clips WHERE in_history = 0 AND board IS NULL")
    }

    public func applyRetention(_ retention: Retention, now: Date = Date()) throws {
        try db.run("DELETE FROM pastes WHERE at < ?", [.real(now.addingTimeInterval(-90 * 86_400).timeIntervalSince1970)])
        guard let cutoff = retention.cutoff(now: now) else { return }
        let values = [Database.Value.real(cutoff.timeIntervalSince1970)]
        // Every Mac expires the same clips by itself, so this leaves no deletion record behind.
        // Rows marked 2 tell the sync folder to drop its files.
        try quietly {
            try db.run("""
                UPDATE sync SET deleted = 2, dirty = 1 WHERE id IN
                (SELECT id FROM clips WHERE in_history = 1 AND board IS NULL AND created < ?)
                """, values)
            try db.run("UPDATE clips SET in_history = 0 WHERE in_history = 1 AND created < ?", values)
            try dropOrphans()
        }
    }

    public func countExpiring(_ retention: Retention, now: Date = Date()) throws -> Int {
        guard let cutoff = retention.cutoff(now: now) else { return 0 }
        return try db.rows("SELECT count(*) FROM clips WHERE in_history = 1 AND board IS NULL AND created < ?",
                           [.real(cutoff.timeIntervalSince1970)]) { $0.int(0) }.first ?? 0
    }

    public func eraseHistory() throws {
        try db.transaction {
            try db.run("UPDATE clips SET in_history = 0 WHERE in_history = 1")
            try dropOrphans()
        }
        try db.run("DELETE FROM pastes")
        // Deleted rows otherwise stay readable in the write-ahead log, and the file keeps its size.
        // The history is gone either way, so another process using the database is no reason to fail.
        try? db.script("VACUUM")
        try? db.script("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    // MARK: Boards

    public func boards() throws -> [Board] {
        try db.rows("SELECT id, name, color, position, locked, vault FROM boards ORDER BY position") {
            Board(id: $0.uuid(0) ?? UUID(), name: $0.string(1) ?? "", color: $0.int(2),
                  position: $0.double(3), isLocked: $0.int(4) == 1, sharedVault: $0.string(5))
        }
    }

    func hasBoard(_ id: UUID) throws -> Bool {
        try !db.rows("SELECT 1 FROM boards WHERE id = ?", [.init(id)]) { _ in true }.isEmpty
    }

    @discardableResult
    public func createBoard(name: String, color: Int, id: UUID = UUID(), sharedVault: String? = nil) throws -> Board {
        let last = try db.rows("SELECT coalesce(max(position), 0) FROM boards") { $0.double(0) }.first ?? 0
        let board = Board(id: id, name: name, color: color, position: last + 1, sharedVault: sharedVault)
        try db.run("INSERT INTO boards (id, name, color, position, locked, vault) VALUES (?,?,?,?,0,?)",
                   [.init(board.id), .text(name), .int(color), .real(board.position), .init(sharedVault)])
        return board
    }

    public func update(_ board: Board) throws {
        try db.run("UPDATE boards SET name=?, color=?, position=?, locked=? WHERE id=?",
                   [.text(board.name), .int(board.color), .real(board.position), .int(board.isLocked ? 1 : 0), .init(board.id)])
    }

    /// Clips still in history stay there. A locked board takes all its clips with it.
    public func deleteBoard(_ board: Board) throws {
        try db.transaction {
            if board.isLocked { try db.run("UPDATE clips SET in_history = 0 WHERE board = ?", [.init(board.id)]) }
            try db.run("UPDATE clips SET board = NULL WHERE board = ?", [.init(board.id)])
            try dropOrphans()
            try db.run("DELETE FROM boards WHERE id = ?", [.init(board.id)])
        }
    }

    private func sharedVault(ofBoard id: UUID?) throws -> String? {
        guard let id else { return nil }
        return try db.rows("SELECT vault FROM boards WHERE id = ?", [.init(id)]) { $0.string(0) }.first ?? nil
    }

    /// Pins clips to the end of a board. A clip is on one board at a time, so this also moves it.
    /// Into or out of a shared board, clips are copied: the shared one belongs to everybody on it.
    public func pin(_ ids: [UUID], to board: UUID) throws {
        let vault = try sharedVault(ofBoard: board)
        let crossing = try ids.filter { try sharedVault(ofBoard: clip($0)?.boardID) != vault }
        if !crossing.isEmpty { try duplicate(crossing, to: board) }
        let ids = ids.filter { !crossing.contains($0) }
        guard !ids.isEmpty else { return }
        try db.transaction {
            var next = try db.rows("SELECT coalesce(max(position), 0) FROM clips WHERE board = ?", [.init(board)]) { $0.double(0) }.first ?? 0
            for id in ids {
                next += 1
                try db.run("UPDATE clips SET board = ?, position = ? WHERE id = ?", [.init(board), .real(next), .init(id)])
            }
        }
    }

    /// Adds independent copies to a board and leaves the originals where they are.
    @discardableResult
    public func duplicate(_ ids: [UUID], to board: UUID) throws -> [UUID] {
        let originals = try records(ids)
        var copies: [UUID] = []
        let isShared = try sharedVault(ofBoard: board) != nil
        try db.transaction {
            var next = try db.rows("SELECT coalesce(max(position), 0) FROM clips WHERE board = ?", [.init(board)]) { $0.double(0) }.first ?? 0
            for var record in originals {
                next += 1
                let thumbnail = try thumbnail(record.clip.id)
                record.clip.id = UUID()
                if isShared { record.clip.deviceName = nil }
                record.clip.boardID = board
                record.clip.inHistory = false
                record.clip.position = next
                try insert(record)
                if let thumbnail { try setThumbnail(thumbnail, for: record.clip.id) }
                copies.append(record.clip.id)
            }
        }
        return copies
    }

    // Both leave rows that keep their place alone, because every changed row syncs again.

    public func reorderClips(_ ids: [UUID]) throws {
        try db.transaction {
            for (index, id) in ids.enumerated() {
                let position = Database.Value.real(Double(index + 1))
                try db.run("UPDATE clips SET position = ? WHERE id = ? AND position <> ?", [position, .init(id), position])
            }
        }
    }

    public func reorderBoards(_ ids: [UUID]) throws {
        func move(_ condition: String) throws {
            for (index, id) in ids.enumerated() {
                let position = Database.Value.real(Double(index + 1))
                try db.run("UPDATE boards SET position = ? WHERE id = ? AND position <> ? AND \(condition)", [position, .init(id), position])
            }
        }
        try db.transaction {
            try move("vault IS NULL")
            // Everybody orders their own list, and a shared folder may be view-only here.
            try unrecorded { try move("vault IS NOT NULL") }
        }
    }

    // MARK: Suggestions

    public func recordPaste(_ clip: Clip, into target: String) throws {
        try db.run("INSERT INTO pastes VALUES (?,?,?,?)",
                   [.text(target), .init(clip.id), .text(clip.kind.rawValue), .real(Date().timeIntervalSince1970)])
    }

    /// Recent clips ranked by what was pasted into this app before, then by age.
    /// Copies of a clip, such as one on a shared board, count as one and are listed once.
    public func suggestions(for target: String?, limit: Int = 12, now: Date = Date()) throws -> [Clip] {
        var query = ClipQuery(scope: .everywhere)
        query.limit = 200
        let candidates = try fetch(query)
        let past = try db.rows("SELECT clip, kind FROM pastes WHERE target = ? ORDER BY at DESC LIMIT 200",
                               [.text(target ?? "")]) { (clip: $0.uuid(0), kind: $0.string(1) ?? "") }
        let kinds = Dictionary(past.map { ($0.kind, 1.0) }, uniquingKeysWith: +)
        let contents = Dictionary(candidates.map { ($0.id, $0.fingerprint) }) { a, _ in a }
        let pastes = Dictionary(past.compactMap { paste in paste.clip.flatMap { contents[$0] }.map { ($0, 1.0) } }, uniquingKeysWith: +)
        func score(_ clip: Clip) -> Double {
            let hours = max(0, now.timeIntervalSince(clip.createdAt)) / 3600
            let recency = 2 / (1 + hours / 4)
            let kind = past.isEmpty ? 0 : 1.5 * (kinds[clip.kind.rawValue] ?? 0) / Double(past.count)
            let copiedThere = clip.sourceID != nil && clip.sourceID == target ? 0.75 : 0
            return recency + kind + min(pastes[clip.fingerprint] ?? 0, 4) * 0.5 - copiedThere
        }
        var listed = Set<String>()
        return candidates.map { ($0, score($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.inHistory && !$1.0.inHistory }
            .filter { listed.insert($0.0.fingerprint).inserted }
            .prefix(limit).map(\.0)
    }

    private static func clip(_ row: Database.Row) -> Clip {
        var clip = Clip(id: row.uuid(0) ?? UUID(), kind: ClipKind(rawValue: row.string(1) ?? "") ?? .text,
             title: row.string(2), text: row.string(3) ?? "", recognizedText: row.string(4),
             linkTitle: row.string(5), sourceID: row.string(6), sourceName: row.string(7),
             createdAt: Date(timeIntervalSince1970: row.double(8)), boardID: row.uuid(9),
             position: row.double(10), inHistory: row.int(11) == 1, fingerprint: row.string(12) ?? "")
        clip.deviceName = row.string(13)
        return clip
    }
}
