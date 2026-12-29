import AppKit
import ClipboardCore
import SystemConfiguration

/// Keeps the codes that open sync folders. Test runs use a file instead of the user's keychain.
private enum KeyVault {
    private static let testFile = AppEnvironment.isTestRun ? AppEnvironment.dataDirectory.appendingPathComponent("test-codes.json") : nil

    private static func query(_ vault: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Clipboard Plus sync", kSecAttrAccount: vault.isEmpty ? "main" : vault]
    }

    static func load(_ vault: String) -> SyncKey? {
        if let testFile {
            let codes = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: testFile))) ?? [:]
            return codes[vault].flatMap(SyncKey.init(code:))
        }
        var result: CFTypeRef?
        let query = query(vault).merging([kSecReturnData: true]) { a, _ in a }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return SyncKey(code: String(decoding: data, as: UTF8.self))
    }

    static func save(_ key: SyncKey?, _ vault: String) throws {
        if let testFile {
            var codes = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: testFile))) ?? [:]
            codes[vault] = key?.code
            return try JSONEncoder().encode(codes).write(to: testFile)
        }
        SecItemDelete(query(vault) as CFDictionary)
        guard let key else { return }
        let item = query(vault).merging([kSecValueData: Data(key.code.utf8), kSecAttrLabel: "Clipboard Plus sync code"]) { a, _ in a }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

@MainActor @Observable
final class SyncManager {
    struct Status: Equatable {
        var lastSync: Date?
        var error: String?
        var summary = SyncFolder.Summary()
    }

    /// The name other Macs show for clips copied here.
    static let deviceName = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"

    private(set) var folders: [SyncFolderInfo] = []
    private(set) var status: [String: Status] = [:]
    private(set) var isSyncing = false
    @ObservationIgnored var onReceive: () -> Void = {}
    @ObservationIgnored var onSharingEnded: (Board?) -> Void = { _ in }
    @ObservationIgnored private let store: ClipStore
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var runsAgain = false
    /// Read once: macOS may ask the user each time. Nil means it couldn't be read.
    @ObservationIgnored private var keys: [String: SyncKey?] = [:]
    /// Reading a file can wait for iCloud to download it, so all folder work happens here.
    @ObservationIgnored private let worker = DispatchQueue(label: "clipboard-plus.sync", qos: .utility)

    init(store: ClipStore) {
        self.store = store
        folders = (try? store.syncFolders()) ?? []
    }

    var isOn: Bool { main != nil }
    var main: SyncFolderInfo? { folders.first { $0.vault.isEmpty } }

    func start() {
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.syncNow() } }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        syncNow()
    }

    func folder(of board: Board) -> SyncFolderInfo? { folders.first { $0.vault == board.sharedVault } }
    func code(for vault: String) -> String? { key(for: vault)?.code }

    private func key(for vault: String) -> SyncKey? {
        if let known = keys[vault] { return known }
        let key = KeyVault.load(vault)
        keys[vault] = .some(key)
        return key
    }

    /// The user asked for it, so a code that couldn't be read gets another try.
    func retry() {
        keys = keys.filter { $0.value != nil }
        syncNow()
    }

    /// False for a shared board in a folder this person may only view.
    func canChange(_ board: Board) -> Bool {
        guard board.isShared else { return true }
        guard let path = folder(of: board)?.path else { return false }
        let records = path + "/records"
        return FileManager.default.isWritableFile(atPath: FileManager.default.fileExists(atPath: records) ? records : path)
    }

    /// Syncs soon after a change; several quick changes go together.
    func changed() {
        guard !folders.isEmpty else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { syncNow() }
        }
    }

    func syncNow() {
        guard !folders.isEmpty else { return }
        guard !isSyncing else { return runsAgain = true }
        isSyncing = true
        Task {
            repeat {
                runsAgain = false
                for info in folders { await run(info) }
            } while runsAgain
            isSyncing = false
        }
    }

    private func run(_ info: SyncFolderInfo) async {
        let result = await perform(info)
        // The folder may have been removed while the work was running.
        guard folders.contains(info) else { return }
        switch result {
        case .success(let summary):
            status[info.vault] = Status(lastSync: Date(), summary: summary)
            if summary.received > 0 { onReceive() }
            if (try? store.sharedBoardHasEnded(info)) == true {
                try? forget(info.vault)
                onSharingEnded(nil)
            }
        case .failure(let error):
            status[info.vault, default: Status()].error = error.localizedDescription
        }
    }

    private func perform(_ info: SyncFolderInfo) async -> Result<SyncFolder.Summary, Error> {
        guard let key = key(for: info.vault) else { return .failure(SyncFolderError.noCode) }
        let directory = AppEnvironment.dataDirectory
        return await withCheckedContinuation { continuation in
            worker.async {
                continuation.resume(returning: Result {
                    // A connection of its own, so long reads never block the interface.
                    try SyncFolder(store: ClipStore(directory: directory), root: URL(fileURLWithPath: info.path), key: key).sync()
                })
            }
        }
    }

    // MARK: The user's own Macs

    /// Finds or creates the sync folder in the place the user picked.
    func root(in place: URL) -> URL {
        SyncFolder.exists(at: place) ? place : place.appendingPathComponent("Clipboard Plus Sync")
    }

    func turnOn(at root: URL, key: SyncKey) throws {
        if !SyncFolder.exists(at: root) { _ = try SyncFolder.create(at: root, key: key) }
        let folder = try SyncFolder(store: store, root: root, key: key)
        guard folder.boardID == nil else { throw SyncFolderError.wrongKind }
        try add(SyncFolderInfo(vault: "", path: root.path, boardID: nil), key)
    }

    func turnOff() throws { try forget("") }

    private func add(_ info: SyncFolderInfo, _ key: SyncKey) throws {
        try KeyVault.save(key, info.vault)
        keys[info.vault] = .some(key)
        try store.addSyncFolder(info)
        folders = try store.syncFolders()
        syncNow()
    }

    private func forget(_ vault: String) throws {
        if vault.isEmpty { try store.removeSyncFolder("") } else { try store.leaveSharedBoard(vault: vault) }
        try? KeyVault.save(nil, vault)
        keys[vault] = nil
        status[vault] = nil
        folders = try store.syncFolders()
    }

    // MARK: Shared boards

    func share(_ board: Board, at root: URL) throws -> Board {
        let key = SyncKey(), id = UUID()
        let vault = try SyncFolder.create(at: root, key: key, boardID: id)
        try KeyVault.save(key, vault)
        keys[vault] = .some(key)
        try store.addSyncFolder(SyncFolderInfo(vault: vault, path: root.path, boardID: id))
        try store.setOwnsSharedBoard(vault)
        folders = try store.syncFolders()
        let shared = try store.moveBoard(board, toVault: vault, id: id)
        syncNow()
        return shared
    }

    func join(at root: URL, key: SyncKey) throws -> UUID {
        let folder = try SyncFolder(store: store, root: root, key: key)
        guard let board = folder.boardID else { throw SyncFolderError.wrongKind }
        if !folders.contains(where: { $0.vault == folder.folderID }) {
            try add(SyncFolderInfo(vault: folder.folderID, path: root.path, boardID: board), key)
        }
        return board
    }

    func owns(_ board: Board) -> Bool { board.sharedVault.map { (try? store.ownsSharedBoard($0)) ?? false } ?? false }

    func leave(_ board: Board) throws {
        if let vault = board.sharedVault { try forget(vault) }
    }

    /// Ends sharing for everybody. The owner keeps a private copy, unless the board is being deleted.
    func stopSharing(_ board: Board, keepsCopy: Bool) async throws {
        guard let info = folder(of: board) else { return }
        guard SyncFolder.exists(at: URL(fileURLWithPath: info.path)) else { throw SyncFolderError.notFound }
        var copy: Board?
        if keepsCopy { copy = try store.moveBoard(board, toVault: nil) } else { try store.deleteBoard(board) }
        // The others learn about it from the folder, so send this before letting go of it.
        _ = try await perform(info).get()
        try forget(info.vault)
        onSharingEnded(copy)
    }
}
