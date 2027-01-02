import AppKit
import ClipboardCore
import SwiftUI

/// Takes keys without activating the app, so the app you came from stays in front.
final class FloatingPanel: NSPanel {
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.level = level
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    /// The queue has nothing to type into. If a click gave it the keyboard, ⌘V would go to it instead of the app in front.
    var takesKeys = true
    override var canBecomeKey: Bool { takesKeys }
}

private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class WindowController: NSObject, NSWindowDelegate {
    private lazy var model = AppModel.shared
    private let shelf = FloatingPanel(level: .popUpMenu)
    private let preview = FloatingPanel(level: .popUpMenu)
    private let queue = FloatingPanel(level: .floating)
    private var monitors: [Any] = []
    private var queueMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var previewed: Clip?
    private var titled: [String: NSWindow] = [:]
    private(set) var isShelfVisible = false
    private var isShelfHosted = false
    var onQueueVisibility: () -> Void = {}
    var unavailableShortcuts: [String] = []

    private func host<V: View>(_ view: V, in window: NSWindow) {
        let hosting = ClickThroughHostingView(rootView: view.modifier(AccentTint()).environment(model))
        hosting.sizingOptions = []
        window.contentView = hosting
    }

    func applyScreenSharing() {
        let type: NSWindow.SharingType = model.preferences.showsInScreenSharing ? .readOnly : .none
        ([shelf, preview, queue] + titled.values).forEach { $0.sharingType = type }
    }

    // MARK: Shelf

    #if DEBUG
    /// Presses the mouse in the shelf, at a place measured from its top left corner.
    func testClick(x: CGFloat, y: CGFloat, in queuePanel: Bool) {
        let window = queuePanel ? queue : shelf
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    var testState: String {
        "preview=\(preview.isVisible)/\(preview.contentView != nil && previewed != nil) queueKey=\(queue.isKeyWindow) "
            + "windows=\(titled.map { "\($0.key.prefix(8)):\($0.value.isDocumentEdited ? "edited" : "clean")" })"
    }

    func testInsert(_ text: String) {
        for window in titled.values { (window.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: 0, length: 0)) }
    }

    func testSave() {
        for window in titled.values {
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                            characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1) { _ = window.performKeyEquivalent(with: event) }
        }
    }

    func testClose() { titled.values.forEach { $0.close() } }

    /// Lets the test driver show the shelf as it looks on a smaller display.
    var testWidth: CGFloat?
    /// Lets a test run beside someone who is using the Mac: the shelf then leaves their keyboard and clicks alone.
    var isQuiet = false
    #else
    private let isQuiet = false
    #endif

    private var shelfFrame: NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = isShelfVisible ? shelf.screen : NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
        var area = (screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        #if DEBUG
        if let testWidth { area.size.width = testWidth }
        #endif
        return NSRect(x: area.minX + 9, y: area.minY + 9, width: area.width - 18, height: min(model.preferences.shelfHeight, area.height - 18))
    }

    func layoutShelf() {
        shelf.setFrame(shelfFrame, display: true)
        updatePreview()
    }

    func showShelf() {
        if !isShelfHosted { host(ShelfView(), in: shelf); isShelfHosted = true }
        let frame = shelfFrame
        let isMoving = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !isShelfVisible
        isShelfVisible = true
        shelf.setFrame(isMoving ? frame.offsetBy(dx: 0, dy: -24) : frame, display: true)
        shelf.alphaValue = isMoving ? 0 : 1
        if isQuiet { shelf.orderFrontRegardless() } else { shelf.makeKeyAndOrderFront(nil) }
        // AppKit hands focus to the search field; the clips should have it.
        shelf.makeFirstResponder(nil)
        DispatchQueue.main.async { [shelf, model] in
            if model.words.isEmpty { shelf.makeFirstResponder(nil) }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = isMoving ? 0.16 : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            shelf.animator().alphaValue = 1
            shelf.animator().setFrame(frame, display: true)
        }
        guard monitors.isEmpty else { return }
        // A click elsewhere in the shelf ends renaming. Most of it can't take the focus, so the field would keep it.
        let renaming = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window === self.shelf, self.model.renamingClip != nil || self.model.renamingBoard != nil else { return }
                let target = self.shelf.contentView?.hitTest(event.locationInWindow)
                if !(target is NSText || target is NSTextField) { self.shelf.makeFirstResponder(nil) }
            }
            return event
        }
        monitors = [renaming].compactMap { $0 }
        guard !isQuiet else { return }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isHandled = MainActor.assumeIsolated {
                guard let self, event.window === self.shelf || event.window === self.preview else { return false }
                // Let ⌘C copy text selected in the preview.
                if event.window === self.preview, event.modifierFlags.contains(.command), event.commandCharacter == "c" { return false }
                return self.model.handle(event)
            }
            return isHandled ? nil : event
        }
        let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                // A click in the Touch ID or password prompt is not a click away from the shelf.
                guard let model = self?.model, !model.lock.isAsking else { return }
                model.closeShelf()
            }
        }
        // ⌘Tab leaves the shelf without a click.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.activationPolicy == .regular else { return }
            let id = app.processIdentifier
            MainActor.assumeIsolated {
                guard let model = self?.model, !model.lock.isAsking,
                      id != ProcessInfo.processInfo.processIdentifier, id != model.targetApp?.processIdentifier else { return }
                model.closeShelf()
            }
        }
        let modifiers = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated {
                guard let model = self?.model else { return }
                let quick = NSEvent.ModifierFlags(rawValue: model.preferences.quickPasteModifier)
                let shows = event.modifierFlags.intersection(.shortcut) == quick
                if shows != model.showsNumbers { model.showsNumbers = shows }
            }
            return event
        }
        monitors += [keys, clicks, modifiers].compactMap { $0 }
    }

    func hideShelf() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        activationObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
        activationObserver = nil
        isShelfVisible = false
        model.showsNumbers = false
        shelf.orderOut(nil)
        hidePreview()
    }

    var isEditingText: Bool { shelf.firstResponder is NSTextView }
    var isComposingText: Bool { (shelf.firstResponder as? NSTextView)?.hasMarkedText() == true }

    /// A focused text field selects its text, and the next letter would replace the search so far.
    func moveCaretToEnd() {
        guard let editor = shelf.firstResponder as? NSTextView else { return }
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
    }

    func focusShelf() {
        if isShelfVisible, !isQuiet { shelf.makeKeyAndOrderFront(nil) }
    }

    func share(_ clips: [Clip]) {
        guard let view = shelf.contentView else { return }
        let picker = NSSharingServicePicker(items: model.shareItems(clips))
        picker.show(relativeTo: NSRect(x: view.bounds.midX, y: view.isFlipped ? 0 : view.bounds.maxY, width: 1, height: 1), of: view, preferredEdge: .minY)
    }

    // MARK: Preview

    func updatePreview() {
        guard model.isPreviewing, isShelfVisible, let clip = model.cursorClip else { return hidePreview() }
        let area = shelf.screen?.visibleFrame ?? .zero
        let height = min(area.maxY - shelf.frame.maxY - 24, 560)
        guard height > 160 else { return hidePreview() }
        let width = min(area.width - 24, clip.kind == .link ? 960 : 720)
        // The list reloads often. A web page or a video in the preview should not start over each time.
        if previewed != clip {
            host(PreviewView(clip: clip).id(clip), in: preview)
            previewed = clip
        }
        preview.setFrame(NSRect(x: area.midX - width / 2, y: shelf.frame.maxY + 12, width: width, height: height), display: true)
        preview.orderFront(nil)
    }

    /// Also lets go of the contents, or a video in the preview would keep playing.
    private func hidePreview() {
        guard previewed != nil else { return }
        let hadKeys = preview.isKeyWindow
        previewed = nil
        preview.orderOut(nil)
        preview.contentView = nil
        if hadKeys { focusShelf() }
    }

    // MARK: Queue

    func showQueue() {
        queue.takesKeys = false
        host(QueueView(), in: queue)
        let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        queue.setFrame(NSRect(x: area.maxX - 292, y: area.maxY - 412, width: 280, height: 400), display: true)
        queue.isMovableByWindowBackground = true
        queue.orderFront(nil)
        queueMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isPaste = event.modifierFlags.intersection(.shortcut) == .command && event.commandCharacter == "v" && !event.isARepeat
            let isOurs = event.cgEvent?.getIntegerValueField(.eventSourceUserData) == DirectPaste.marker
            guard isPaste, !isOurs else { return }
            // Give the app in front time to read the pasteboard before the next clip replaces it.
            let change = MainActor.assumeIsolated { AppEnvironment.pasteboard.changeCount }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                self?.model.advanceQueue(after: change)
            }
        }
        onQueueVisibility()
    }

    func hideQueue() {
        queue.orderOut(nil)
        if let queueMonitor { NSEvent.removeMonitor(queueMonitor) }
        queueMonitor = nil
        onQueueVisibility()
    }

    // MARK: Standard windows

    private func open<V: View>(_ key: String, title: String, size: NSSize, resizable: Bool = false, underTitleBar: Bool = false, _ view: V) {
        model.closeShelf()
        if titled[key] == nil {
            var style: NSWindow.StyleMask = resizable ? [.titled, .closable, .resizable] : [.titled, .closable]
            if underTitleBar { style.insert(.fullSizeContentView) }
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
            window.title = title
            window.isReleasedWhenClosed = false
            window.delegate = self
            // The view keeps clear of the title bar, so the window is taller by its height.
            if underTitleBar { window.setContentSize(NSSize(width: size.width, height: size.height + window.frame.height - window.contentLayoutRect.height)) }
            host(view, in: window)
            window.center()
            titled[key] = window
            applyScreenSharing()
        }
        if isQuiet { titled[key]?.orderFrontRegardless(); return }
        NSApp.activate()
        titled[key]?.makeKeyAndOrderFront(nil)
    }

    func close(_ key: String) { titled[key]?.close() }

    func closeEditors(on boards: Set<UUID>) {
        for key in Array(titled.keys) {
            guard let id = UUID(uuidString: key), let clip = try? model.store.clip(id),
                  let board = clip.boardID, boards.contains(board) else { continue }
            close(key)
        }
    }

    /// Not asked when the app closes a window itself, after saving or to lock a board.
    func windowShouldClose(_ window: NSWindow) -> Bool {
        !window.isDocumentEdited || model.ask("Discard your changes?", "The clip has changes that are not saved.", ["Keep Editing", "Discard"]) == 1
    }

    func mayCloseEditors() -> Bool {
        titled.values.filter(\.isDocumentEdited).allSatisfy { window in
            window.makeKeyAndOrderFront(nil)
            return windowShouldClose(window)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === titled["settings"] { model.preferences.recordingShortcut = nil }
        if window === titled["welcome"] { model.preferences.hasSeenWelcome = true }
        titled = titled.filter { $0.value !== window }
    }

    func openSettings(_ tab: SettingsView.Tab = .general) {
        open("settings", title: "Clipboard Plus Settings", size: NSSize(width: 800, height: 560), underTitleBar: true, SettingsView(tab: tab))
    }

    func openCode(for vault: String, title: String) {
        let key = "code-" + vault
        open(key, title: title, size: NSSize(width: 480, height: vault.isEmpty ? 260 : 440),
             SyncCodeView(vault: vault) { [weak self] in self?.close(key) })
    }

    func openWelcome() {
        open("welcome", title: "Welcome to Clipboard Plus", size: NSSize(width: 460, height: 400), WelcomeView { [weak self] in
            self?.close("welcome")
        })
    }

    func openEditor(for clip: Clip?) {
        if clip?.kind == .file { return model.show("Files can't be edited here.") }
        let key = clip?.id.uuidString ?? "new"
        let record = clip.flatMap { try? model.store.records([$0.id]).first }
        open(key, title: clip == nil ? "New Text Clip" : "Edit Clip", size: NSSize(width: 560, height: 420), resizable: true,
             EditorView(record: record, onEdit: { [weak self] in self?.titled[key]?.isDocumentEdited = true },
                        cancel: { [weak self] in self?.titled[key]?.performClose(nil) },
                        close: { [weak self] in self?.close(key) }))
    }
}
