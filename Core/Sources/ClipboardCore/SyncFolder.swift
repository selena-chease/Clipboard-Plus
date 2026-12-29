import CryptoKit
import Foundation

/// The secret that opens a sync folder. People carry it between Macs as a short code.
public struct SyncKey: Equatable, Sendable {
    private static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    let secret: Data

    public init() { secret = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) } }

    /// Reads a code, ignoring case, spaces and dashes. The last character catches typing mistakes.
    public init?(code: String) {
        let letters = code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let values = letters.compactMap { Self.alphabet.firstIndex(of: $0) }
        guard letters.count == 27, values.count == 27, Self.checksum(values.dropLast()) == values.last else { return nil }
        var bytes: [UInt8] = [], buffer = 0, bits = 0
        for value in values.dropLast() {
            buffer = (buffer << 5 | value) & 0xFFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(buffer >> bits & 0xFF))
            }
        }
        secret = Data(bytes)
    }

    public var code: String {
        var values: [Int] = [], buffer = 0, bits = 0
        for byte in secret {
            buffer = (buffer << 8 | Int(byte)) & 0xFFFF
            bits += 8
            while bits >= 5 {
                bits -= 5
                values.append(buffer >> bits & 31)
            }
        }
        if bits > 0 { values.append(buffer << (5 - bits) & 31) }
        values.append(Self.checksum(values[...]))
        let letters = values.map { Self.alphabet[$0] }
        return stride(from: 0, to: letters.count, by: 9).map { String(letters[$0..<min($0 + 9, letters.count)]) }.joined(separator: "-")
    }

    private static func checksum(_ values: ArraySlice<Int>) -> Int {
        values.enumerated().reduce(7) { ($0 * 3 + $1.element * (2 * $1.offset + 1)) % 1009 } % 32
    }

    private func key(_ purpose: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data("clipboard-plus.\(purpose)".utf8), outputByteCount: 32)
    }

    /// `name` is authenticated, so a file cannot be passed off as another one.
    func seal(_ data: Data, name: String) throws -> Data {
        try AES.GCM.seal(data, using: key("files"), authenticating: Data(name.utf8)).combined!
    }

    func open(_ data: Data, name: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key("files"), authenticating: Data(name.utf8))
    }

    /// A keyed digest: the file name does not reveal which content it holds.
    func digest(_ data: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: data, using: key("names")).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

public enum SyncFolderError: Error, LocalizedError, Equatable {
    case notFound, wrongCode, noCode, unsupported, wrongKind

    public var errorDescription: String? {
        switch self {
        case .notFound: "The sync folder can't be found."
        case .wrongCode: "That code doesn't open this folder."
        case .noCode: "The code couldn't be read from your keychain. Choose Sync Now to try again."
        case .unsupported: "This folder was made by a newer version of Clipboard Plus."
        case .wrongKind: "This folder is used for something else."
        }
    }
}

/// Syncs a store with an encrypted folder that something else, such as iCloud Drive, copies between Macs.
///
/// Files are never changed after they are written. A record's file name carries its version, so two Macs
/// can't overwrite each other: the newest version wins and older files are removed. A missing file means
/// nothing by itself, so an empty or signed-out folder can't delete clips.
public final class SyncFolder {
    private struct Header: Codable {
        var format = 1
        var vault: String
        var sealed: Data
    }

    private struct Contents: Codable {
        var isBoard: Bool
        var boardID: UUID?
    }

    private struct Envelope: Codable {
        var kind: String
        var clip: Clip?
        var board: Board?
        var setting: String?
        /// Digest of the content file that belongs to a clip.
        var content: String?
    }

    private struct Content: Codable {
        var blobs: [Blob]
        var thumbnail: Data?
    }

    private struct RecordFile {
        var url: URL
        var version: SyncVersion
    }

    public struct Summary: Equatable, Sendable {
        public var received = 0
        public var sent = 0
        /// Changes whose files have not arrived completely yet.
        public var waiting = 0
        public var tooLarge = 0

        public init() {}
    }

    private static let headerName = "clipboard-plus.json"
    private static let sizeLimit = 100_000_000
    private static let tombstoneLife = 90 * 86_400_000

    private let store: ClipStore
    private let root: URL
    private let key: SyncKey
    /// The id the folder gives itself.
    public let folderID: String
    public let boardID: UUID?
    private var vault: String { boardID == nil ? "" : folderID }

    public static func exists(at root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(headerName).path)
    }

    /// Sets up a new folder: for one shared board, or for the user's own clips when `boardID` is nil.
    public static func create(at root: URL, key: SyncKey, boardID: UUID? = nil) throws -> String {
        guard !exists(at: root) else { throw SyncFolderError.wrongKind }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let contents = try JSONEncoder().encode(Contents(isBoard: boardID != nil, boardID: boardID))
        let header = Header(vault: id, sealed: try key.seal(contents, name: id))
        try JSONEncoder().encode(header).write(to: root.appendingPathComponent(headerName), options: .atomic)
        return id
    }

    public init(store: ClipStore, root: URL, key: SyncKey) throws {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(Self.headerName)),
              let header = try? JSONDecoder().decode(Header.self, from: data) else { throw SyncFolderError.notFound }
        guard header.format == 1 else { throw SyncFolderError.unsupported }
        guard let opened = try? key.open(header.sealed, name: header.vault),
              let contents = try? JSONDecoder().decode(Contents.self, from: opened) else { throw SyncFolderError.wrongCode }
        guard contents.isBoard == (contents.boardID != nil) else { throw SyncFolderError.unsupported }
        self.store = store
        self.root = root
        self.key = key
        folderID = header.vault
        boardID = contents.boardID
    }

    /// Receives, then sends. Call it off the main thread: reading can wait for a download.
    @discardableResult
    public func sync() throws -> Summary {
        guard Self.exists(at: root) else { throw SyncFolderError.notFound }
        var summary = Summary()
        var files = try listRecords()
        try receive(&files, &summary)
        try send(&files, &summary)
        return summary
    }

    // MARK: Files

    private func directory(_ name: String, _ id: String) -> URL {
        root.appendingPathComponent(name).appendingPathComponent(String(id.prefix(2)).lowercased())
    }

    private func recordName(_ id: String, _ version: SyncVersion) -> String { "\(id)_\(version.modified)_\(version.device).record" }

    private func listRecords() throws -> [String: [RecordFile]] {
        var result: [String: [RecordFile]] = [:]
        let records = root.appendingPathComponent("records")
        let manager = FileManager.default
        guard manager.fileExists(atPath: records.path) else { return [:] }
        for shard in try manager.contentsOfDirectory(at: records, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            for url in (try? manager.contentsOfDirectory(at: shard, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            where url.pathExtension == "record" {
                let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_").map(String.init)
                guard parts.count == 3, let modified = Int(parts[1]) else { continue }
                result[parts[0], default: []].append(RecordFile(url: url, version: SyncVersion(modified: modified, device: parts[2])))
            }
        }
        return result
    }

    private func read(_ url: URL) throws -> Data {
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > Self.sizeLimit { throw SyncFolderError.unsupported }
        return try key.open(try Data(contentsOf: url), name: url.lastPathComponent)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try key.seal(data, name: url.lastPathComponent).write(to: url, options: .atomic)
    }

    private func contentURL(_ id: String, _ digest: String) -> URL {
        directory("content", id).appendingPathComponent("\(id)_\(digest).content")
    }

    private func removeContent(of id: String, except digest: String? = nil) {
        let folder = directory("content", id)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix(id + "_") && name != digest.map({ "\(id)_\($0).content" }) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    // MARK: Receive

    private func receive(_ files: inout [String: [RecordFile]], _ summary: inout Summary) throws {
        let known = try store.syncEntries()
        var changes: [IncomingChange] = []
        for (id, versions) in files {
            guard let newest = versions.max(by: { $0.version < $1.version }) else { continue }
            for old in versions where old.version < newest.version { try? FileManager.default.removeItem(at: old.url) }
            files[id] = [newest]
            if let entry = known[id], entry.vault != vault || entry.version >= newest.version { continue }
            // An unreadable file is still arriving, or is not ours. Try again next time.
            guard let change = try? load(id, newest) else {
                summary.waiting += 1
                continue
            }
            changes.append(change)
        }
        func rank(_ change: IncomingChange) -> Int {
            if case .deleted = change.body { return change.kind == "board" ? 3 : 2 }
            return change.kind == "clip" ? 1 : 0
        }
        for change in changes.sorted(by: { rank($0) < rank($1) }) {
            if try store.apply(change, vault: vault) { summary.received += 1 } else { summary.waiting += 1 }
            if case .deleted = change.body, change.kind == "clip" { removeContent(of: change.id) }
        }
    }

    private func load(_ id: String, _ file: RecordFile) throws -> IncomingChange {
        let envelope = try JSONDecoder().decode(Envelope.self, from: read(file.url))
        var change = IncomingChange(id: id, kind: envelope.kind, version: file.version, body: .deleted)
        // Only accept what belongs here: other people can write to a shared folder.
        guard boardID == nil || envelope.kind == "clip" || (envelope.kind == "board" && id == boardID?.uuidString) else { throw SyncFolderError.wrongKind }
        if var clip = envelope.clip {
            guard clip.id.uuidString == id, envelope.kind == "clip", let digest = envelope.content else { throw SyncFolderError.wrongKind }
            if let boardID {
                guard clip.boardID == boardID else { throw SyncFolderError.wrongKind }
                clip.inHistory = false
            }
            let content = try JSONDecoder().decode(Content.self, from: read(contentURL(id, digest)))
            change.body = .clip(ClipRecord(clip: clip, blobs: content.blobs), thumbnail: content.thumbnail)
        } else if let board = envelope.board {
            guard board.id.uuidString == id, envelope.kind == "board" else { throw SyncFolderError.wrongKind }
            change.body = .board(board)
        } else if let setting = envelope.setting {
            guard envelope.kind == "setting" else { throw SyncFolderError.wrongKind }
            change.body = .setting(setting)
        }
        return change
    }

    // MARK: Send

    private func send(_ files: inout [String: [RecordFile]], _ summary: inout Summary) throws {
        for entry in try store.dirtyEntries(vault: vault) {
            func removeRecords() {
                files[entry.id]?.forEach { try? FileManager.default.removeItem(at: $0.url) }
                files[entry.id] = nil
            }
            if entry.life == .expired {
                removeRecords()
                removeContent(of: entry.id)
                try store.forget(entry)
                continue
            }
            var envelope = Envelope(kind: entry.kind)
            if entry.life == .live {
                switch entry.kind {
                case "clip":
                    guard let id = UUID(uuidString: entry.id), let record = try store.records([id]).first else { continue }
                    var clip = record.clip
                    if boardID != nil { clip.deviceName = nil }
                    // Images get their thumbnail from the content. Links would have to be loaded again.
                    let content = Content(blobs: record.blobs, thumbnail: clip.kind == .link ? try store.thumbnail(id) : nil)
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = .sortedKeys
                    let data = try encoder.encode(content)
                    guard data.count < Self.sizeLimit - 1000 else {
                        summary.tooLarge += 1
                        try store.markSent(entry)
                        continue
                    }
                    let digest = key.digest(data)
                    let url = contentURL(entry.id, digest)
                    if !FileManager.default.fileExists(atPath: url.path) { try write(data, to: url) }
                    removeContent(of: entry.id, except: digest)
                    envelope.clip = clip
                    envelope.content = digest
                case "board":
                    guard var board = try store.boards().first(where: { $0.id.uuidString == entry.id }) else { continue }
                    board.sharedVault = nil
                    envelope.board = board
                default:
                    guard let value = try store.setting(entry.id) else { continue }
                    envelope.setting = value
                }
            } else {
                removeContent(of: entry.id)
            }
            let url = directory("records", entry.id).appendingPathComponent(recordName(entry.id, entry.version))
            try write(try JSONEncoder().encode(envelope), to: url)
            // Only now is it safe to drop what this version replaces.
            files[entry.id]?.filter { $0.url.lastPathComponent != url.lastPathComponent }.forEach { try? FileManager.default.removeItem(at: $0.url) }
            files[entry.id] = [RecordFile(url: url, version: entry.version)]
            try store.markSent(entry)
            summary.sent += 1
        }
        // Deletions are remembered long enough for every Mac to hear about them.
        let limit = Int(Date().timeIntervalSince1970 * 1000) - Self.tombstoneLife
        for entry in try store.syncEntries().values where entry.vault == vault && entry.life == .deleted && !entry.isDirty && entry.version.modified < limit {
            files[entry.id]?.forEach { try? FileManager.default.removeItem(at: $0.url) }
            try store.forget(entry)
        }
    }
}
