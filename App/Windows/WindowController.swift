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

    override var canBecomeKey: Bool { true }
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
    private var titled: [String: NSWindow] = [:]
    private(set) var isShelfVisible = false
    private var isShelfHosted = false
    var onQueueVisibility: () -> Void = {}
    var unavailableShortcuts: [String] = []

    private func host<V: View>(_ view: V, in window: NSWindow) {
        let hosting = ClickThroughHostingView(rootView: view.environment(model))
        hosting.sizingOptions = []
        window.contentView = hosting
    }

    func applyScreenSharing() {
        let type: NSWindow.SharingType = model.preferences.showsInScreenSharing ? .readOnly : .none
        ([shelf, preview, queue] + titled.values).forEach { $0.sharingType = type }
    }

    // MARK: Shelf

    #if DEBUG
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
        guard monitors.isEmpty, !isQuiet else { return }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isHandled = MainActor.assumeIsolated {
                guard let self, event.window === self.shelf || event.window === self.preview else { return false }
                // Let ⌘C copy text selected in the preview.
                if event.window === self.preview, event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "c" { return false }
                return self.model.handle(event)
            }
            return isHandled ? nil : event
        }
        let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.closeShelf() }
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
        monitors = [keys, clicks, modifiers].compactMap { $0 }
    }

    func hideShelf() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isShelfVisible = false
        model.showsNumbers = false
        shelf.orderOut(nil)
        preview.orderOut(nil)
    }

    var isEditingText: Bool { shelf.firstResponder is NSTextView }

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
        guard model.isPreviewing, isShelfVisible, let clip = model.cursorClip else { return preview.orderOut(nil) }
        let area = shelf.screen?.visibleFrame ?? .zero
        let height = min(area.maxY - shelf.frame.maxY - 24, 560)
        guard height > 160 else { return preview.orderOut(nil) }
        let width = min(area.width - 24, clip.kind == .link ? 960 : 720)
        host(PreviewView(clip: clip).id(clip), in: preview)
        preview.setFrame(NSRect(x: area.midX - width / 2, y: shelf.frame.maxY + 12, width: width, height: height), display: true)
        preview.orderFront(nil)
    }

    // MARK: Queue

    func showQueue() {
        host(QueueView(), in: queue)
        let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        queue.setFrame(NSRect(x: area.maxX - 292, y: area.maxY - 412, width: 280, height: 400), display: true)
        queue.isMovableByWindowBackground = true
        queue.orderFront(nil)
        queueMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isPaste = event.modifierFlags.intersection(.shortcut) == .command && event.charactersIgnoringModifiers == "v" && !event.isARepeat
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

    private func open<V: View>(_ key: String, title: String, size: NSSize, resizable: Bool = false, _ view: V) {
        model.closeShelf()
        if titled[key] == nil {
            let style: NSWindow.StyleMask = resizable ? [.titled, .closable, .resizable] : [.titled, .closable]
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
            window.title = title
            window.isReleasedWhenClosed = false
            window.delegate = self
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

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        titled = titled.filter { $0.value !== window }
    }

    func openSettings(_ tab: SettingsView.Tab = .general) {
        open("settings", title: "Clipboard Plus Settings", size: NSSize(width: 540, height: 520), SettingsView(tab: tab))
    }

    func openCode(for vault: String, title: String) {
        let key = "code-" + vault
        open(key, title: title, size: NSSize(width: 480, height: vault.isEmpty ? 260 : 440),
             SyncCodeView(vault: vault) { [weak self] in self?.close(key) })
    }

    func openWelcome() {
        open("welcome", title: "Welcome to Clipboard Plus", size: NSSize(width: 460, height: 400), WelcomeView { [weak self] in
            self?.model.preferences.hasSeenWelcome = true
            self?.close("welcome")
        })
    }

    func openEditor(for clip: Clip?) {
        if clip?.kind == .file { return model.show("Files can't be edited here.") }
        let key = clip?.id.uuidString ?? "new"
        let record = clip.flatMap { try? model.store.records([$0.id]).first }
        open(key, title: clip == nil ? "New Text Clip" : "Edit Clip", size: NSSize(width: 560, height: 420), resizable: true,
             EditorView(record: record) { [weak self] in self?.close(key) })
    }
}
