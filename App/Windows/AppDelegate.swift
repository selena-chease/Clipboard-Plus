import AppKit
import ClipboardCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppModel.shared
    private let windows = WindowController()
    private let hotKeys = HotKeys()
    let trackpad = Trackpad()
    private var statusItem: NSStatusItem?
    private var retentionTimer: Timer?
    private var registered: [Shortcut] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = makeMainMenu()
        model.windows = windows
        model.preferences.onChange = { [weak self] in self?.applyPreferences() }
        model.onPause = { [weak self] in self?.showPause() }
        windows.onQueueVisibility = { [weak self] in self?.applyPreferences() }
        trackpad.onGesture = { AppModel.shared.toggleShelf() }
        applyPreferences()
        model.preferences.appIcon.apply(AppEnvironment.defaults)
        model.watcher.start()
        model.sync.start()
        #if DEBUG
        TestDriver.start()
        #endif
        retentionTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared.applyRetention() }
        }
        if !model.preferences.hasSeenWelcome { windows.openWelcome() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        model.openShelf()
        return false
    }

    private func applyPreferences() {
        var shortcuts = [model.preferences.openShelf, model.preferences.openQueue]
        if model.isQueueOpen { shortcuts.append(.pasteAll) }
        if model.preferences.recordingShortcut != nil { shortcuts = [] }
        if shortcuts != registered {
            registered = shortcuts
            let actions: [() -> Void] = [
                { AppModel.shared.toggleShelf() }, { AppModel.shared.toggleQueue() }, { AppModel.shared.pasteWholeQueue() },
            ]
            windows.unavailableShortcuts = hotKeys.register(Array(zip(shortcuts, actions)))
        }
        trackpad.use(model.preferences.trackpadGesture)
        windows.applyScreenSharing()
        if model.preferences.showsMenuBarIcon, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = StatusIcon.image
            item.button?.setAccessibilityLabel("Clipboard Plus")
            item.button?.target = self
            item.button?.action = #selector(statusItemClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            statusItem = item
            showPause()
        } else if !model.preferences.showsMenuBarIcon, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    /// A dimmed icon is the only sign outside the shelf that copies are not saved.
    private func showPause() {
        let isPaused = model.pausedUntil != nil
        statusItem?.button?.appearsDisabled = isPaused
        statusItem?.button?.toolTip = isPaused ? "Clipboard Plus is paused" : nil
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        windows.mayCloseEditors() ? .terminateNow : .terminateCancel
    }

    // MARK: Menus

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else { return model.toggleShelf() }
        statusItem?.menu = makeStatusMenu()
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    private func item(_ title: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = ActionItem(title: title, key: key, action: action)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        let model = model
        menu.addItem(item("Open Clipboard Plus") { model.openShelf() })
        menu.addItem(item(model.isQueueOpen ? "Close Queue" : "Start Queue") { model.isQueueOpen ? model.closeQueue() : model.startQueue() })
        menu.addItem(item("New Text Clip") { [windows] in windows.openEditor(for: nil) })
        menu.addItem(.separator())
        if model.pausedUntil != nil {
            menu.addItem(item("Resume Saving Copies") { model.resume() })
        } else {
            let pause = NSMenuItem(title: "Pause", action: nil, keyEquivalent: "")
            let choices = NSMenu()
            choices.addItem(item("For 5 Minutes") { model.pause(for: 300) })
            choices.addItem(item("For 15 Minutes") { model.pause(for: 900) })
            choices.addItem(item("For 1 Hour") { model.pause(for: 3600) })
            choices.addItem(item("Until Tomorrow") {
                let tomorrow = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
                model.pause(for: tomorrow.timeIntervalSinceNow)
            })
            choices.addItem(item("Until I Resume") { model.pause(for: nil) })
            pause.submenu = choices
            menu.addItem(pause)
        }
        menu.addItem(.separator())
        menu.addItem(item("Settings…", ",") { [windows] in windows.openSettings() })
        menu.addItem(item("Quit Clipboard Plus", "q") { NSApp.terminate(nil) })
        return menu
    }

    /// Never visible for a menu bar app, but it routes ⌘C, ⌘V and friends to text fields.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(item("Settings…", ",") { [windows] in windows.openSettings() })
        app.addItem(NSMenuItem(title: "Quit Clipboard Plus", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a"))
        let window = NSMenu(title: "Window")
        window.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w"))
        for menu in [app, edit, window] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}

private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, key: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}

enum StatusIcon {
    /// The app's slip with a plus, drawn as a template image.
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            let slip = NSBezierPath()
            slip.move(to: NSPoint(x: 4, y: 2.5))
            slip.line(to: NSPoint(x: 10.5, y: 2.5))
            slip.line(to: NSPoint(x: 14.5, y: 6.5))
            slip.line(to: NSPoint(x: 14.5, y: 15.5))
            slip.line(to: NSPoint(x: 4, y: 15.5))
            slip.close()
            slip.lineWidth = 1.5
            slip.lineJoinStyle = .round
            slip.stroke()
            let plus = NSBezierPath()
            plus.move(to: NSPoint(x: 9.25, y: 7.5)); plus.line(to: NSPoint(x: 9.25, y: 12.9))
            plus.move(to: NSPoint(x: 6.55, y: 10.2)); plus.line(to: NSPoint(x: 11.95, y: 10.2))
            plus.lineWidth = 1.5
            plus.lineCapStyle = .round
            plus.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
