import AppKit
import Carbon.HIToolbox
import ClipboardCore
import UniformTypeIdentifiers

enum ListID: Hashable {
    case history, suggested, board(UUID)
}

extension UTType {
    static let clip = UTType(exportedAs: "com.macoding.clipboardplus.clip")
    static let board = UTType(exportedAs: "com.macoding.clipboardplus.board")
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    let store: ClipStore
    let preferences = Preferences()
    let lock = BoardLock()
    let sync: SyncManager
    @ObservationIgnored let watcher = ClipboardWatcher()
    /// The windows this model opens and closes. Set by the app delegate.
    @ObservationIgnored weak var windows: WindowController?

    private(set) var boards: [Board] = []
    private(set) var clips: [Clip] = []
    var list: ListID = .history { didSet { if list != oldValue { listChanged() } } }

    var words = "" { didSet { if words != oldValue { reload(selectFirst: true) } } }
    var kinds: Set<ClipKind> = [] { didSet { reload(selectFirst: true) } }
    var sources: Set<String> = [] { didSet { reload(selectFirst: true) } }
    var boardFilter: Set<UUID> = [] { didSet { reload(selectFirst: true) } }
    var devices: Set<String> = [] { didSet { reload(selectFirst: true) } }
    var date: DateFilter? { didSet { reload(selectFirst: true) } }
    var showsFilters = false
    var isSearchFocused = false
    private(set) var allSources: [(id: String, name: String)] = []
    private(set) var allDevices: [String] = []
    @ObservationIgnored private var limit = 300

    var selection: Set<UUID> = []
    private(set) var cursor: UUID?
    @ObservationIgnored private var anchor: UUID?

    var renamingClip: UUID?
    /// True while the quick paste key is held: the cards then show their numbers.
    var showsNumbers = false
    var renamingBoard: UUID?
    var isPreviewing = false { didSet { windows?.updatePreview() } }
    private(set) var targetApp: NSRunningApplication?
    private(set) var notice: String?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    var queue = PasteQueue()
    private(set) var isQueueOpen = false
    @ObservationIgnored private var queueArmedChange: Int?
    @ObservationIgnored private var queueArmedID: UUID?
    @ObservationIgnored var dragged: [UUID] = []

    private(set) var pausedUntil: Date? { didSet { onPause() } }
    /// Lets the menu bar icon show that copies are not saved.
    @ObservationIgnored var onPause: () -> Void = {}
    @ObservationIgnored private var resumeTask: Task<Void, Never>?

    private struct UndoStep {
        let records: [ClipRecord]
        let thumbnails: [UUID: Data]
    }
    @ObservationIgnored private var undoSteps: [UndoStep] = []
    @ObservationIgnored private let images = NSCache<NSUUID, NSImage>()
    @ObservationIgnored let cardDetails = NSCache<NSString, CardDetails>()
    /// Goes up when contents change in a way the clips themselves don't show, such as new formatting for the same text.
    private(set) var contentRevision = 0

    private init() {
        do {
            store = try ClipStore(directory: AppEnvironment.dataDirectory)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Clipboard Plus can't open its clip database."
            alert.informativeText = "\(AppEnvironment.dataDirectory.path)\n\(error)"
            alert.runModal()
            exit(1)
        }
        sync = SyncManager(store: store)
        images.countLimit = 200
        watcher.rules = { [preferences, sync] in
            var rules = preferences.captureRules
            rules.ignoreOtherDevices = sync.isOn
            return rules
        }
        watcher.isPaused = { [weak self] in self?.pausedUntil != nil }
        watcher.onCopy = { [weak self] in self?.capture($0) }
        lock.onLock = { [weak self] in self?.hideLockedContent() }
        sync.onReceive = { [weak self] in self?.receivedChanges() }
        sync.onSharingEnded = { [weak self] copy in
            guard let self else { return }
            reload()
            if let copy { list = .board(copy.id) } else { show("A shared board is no longer available") }
        }
        pruneImageExports()
        loadRetention()
        applyRetention()
        reload()
    }

    // MARK: Sync

    /// The store holds the setting, because it is the same on all of the user's Macs.
    private func loadRetention() {
        attempt {
            if let value = try store.setting(ClipStore.retentionKey).flatMap(Int.init).flatMap(Retention.init) {
                if value != preferences.retention { preferences.retention = value }
            } else {
                try store.setSetting(ClipStore.retentionKey, String(preferences.retention.rawValue))
            }
        }
    }

    func setRetention(_ retention: Retention) {
        preferences.retention = retention
        attempt { try store.setSetting(ClipStore.retentionKey, String(retention.rawValue)) }
        applyRetention()
        reload()
    }

    private func receivedChanges() {
        let wasLocked = Set(boards.filter(\.isLocked).map(\.id))
        images.removeAllObjects()
        forgetCardDetails()
        loadRetention()
        reload()
        if !Set(boards.filter(\.isLocked).map(\.id)).isSubset(of: wasLocked) { hideLockedContent() }
        if let id = awaitedBoard, boards.contains(where: { $0.id == id }) {
            awaitedBoard = nil
            openShelf()
            list = .board(id)
        }
    }

    @ObservationIgnored private var awaitedBoard: UUID?

    /// Opens a board that was just joined, once its first clips have arrived.
    func openWhenAvailable(_ id: UUID) {
        awaitedBoard = id
        if boards.contains(where: { $0.id == id }) { receivedChanges() }
    }

    /// Explains itself and returns false when a clip or board belongs to a folder that is view-only here.
    private func mayChange(_ clips: [Clip], on extra: Board? = nil) -> Bool {
        let touched = boards.filter { board in board.isShared && (board.id == extra?.id || clips.contains { $0.boardID == board.id }) }
        guard let board = touched.first(where: { !sync.canChange($0) }) else { return true }
        show("You can only view “\(board.name)”")
        return false
    }

    /// Runs a store change and tells the user if it fails. Returns true if it worked.
    @discardableResult
    private func attempt(_ body: () throws -> Void) -> Bool {
        do {
            try body()
            return true
        } catch {
            show("That didn't work: \(error)")
            return false
        }
    }

    private func forgetCardDetails() {
        cardDetails.removeAllObjects()
        contentRevision += 1
    }

    func show(_ message: String) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { notice = nil }
        }
    }

    // MARK: Capture

    private func capture(_ record: ClipRecord) {
        attempt {
            var record = record
            record.clip.deviceName = SyncManager.deviceName
            let clip = try store.add(record)
            // The same text can come back with other formatting.
            cardDetails.removeObject(forKey: Self.detailsKey(clip))
            enrich(clip, blobs: record.blobs)
            if isQueueOpen {
                queue.add([clip])
                armQueue()
            }
        }
        reload()
    }

    func enrich(_ clip: Clip, blobs: [Blob]) {
        if clip.kind == .image, clip.recognizedText == nil, let data = PasteboardIO.imageData(blobs) {
            Task {
                guard let text = await TextRecognition.text(in: data), var latest = try? store.clip(clip.id),
                      latest.fingerprint == clip.fingerprint else { return }
                latest.recognizedText = text
                try? store.update(latest)
                reload()
            }
        }
        if clip.kind == .link, clip.linkTitle == nil, preferences.fetchesLinkPreviews,
           let url = URL(string: clip.text), Classifier.isSafeToFetch(url) {
            Task {
                let (title, image) = await LinkPreview.fetch(url)
                guard var latest = try? store.clip(clip.id), latest.fingerprint == clip.fingerprint else { return }
                latest.linkTitle = title
                // The update makes the clip sync again, so the picture has to be there first.
                if let image { try? store.setThumbnail(image, for: clip.id) }
                try? store.update(latest)
                reload()
            }
        }
    }

    func applyRetention() {
        attempt { try store.applyRetention(preferences.retention) }
    }

    func eraseHistory() {
        attempt { try store.eraseHistory() }
        // Undo and the queue would otherwise still hold what was erased.
        undoSteps.removeAll()
        images.removeAllObjects()
        forgetCardDetails()
        try? FileManager.default.removeItem(at: imageExportDirectory)
        if isQueueOpen { armQueue() }
        reload()
    }

    func pause(for seconds: TimeInterval?) {
        resumeTask?.cancel()
        pausedUntil = seconds.map { Date().addingTimeInterval($0) } ?? .distantFuture
        guard let seconds else { return }
        resumeTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { resume() }
        }
    }

    func resume() {
        resumeTask?.cancel()
        watcher.check() // Skip whatever was copied during the pause.
        pausedUntil = nil
    }

    // MARK: Lists

    var isSearching: Bool { query.isSearching }

    var query: ClipQuery {
        var query = ClipQuery(words: words)
        query.kinds = kinds
        query.sources = sources
        query.boards = boardFilter
        query.devices = devices
        query.date = date
        query.limit = limit
        if query.isSearching {
            query.scope = .everywhere
        } else if case .board(let id) = list {
            query.scope = .board(id)
        }
        return query
    }

    var currentBoard: Board? {
        guard case .board(let id) = list else { return nil }
        return boards.first { $0.id == id }
    }

    var needsUnlock: Bool { !isSearching && currentBoard?.isLocked == true && !lock.isUnlocked }

    var lists: [ListID] {
        [.history] + (preferences.showsSuggestions ? [.suggested] : []) + boards.map { .board($0.id) }
    }

    func reload(selectFirst: Bool = false) {
        attempt {
            boards = try store.boards()
            if case .board(let id) = list, !boards.contains(where: { $0.id == id }) { list = .history }
            if needsUnlock {
                clips = []
            } else if list == .suggested, !isSearching {
                clips = try store.suggestions(for: targetApp?.bundleIdentifier)
            } else {
                clips = try store.fetch(query)
            }
            allSources = try store.sources()
            allDevices = try store.devices()
        }
        let visible = Set(clips.map(\.id))
        selection.formIntersection(visible)
        if selectFirst || selection.isEmpty { select(clips.first?.id) }
        windows?.updatePreview()
        if let unsent = try? store.hasUnsentChanges(), unsent { sync.changed() }
    }

    /// True when only the first part of a long list is loaded.
    var hasMore: Bool { clips.count >= limit }

    func loadMore(after clip: Clip) {
        guard hasMore, clip.id == clips.last?.id else { return }
        limit += 300
        reload()
    }

    private func listChanged() {
        limit = 300
        reload(selectFirst: true)
        if needsUnlock { unlock() }
    }

    func unlock() {
        Task {
            if await lock.unlock() { reload(selectFirst: true) }
            windows?.focusShelf()
        }
    }

    func step(_ offset: Int) {
        clearSearch()
        let index = (lists.firstIndex(of: list) ?? 0) + offset
        list = lists[(index + lists.count) % lists.count]
    }

    func clearSearch() {
        words = ""
        if !kinds.isEmpty { kinds = [] }
        if !sources.isEmpty { sources = [] }
        if !boardFilter.isEmpty { boardFilter = [] }
        if !devices.isEmpty { devices = [] }
        if date != nil { date = nil }
        showsFilters = false
        isSearchFocused = false
    }

    // MARK: Selection

    var selectedClips: [Clip] { clips.filter { selection.contains($0.id) } }
    var cursorClip: Clip? { clips.first { $0.id == cursor } }

    func select(_ id: UUID?) {
        selection = id.map { [$0] } ?? []
        cursor = id
        anchor = id
        if isPreviewing { windows?.updatePreview() }
    }

    func click(_ clip: Clip) {
        let flags = NSEvent.modifierFlags
        isSearchFocused = false
        if flags.contains(.shift) {
            extend(to: clip.id)
        } else if flags.contains(.command) {
            if selection.contains(clip.id), selection.count > 1 { selection.remove(clip.id) } else { selection.insert(clip.id) }
            cursor = clip.id
            anchor = clip.id
        } else {
            select(clip.id)
        }
    }

    private func extend(to id: UUID) {
        guard let from = clips.firstIndex(where: { $0.id == anchor }), let to = clips.firstIndex(where: { $0.id == id }) else { return select(id) }
        selection = Set(clips[min(from, to)...max(from, to)].map(\.id))
        cursor = id
    }

    private func move(_ offset: Int, extending: Bool) {
        guard let index = clips.firstIndex(where: { $0.id == cursor }) else { return select(clips.first?.id) }
        let id = clips[min(max(index + offset, 0), clips.count - 1)].id
        if extending { extend(to: id) } else { select(id) }
    }

    /// The clips an action on `clip` applies to: the selection if the clip is part of it.
    func group(for clip: Clip) -> [Clip] {
        selection.contains(clip.id) ? selectedClips : [clip]
    }

    // MARK: Shelf

    func openShelf() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            targetApp = front
        } else if NSApp.keyWindow?.canBecomeMain == true {
            targetApp = nil // One of our own windows, such as the editor, gets the paste.
        }
        lock.shelfOpened()
        sync.syncNow()
        clearSearch()
        applyRetention()
        if needsUnlock { list = .history }
        reload(selectFirst: true)
        windows?.showShelf()
    }

    func closeShelf() {
        isPreviewing = false
        renamingClip = nil
        renamingBoard = nil
        lock.shelfClosed()
        windows?.hideShelf()
    }

    func toggleShelf() {
        windows?.isShelfVisible == true ? closeShelf() : openShelf()
    }

    // MARK: Pasting

    func paste(_ clips: [Clip], plain: Bool = false) {
        guard !clips.isEmpty else { return }
        guard write(clips, plain: plain || preferences.alwaysPlainText) else { return }
        if let target = targetApp?.bundleIdentifier { for clip in clips { try? store.recordPaste(clip, into: target) } }
        finishPaste()
    }

    private func finishPaste() {
        guard preferences.pastesToActiveApp, DirectPaste.isAllowed else {
            show("Copied. Press ⌘V to paste.")
            Task {
                try? await Task.sleep(for: .seconds(0.9))
                closeShelf()
            }
            return
        }
        closeShelf()
        Task {
            await returnToTarget()
            try? await Task.sleep(for: .milliseconds(120))
            DirectPaste.pressPaste()
            try? await Task.sleep(for: .milliseconds(400))
            armQueue()
        }
    }

    /// A question or a password prompt can leave this app in front, where the paste would go nowhere.
    private func returnToTarget() async {
        guard NSApp.isActive, let target = targetApp, !target.isTerminated else { return }
        NSApp.yieldActivation(to: target)
        target.activate()
        for _ in 0..<20 where !target.isActive { try? await Task.sleep(for: .milliseconds(25)) }
    }

    @discardableResult
    private func write(_ clips: [Clip], plain: Bool) -> Bool {
        do {
            let records = try store.records(clips.map(\.id))
            guard records.count == clips.count,
                  PasteboardIO.write(records, plain: plain, to: AppEnvironment.pasteboard) else {
                show("The selected content could not be copied.")
                return false
            }
            return true
        } catch { show("Couldn't copy: \(error.localizedDescription)"); return false }
    }

    func copy(_ clips: [Clip]) {
        guard write(clips, plain: preferences.alwaysPlainText) else { return }
        show(clips.count == 1 ? "Copied" : "Copied \(clips.count) clips")
    }

    // Image files stay available long enough for apps to complete file-URL paste/upload.
    private var imageExportDirectory: URL { AppEnvironment.dataDirectory.appendingPathComponent("Temporary Image Exports", isDirectory: true) }

    private func pruneImageExports() {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-86_400)
        for folder in (try? fm.contentsOfDirectory(at: imageExportDirectory, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let date = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate, date < cutoff {
                try? fm.removeItem(at: folder)
            }
        }
    }

    func transferImagesAsFiles(_ clips: [Clip], paste: Bool) {
        do {
            pruneImageExports()
            let records = try store.records(clips.map(\.id))
            let urls = try records.flatMap { try PasteboardIO.exportImageFiles($0, to: imageExportDirectory) }
            guard let record = PasteboardIO.fileRecord(urls),
                  PasteboardIO.write([record], plain: false, to: AppEnvironment.pasteboard) else {
                return show("Couldn't prepare image files.")
            }
            if paste { finishPaste() } else { show("Copied \(urls.count) image file\(urls.count == 1 ? "" : "s")") }
        } catch { show("Couldn't prepare image files: \(error.localizedDescription)") }
    }

    func open(_ clips: [Clip]) {
        for clip in clips {
            if clip.kind == .link, let url = URL(string: clip.text) { NSWorkspace.shared.open(url) }
            clip.fileURLs.forEach { NSWorkspace.shared.open($0) }
        }
        if clips.contains(where: { $0.kind == .link || $0.kind == .file }) { closeShelf() }
    }

    // MARK: Editing

    private func remember(_ ids: [UUID]) throws {
        var thumbnails: [UUID: Data] = [:]
        for id in ids { thumbnails[id] = try store.thumbnail(id) }
        undoSteps.append(UndoStep(records: try store.records(ids), thumbnails: thumbnails))
        if undoSteps.count > 20 { undoSteps.removeFirst() }
    }

    func undo() {
        guard let step = undoSteps.popLast() else { return show("Nothing to undo") }
        attempt {
            try store.restore(step.records)
            for (id, data) in step.thumbnails { try store.setThumbnail(data, for: id) }
        }
        step.records.forEach { images.removeObject(forKey: $0.clip.id as NSUUID) }
        reload()
        if let id = step.records.first?.clip.id, clips.contains(where: { $0.id == id }) { select(id) }
    }

    func delete(_ clips: [Clip]) {
        guard !clips.isEmpty, mayChange(clips) else { return }
        let next = self.clips.first { !clips.contains($0) && ($0.id == cursor) }
            ?? self.clips.drop { !clips.contains($0) }.first { !clips.contains($0) }
            ?? self.clips.last { !clips.contains($0) }
        let isDone = attempt {
            try remember(clips.map(\.id))
            // In a board, delete means "take off the board". Elsewhere it means history,
            // except for search results that only live on a board.
            let isBoardList = currentBoard != nil && !isSearching
            let boardOnly = clips.filter { isBoardList || !$0.inHistory }.map(\.id)
            try store.remove(boardOnly, fromBoard: true)
            try store.remove(clips.map(\.id).filter { !boardOnly.contains($0) }, fromBoard: false)
        }
        reload()
        select(next?.id)
        if isDone { show("Deleted. ⌘Z brings it back.") }
    }

    func rename(_ clip: Clip, to title: String) {
        // Esc has ended it already when the field then loses its focus.
        guard renamingClip == clip.id else { return }
        renamingClip = nil
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title != clip.title ?? "", mayChange([clip]) else { return }
        var clip = clip
        clip.title = title.isEmpty ? nil : title
        attempt {
            try remember([clip.id])
            try store.update(clip)
        }
        reload()
    }

    func replaceContents(of clip: Clip, with blobs: [Blob]) {
        guard mayChange([clip]) else { return }
        guard let new = PasteboardIO.record(blobs: blobs) else { return show("An empty clip can't be saved.") }
        attempt {
            guard var latest = try store.clip(clip.id) else {
                try store.add(new)
                return
            }
            try remember([clip.id])
            if latest.text != new.clip.text { latest.linkTitle = nil }
            latest.kind = new.clip.kind
            latest.text = new.clip.text
            latest.fingerprint = new.clip.fingerprint
            latest.recognizedText = nil
            try store.update(latest, blobs: blobs)
            images.removeObject(forKey: clip.id as NSUUID)
            forgetCardDetails()
            enrich(latest, blobs: blobs)
        }
        reload()
    }

    func add(_ record: ClipRecord) {
        attempt {
            var record = record
            record.clip.sourceName = record.clip.sourceName ?? "Clipboard Plus"
            record.clip.deviceName = SyncManager.deviceName
            let board = needsUnlock ? nil : currentBoard
            let clip: Clip
            if let board, mayChange([], on: board) { clip = try store.add(record, to: board.id) } else { clip = try store.add(record) }
            enrich(clip, blobs: record.blobs)
        }
        reload(selectFirst: true)
    }

    func image(for clip: Clip) -> NSImage? {
        if let cached = images.object(forKey: clip.id as NSUUID) { return cached }
        var data = try? store.thumbnail(clip.id)
        if data == nil, clip.kind == .image, let blobs = try? store.blobs(clip.id),
           let full = PasteboardIO.imageData(blobs), let small = ImageTools.thumbnail(full) {
            try? store.setThumbnail(small, for: clip.id)
            data = small
        }
        guard let data, let image = NSImage(data: data) else { return nil }
        images.setObject(image, forKey: clip.id as NSUUID)
        return image
    }

    // MARK: Boards

    func createBoard(with clips: [Clip] = []) {
        attempt {
            let board = try store.createBoard(name: "New board", color: Theme.newBoardColor(after: boards.count))
            if !clips.isEmpty { try store.pin(clips.map(\.id), to: board.id) }
            clearSearch()
            reload()
            list = .board(board.id)
            renamingBoard = board.id
        }
    }

    func rename(_ board: Board, to name: String) {
        guard renamingBoard == board.id else { return }
        renamingBoard = nil
        var board = board
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != board.name else { return }
        board.name = name
        update(board)
    }

    func update(_ board: Board) {
        guard mayChange([], on: board) else { return }
        attempt { try store.update(board) }
        reload()
    }

    func pin(_ clips: [Clip], to board: Board) {
        guard !clips.isEmpty, mayChange([], on: board) else { return }
        var makesCopy = false
        if board.isLocked {
            let choice = ask("Move or copy to “\(board.name)”?",
                             "This board is locked. Moving hides the clip from history; copying leaves it there too.",
                             ["Move", "Copy", "Cancel"])
            guard choice < 2 else { return }
            makesCopy = choice == 1
        }
        let isDone = attempt {
            if makesCopy {
                try store.duplicate(clips.map(\.id), to: board.id)
            } else {
                // Into or out of a shared board clips are copied, so there is nothing to put back.
                let isCopying = clips.contains { clip in boards.first { $0.id == clip.boardID }?.sharedVault != board.sharedVault }
                if !isCopying { try remember(clips.map(\.id)) }
                try store.pin(clips.map(\.id), to: board.id)
            }
        }
        reload()
        if board.isLocked { hideLockedContent() }
        if isDone { show("Added to \(board.name)") }
    }

    func unpin(_ clips: [Clip]) {
        guard mayChange(clips) else { return }
        attempt {
            try remember(clips.map(\.id))
            try store.remove(clips.map(\.id), fromBoard: true)
        }
        reload()
    }

    func delete(_ board: Board) {
        Task {
            if board.isLocked { guard await lock.unlock() else { return } }
            let detail = board.isLocked ? "Every clip on this locked board is deleted too. This can't be undone."
                : "Clips that are also in history stay there. The others are deleted. This can't be undone."
            if board.isShared {
                guard ask("Delete “\(board.name)” for everyone?", "It disappears for everyone it is shared with. This can't be undone.", ["Delete", "Cancel"], destructive: true) == 0 else { return }
                do { try await sync.stopSharing(board, keepsCopy: false) } catch { show(error.localizedDescription) }
                return reload()
            }
            guard ask("Delete “\(board.name)”?", detail, ["Delete", "Cancel"], destructive: true) == 0 else { return }
            attempt { try store.deleteBoard(board) }
            reload()
        }
    }

    func setLocked(_ board: Board, _ isLocked: Bool) {
        Task {
            guard await lock.authenticate(reason: isLocked ? "lock “\(board.name)”" : "remove the lock from “\(board.name)”") else { return }
            var board = board
            board.isLocked = isLocked
            update(board)
            if isLocked { hideLockedContent() }
            windows?.focusShelf()
        }
    }

    private func hideLockedContent() {
        let locked = Set(boards.filter(\.isLocked).map(\.id))
        let privateIDs = queue.allReferencedIDs.filter { id in
            guard let clip = try? store.clip(id) else { return true }
            return clip.boardID.map(locked.contains) ?? false
        }
        if !privateIDs.isEmpty {
            if let id = queueArmedID, privateIDs.contains(id), queueArmedChange == AppEnvironment.pasteboard.changeCount {
                AppEnvironment.pasteboard.clearContents()
            }
            queue.discard(privateIDs)
            if isQueueOpen { armQueue() }
        }
        // Undo snapshots and editor windows must not bypass a newly applied lock.
        undoSteps.removeAll()
        images.removeAllObjects()
        windows?.closeEditors(on: locked)
        reload()
    }

    func dropClips(before target: Clip) {
        guard currentBoard != nil, !isSearching, !dragged.contains(target.id), mayChange([], on: currentBoard) else { return }
        var ids = clips.map(\.id).filter { !dragged.contains($0) }
        guard let index = ids.firstIndex(of: target.id), dragged.allSatisfy({ id in clips.contains { $0.id == id } }) else { return }
        ids.insert(contentsOf: dragged, at: index)
        attempt { try store.reorderClips(ids) }
        reload()
    }

    func dropBoard(_ id: UUID, before target: Board) {
        guard id != target.id, let from = boards.firstIndex(where: { $0.id == id }),
              let to = boards.firstIndex(of: target) else { return }
        var ids = boards.map(\.id)
        ids.remove(at: from)
        ids.insert(id, at: to)
        attempt { try store.reorderBoards(ids) }
        reload()
    }

    func jumpToList(of clip: Clip) {
        let id = clip.id
        clearSearch()
        list = clip.inHistory ? .history : clip.boardID.map { .board($0) } ?? .history
        while !clips.contains(where: { $0.id == id }), clips.count >= limit {
            limit += 1000
            reload()
        }
        select(id)
    }

    /// Returns the index of the chosen button.
    func ask(_ title: String, _ detail: String, _ buttons: [String], destructive: Bool = false) -> Int {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        buttons.forEach { alert.addButton(withTitle: $0) }
        alert.buttons.first?.hasDestructiveAction = destructive
        alert.window.level = .popUpMenu
        NSApp.activate()
        let choice = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        windows?.focusShelf()
        return choice
    }

    // MARK: Queue

    func toggleQueue() {
        if windows?.isShelfVisible == true, !selectedClips.isEmpty {
            startQueue(with: selectedClips)
            closeShelf()
        } else if isQueueOpen {
            closeQueue()
        } else {
            startQueue()
        }
    }

    func startQueue(with clips: [Clip] = []) {
        if !isQueueOpen {
            let plain = queue.pastesPlainText
            queue = PasteQueue()
            queue.pastesPlainText = plain
            isQueueOpen = true
            windows?.showQueue()
        }
        queue.add(clips)
        armQueue()
    }

    func closeQueue() {
        isQueueOpen = false
        queueArmedChange = nil
        queueArmedID = nil
        windows?.hideQueue()
    }

    /// Puts the front clip on the pasteboard, ready for the next ⌘V.
    func armQueue() {
        queueArmedChange = nil
        queueArmedID = nil
        guard isQueueOpen else { return }
        dropDeletedFromQueue()
        guard let next = queue.next, write([next], plain: queue.pastesPlainText) else { return }
        queueArmedID = next.id
        queueArmedChange = AppEnvironment.pasteboard.changeCount
    }

    /// A clip that was deleted meanwhile can't be pasted, and would hold up the ones behind it.
    private func dropDeletedFromQueue() {
        attempt {
            let gone = try queue.clips.map(\.id).filter { try store.clip($0) == nil }
            if !gone.isEmpty { queue.discard(Set(gone)) }
        }
    }

    /// The user pressed ⌘V: the front clip is used, the next one takes its place.
    func advanceQueue() {
        guard isQueueOpen, queue.next != nil else { return }
        guard queueArmedID == queue.next?.id, queueArmedChange == AppEnvironment.pasteboard.changeCount else {
            armQueue()
            return
        }
        queue.take()
        finishQueueStep()
    }

    func advanceQueue(after change: Int) {
        guard queueArmedChange == change, AppEnvironment.pasteboard.changeCount == change else { return }
        advanceQueue()
    }

    private func finishQueueStep() {
        // Leave the empty queue accessible so the user can undo the final paste.
        armQueue()
    }

    func pasteFromQueue(_ clip: Clip) {
        dropDeletedFromQueue()
        guard queue.take(clip.id) != nil else { return }
        pasteQueued([clip])
    }

    func pasteWholeQueue() {
        dropDeletedFromQueue()
        pasteQueued(queue.takeAll())
    }

    private func pasteQueued(_ clips: [Clip]) {
        guard !clips.isEmpty else { return }
        guard write(clips, plain: queue.pastesPlainText) else { queue.undo(); return }
        queueArmedID = nil
        queueArmedChange = nil
        guard preferences.pastesToActiveApp, DirectPaste.isAllowed else {
            // The clip stays on the pasteboard; arming the next one would overwrite it.
            return
        }
        Task {
            await returnToTarget()
            try? await Task.sleep(for: .milliseconds(150))
            DirectPaste.pressPaste()
            try? await Task.sleep(for: .milliseconds(400))
            finishQueueStep()
        }
    }

    func removeFromQueue(_ clip: Clip) {
        queue.take(clip.id)
        armQueue()
    }

    // MARK: Sharing and board files

    func shareItems(_ clips: [Clip]) -> [Any] {
        clips.flatMap { clip -> [Any] in
            switch clip.kind {
            case .image: (try? store.blobs(clip.id)).flatMap(PasteboardIO.imageData).flatMap(NSImage.init(data:)).map { [$0] } ?? []
            case .link: [URL(string: clip.text) as Any? ?? clip.text]
            case .file: clip.fileURLs
            default: [clip.text]
            }
        }
    }

    private struct BoardFile: Codable {
        var name: String
        var color: Int
        var clips: [ClipRecord]
    }

    func export(_ board: Board) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = board.name + ".clipboard"
        panel.message = "The file holds every clip on this board, unencrypted."
        closeShelf()
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var query = ClipQuery(scope: .board(board.id))
            query.limit = .max
            let records = try store.records(try store.fetch(query).map(\.id))
            try JSONEncoder().encode(BoardFile(name: board.name, color: board.color, clips: records)).write(to: url)
        } catch { NSAlert(error: error).runModal() }
    }

    func importBoard() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "clipboard") ?? .json]
        closeShelf()
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let file = try JSONDecoder().decode(BoardFile.self, from: Data(contentsOf: url))
            let board = try store.createBoard(name: file.name, color: abs(file.color % Theme.boardColors.count))
            try store.restore(file.clips.enumerated().map { index, record in
                var record = record
                record.clip.id = UUID()
                record.clip.boardID = board.id
                record.clip.inHistory = false
                record.clip.position = Double(index + 1)
                return record
            })
            openShelf()
            list = .board(board.id)
        } catch { NSAlert(error: error).runModal() }
    }

    // MARK: Keyboard

    /// Handles a key press in the shelf or preview. Returns false to let the text field have it.
    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.shortcut)
        let key = Int(event.keyCode)
        let quick = NSEvent.ModifierFlags(rawValue: preferences.quickPasteModifier)
        let plain = NSEvent.ModifierFlags(rawValue: preferences.plainTextModifier)

        // An input method, such as Japanese, needs these keys to finish the word it is composing.
        if windows?.isComposingText == true { return false }
        if renamingClip != nil || renamingBoard != nil {
            guard key == kVK_Escape else { return false }
            renamingClip = nil
            renamingBoard = nil
            return true
        }
        if preferences.nextList.matches(event), !isSearchFocused || words.isEmpty { step(1); return true }
        if preferences.previousList.matches(event), !isSearchFocused || words.isEmpty { step(-1); return true }

        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        if let number = digits.firstIndex(of: key), flags == quick || flags == quick.union(plain) {
            if clips.indices.contains(number) { paste([clips[number]], plain: flags != quick) }
            return true
        }

        // Before the ⌘ shortcuts, because ⌘ can be the key for plain text.
        if [kVK_Return, kVK_ANSI_KeypadEnter].contains(key), flags == plain, !isSearchFocused {
            paste(selectedClips, plain: true)
            return true
        }
        if flags.contains(.command) { return handleCommand(event.commandCharacter, key, flags) }

        switch key {
        case kVK_Escape:
            if isPreviewing { isPreviewing = false } else if isSearching || isSearchFocused { clearSearch() } else { closeShelf() }
        case kVK_Tab: isSearchFocused.toggle()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if isSearchFocused { isSearchFocused = false } else { paste(selectedClips) }
        case kVK_DownArrow where isSearchFocused: isSearchFocused = false
        case _ where isSearchFocused && windows?.isEditingText == true: return false
        case kVK_LeftArrow: move(-1, extending: flags == .shift)
        case kVK_RightArrow: move(1, extending: flags == .shift)
        case kVK_Space: if cursorClip != nil { isPreviewing.toggle() }
        case kVK_Delete, kVK_ForwardDelete: delete(selectedClips)
        default:
            // Typing anywhere starts a search.
            guard let text = event.characters, let scalar = text.unicodeScalars.first, flags.isDisjoint(with: .control),
                  !CharacterSet.controlCharacters.contains(scalar), !(0xF700...0xF8FF).contains(scalar.value) else { return false }
            words += text
            isSearchFocused = true
        }
        return true
    }

    private func handleCommand(_ character: String, _ key: Int, _ flags: NSEvent.ModifierFlags) -> Bool {
        if flags == [.command, .shift] {
            switch character {
            case "n": createBoard()
            case "l": lock.lock()
            default: return false
            }
            return true
        }
        guard flags == .command else { return false }
        switch key {
        case kVK_UpArrow: select(clips.first?.id); return true
        case kVK_DownArrow: select(clips.last?.id); return true
        default: break
        }
        // While typing, these belong to the search field.
        if isSearchFocused, ["a", "c", "v", "x", "z"].contains(character) { return false }
        switch character {
        case "a": selection = Set(clips.map(\.id))
        case "c": copy(selectedClips)
        case "z": undo()
        case "f": if isSearchFocused { showsFilters.toggle() } else { isSearchFocused = true }
        case "g": if isSearching, let clip = selectedClips.first, selection.count == 1 { jumpToList(of: clip) }
        case "r": renamingClip = cursor
        case "e": if let clip = cursorClip { windows?.openEditor(for: clip) }
        case "n": windows?.openEditor(for: nil)
        case "o": open(selectedClips)
        case "t": pausedUntil == nil ? pause(for: nil) : resume()
        case ",": windows?.openSettings()
        default: return false
        }
        return true
    }
}
