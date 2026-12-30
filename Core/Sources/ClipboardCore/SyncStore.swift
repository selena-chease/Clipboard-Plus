import Foundation

/// Orders two changes to the same record: the later one wins, and the device breaks ties.
public struct SyncVersion: Comparable, Hashable, Sendable {
    public var modified: Int
    public var device: String

    public static func < (a: SyncVersion, b: SyncVersion) -> Bool {
        (a.modified, a.device) < (b.modified, b.device)
    }
}

/// What the store knows about one record's sync state.
struct SyncEntry {
    enum Life: Int { case live, deleted, expired }
    var id: String
    var kind: String
    var vault: String
    var version: SyncVersion
    var isDirty: Bool
    var life: Life
}

/// A change read from a sync folder.
struct IncomingChange {
    enum Body {
        case clip(ClipRecord, thumbnail: Data?)
        case board(Board)
        case setting(String)
        case deleted
    }
    var id: String
    var kind: String
    var version: SyncVersion
    var body: Body
}

public struct SyncFolderInfo: Equatable, Sendable {
    /// Empty for the user's own history and boards.
    public var vault: String
    public var path: String
    public var boardID: UUID?

    public init(vault: String, path: String, boardID: UUID?) {
        self.vault = vault
        self.path = path
        self.boardID = boardID
    }
}

/// Triggers record every change in the `sync` table, including those made by the separate AI tool process.
extension ClipStore {
    func prepareSync() throws {
        let version = try db.rows("PRAGMA user_version") { $0.int(0) }.first ?? 0
        if version < 2 {
            try db.transaction {
                // Another process may have migrated while this one waited for the lock.
                guard try db.rows("PRAGMA user_version", [], { $0.int(0) }).first ?? 0 < 2 else { return }
                try db.script("""
                    ALTER TABLE clips ADD COLUMN device TEXT;
                    ALTER TABLE boards ADD COLUMN vault TEXT;
                    CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                    CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                    CREATE TABLE vaults (id TEXT PRIMARY KEY, path TEXT NOT NULL, board TEXT);
                    CREATE TABLE sync (
                        id TEXT PRIMARY KEY, kind TEXT NOT NULL, vault TEXT NOT NULL, modified INTEGER NOT NULL,
                        device TEXT NOT NULL, dirty INTEGER NOT NULL, deleted INTEGER NOT NULL);
                    CREATE INDEX sync_dirty ON sync(vault, dirty);
                    INSERT INTO meta VALUES ('device', '\(UUID().uuidString.prefix(8))');
                    INSERT INTO sync SELECT id, 'board', '', CAST(unixepoch('subsec') * 1000 AS INTEGER), (SELECT value FROM meta WHERE key = 'device'), 1, 0 FROM boards;
                    INSERT INTO sync SELECT id, 'clip', '', CAST(created * 1000 AS INTEGER), (SELECT value FROM meta WHERE key = 'device'), 1, 0 FROM clips;
                    """)
                let tables = [("clips", "clip", "id", "coalesce((SELECT vault FROM boards WHERE id = new.board), '')"),
                              ("boards", "board", "id", "coalesce(new.vault, '')"), ("settings", "setting", "key", "''")]
                for (table, kind, key, vault) in tables {
                    for (event, row, deleted) in [("INSERT", "new", 0), ("UPDATE", "new", 0), ("DELETE", "old", 1)] {
                        // A record stays in the vault it was created in. No upsert here: an outer
                        // INSERT OR REPLACE would change how SQLite resolves its conflict.
                        try db.script("""
                            CREATE TRIGGER sync_\(table)_\(event.lowercased()) AFTER \(event) ON \(table)
                            WHEN NOT EXISTS (SELECT 1 FROM meta WHERE key = 'quiet') BEGIN
                                UPDATE sync SET modified = max(CAST(unixepoch('subsec') * 1000 AS INTEGER), modified + 1),
                                    device = (SELECT value FROM meta WHERE key = 'device'), dirty = 1, deleted = \(deleted)
                                    WHERE id = \(row).\(key);
                                INSERT INTO sync SELECT \(row).\(key), '\(kind)', \(event == "DELETE" ? "''" : vault),
                                    CAST(unixepoch('subsec') * 1000 AS INTEGER), (SELECT value FROM meta WHERE key = 'device'), 1, \(deleted)
                                    WHERE NOT EXISTS (SELECT 1 FROM sync WHERE id = \(row).\(key));
                            END
                            """)
                    }
                }
                try db.script("PRAGMA user_version = 2")
            }
        }
    }

    /// Runs changes that must not count as the user's own. The mark never leaves the transaction,
    /// so other connections keep recording theirs.
    func quietly(_ body: () throws -> Void) throws {
        try db.transaction { try unrecorded(body) }
    }

    /// The same for a part of a transaction. If `body` fails, the caller's rollback removes the mark.
    func unrecorded(_ body: () throws -> Void) throws {
        try db.run("INSERT OR REPLACE INTO meta VALUES ('quiet', '1')")
        try body()
        try db.run("DELETE FROM meta WHERE key = 'quiet'")
    }

    public var deviceID: String {
        get throws { try db.rows("SELECT value FROM meta WHERE key = 'device'") { $0.string(0) ?? "" }.first ?? "" }
    }

    // MARK: Settings shared by all of the user's Macs

    public func setting(_ key: String) throws -> String? {
        try db.rows("SELECT value FROM settings WHERE key = ?", [.text(key)]) { $0.string(0) }.first ?? nil
    }

    public func setSetting(_ key: String, _ value: String) throws {
        guard try setting(key) != value else { return }
        try db.run("INSERT OR REPLACE INTO settings VALUES (?,?)", [.text(key), .text(value)])
    }

    // MARK: Folders

    public func syncFolders() throws -> [SyncFolderInfo] {
        try db.rows("SELECT id, path, board FROM vaults ORDER BY id") {
            SyncFolderInfo(vault: $0.string(0) ?? "", path: $0.string(1) ?? "", boardID: $0.uuid(2))
        }
    }

    public func addSyncFolder(_ info: SyncFolderInfo) throws {
        try db.transaction {
            try db.run("INSERT OR REPLACE INTO vaults VALUES (?,?,?)", [.text(info.vault), .text(info.path), .init(info.boardID)])
            // Send everything: this folder may never have seen it.
            try db.run("UPDATE sync SET dirty = 1 WHERE vault = ? AND deleted = 0", [.text(info.vault)])
        }
    }

    public func removeSyncFolder(_ vault: String) throws {
        try db.run("DELETE FROM vaults WHERE id = ?", [.text(vault)])
    }

    /// Takes a shared board off this Mac and leaves it in place for everybody else.
    public func leaveSharedBoard(vault: String) throws {
        guard !vault.isEmpty else { return }
        try quietly {
            try db.run("DELETE FROM clips WHERE board IN (SELECT id FROM boards WHERE vault = ?)", [.text(vault)])
            try db.run("DELETE FROM boards WHERE vault = ?", [.text(vault)])
            try db.run("DELETE FROM sync WHERE vault = ?", [.text(vault)])
            try db.run("DELETE FROM vaults WHERE id = ?", [.text(vault)])
            try db.run("DELETE FROM meta WHERE key = ?", [.text("owner:" + vault)])
        }
    }

    public func setOwnsSharedBoard(_ vault: String) throws {
        try db.run("INSERT OR REPLACE INTO meta VALUES (?, '1')", [.text("owner:" + vault)])
    }

    public func ownsSharedBoard(_ vault: String) throws -> Bool {
        try !db.rows("SELECT 1 FROM meta WHERE key = ?", [.text("owner:" + vault)], { _ in 1 }).isEmpty
    }

    /// True once the owner's deletion of a shared board has arrived.
    public func sharedBoardHasEnded(_ info: SyncFolderInfo) throws -> Bool {
        guard let board = info.boardID, !info.vault.isEmpty else { return false }
        return try !db.rows("SELECT 1 FROM sync WHERE id = ? AND vault = ? AND deleted = 1 AND dirty = 0", [.init(board), .text(info.vault)], { _ in 1 }).isEmpty
    }

    /// Replaces a board with a copy in another vault: shared when `vault` is set, private when nil.
    /// Clips that are also in history stay there.
    @discardableResult
    public func moveBoard(_ board: Board, toVault vault: String?, id: UUID = UUID()) throws -> Board {
        var copy = try createBoard(name: board.name, color: board.color, id: id, sharedVault: vault)
        copy.position = board.position
        try update(copy)
        var query = ClipQuery(scope: .board(board.id))
        query.limit = .max
        try duplicate(try fetch(query).map(\.id), to: copy.id)
        try deleteBoard(board)
        return copy
    }

    // MARK: Reading and applying changes

    private static func entry(_ row: Database.Row) -> SyncEntry {
        SyncEntry(id: row.string(0) ?? "", kind: row.string(1) ?? "", vault: row.string(2) ?? "",
                  version: SyncVersion(modified: row.int(3), device: row.string(4) ?? ""),
                  isDirty: row.int(5) == 1, life: .init(rawValue: row.int(6)) ?? .live)
    }

    func syncEntries() throws -> [String: SyncEntry] {
        let entries = try db.rows("SELECT id, kind, vault, modified, device, dirty, deleted FROM sync", [], Self.entry)
        return Dictionary(entries.map { ($0.id, $0) }) { a, _ in a }
    }

    func dirtyEntries(vault: String) throws -> [SyncEntry] {
        try db.rows("""
            SELECT id, kind, vault, modified, device, dirty, deleted FROM sync WHERE dirty = 1 AND vault = ?
            ORDER BY kind = 'clip', modified
            """, [.text(vault)], Self.entry)
    }

    /// True when a change waits for one of the folders this Mac syncs with.
    public func hasUnsentChanges() throws -> Bool {
        try !db.rows("SELECT 1 FROM sync WHERE dirty = 1 AND vault IN (SELECT id FROM vaults) LIMIT 1", [], { _ in 1 }).isEmpty
    }

    /// Marks a change as sent, unless the record changed again meanwhile.
    func markSent(_ entry: SyncEntry) throws {
        try db.run("UPDATE sync SET dirty = 0 WHERE id = ? AND modified = ?", [.text(entry.id), .int(entry.version.modified)])
    }

    func forget(_ entry: SyncEntry) throws {
        try db.run("DELETE FROM sync WHERE id = ? AND deleted > 0", [.text(entry.id)])
    }

    /// Applies one change if it is newer than what this Mac has. Returns false when it has to wait
    /// for something else, such as a clip whose board has not arrived yet.
    func apply(_ change: IncomingChange, vault: String) throws -> Bool {
        var isDone = true
        try quietly {
            let current = try db.rows("SELECT id, kind, vault, modified, device, dirty, deleted FROM sync WHERE id = ?",
                                      [.text(change.id)], Self.entry).first
            if let current {
                // A shared folder must not touch records that live elsewhere.
                guard current.vault == vault, current.kind == change.kind else { return }
                guard change.version > current.version else { return }
            }
            var isDirty = false
            switch change.body {
            case .clip(var record, let thumbnail):
                if let board = record.clip.boardID, try !hasBoard(board) {
                    let isGone = try !db.rows("SELECT 1 FROM sync WHERE id = ? AND deleted = 1", [.init(board)], { _ in 1 }).isEmpty
                    guard isGone, vault.isEmpty else {
                        isDone = isGone
                        return
                    }
                    // The board was deleted on another Mac while this clip was being added to it.
                    record.clip.boardID = nil
                    record.clip.inHistory = true
                }
                try insert(record)
                if let thumbnail { try setThumbnail(thumbnail, for: record.clip.id) }
            case .board(let board):
                if try hasBoard(board.id) {
                    // Everybody orders their own list, so a shared board keeps its place here.
                    try db.run("UPDATE boards SET name = ?, color = ?, position = CASE WHEN vault IS NULL THEN ? ELSE position END, locked = ? WHERE id = ?",
                               [.text(board.name), .int(board.color), .real(board.position), .int(board.isLocked && vault.isEmpty ? 1 : 0), .init(board.id)])
                } else {
                    try createBoard(name: board.name, color: board.color, id: board.id, sharedVault: vault.isEmpty ? nil : vault)
                    if vault.isEmpty {
                        var board = board
                        board.sharedVault = nil
                        try update(board)
                    }
                }
            case .setting(let value):
                var value = value
                // Joining an existing set of Macs must not suddenly shorten anyone's history.
                if change.id == Self.retentionKey, current?.isDirty == true, let mine = try setting(change.id),
                   let a = Int(mine).flatMap(Retention.init), let b = Int(value).flatMap(Retention.init), a.isLonger(than: b) {
                    value = mine
                    isDirty = true
                }
                try db.run("INSERT OR REPLACE INTO settings VALUES (?,?)", [.text(change.id), .text(value)])
            case .deleted:
                switch change.kind {
                case "clip": try db.run("DELETE FROM clips WHERE id = ?", [.text(change.id)])
                case "board":
                    if vault.isEmpty {
                        // Clips the other Mac did not know about are kept in history.
                        try db.run("UPDATE clips SET board = NULL, in_history = 1 WHERE board = ?", [.text(change.id)])
                    } else {
                        try db.run("DELETE FROM clips WHERE board = ?", [.text(change.id)])
                    }
                    try db.run("DELETE FROM boards WHERE id = ?", [.text(change.id)])
                default: break
                }
            }
            var version = change.version
            if isDirty { version = SyncVersion(modified: version.modified + 1, device: try deviceID) }
            var isDeleted = 0
            if case .deleted = change.body { isDeleted = 1 }
            try db.run("INSERT OR REPLACE INTO sync VALUES (?,?,?,?,?,?,?)",
                       [.text(change.id), .text(change.kind), .text(vault), .int(version.modified), .text(version.device), .int(isDirty ? 1 : 0), .int(isDeleted)])
        }
        return isDone
    }

    public static let retentionKey = "retention"
}

extension Retention {
    func isLonger(than other: Retention) -> Bool {
        self != other && (self == .forever || (other != .forever && rawValue > other.rawValue))
    }
}
