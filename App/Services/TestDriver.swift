#if DEBUG
import AppKit
import ClipboardCore

/// Lets a test script press keys inside an isolated test run. Not part of release builds.
/// Post a distributed notification named `TestDriver.name` whose object is one command per line:
/// `key <code> <characters> [cmd|shift|opt|ctrl…]`, `type <text>`, `height <points>`, `width <points>` or `width all`, `quiet`,
/// `hold cmd`, `hold none`, `light`, `dark`, `settings`, `welcome`, `queue`, `paste`, `state`, `sync <path>`, `join <path>`,
/// `gesture <name>`, `pull <fingers>`, `click <fingers>`, `shortcuts`, `share <path>`, `stop`, `code`, `open`, `pin`, `syncsettings`,
/// `mouse <x> <y> [queue]`, `rename`, `edit`, `remove` (deletes the selection), `erase`, `record`, `closeall`, `insert <text>` and `save` (in the editor). The name ends in the test run's data folder name.
@MainActor
enum TestDriver {
    static let name = Notification.Name("com.macoding.clipboardplus.test-driver." + AppEnvironment.dataDirectory.lastPathComponent)

    static func start() {
        guard AppEnvironment.isTestRun else { return }
        DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { note in
            let script = note.object as? String ?? ""
            Task { @MainActor in
                for line in script.split(separator: "\n") {
                    run(line.split(separator: " ", maxSplits: 1).map(String.init))
                    try? await Task.sleep(for: .milliseconds(120))
                }
            }
        }
    }

    private static func run(_ parts: [String]) {
        let model = AppModel.shared, rest = parts.count > 1 ? parts[1] : ""
        switch parts[0] {
        case "key":
            let words = rest.split(separator: " ").map(String.init)
            var flags: NSEvent.ModifierFlags = []
            for word in words.dropFirst(2) {
                flags.formUnion(["cmd": .command, "shift": .shift, "opt": .option, "ctrl": .control][word] ?? [])
            }
            press(UInt16(words[0]) ?? 0, words[1] == "-" ? "" : words[1], flags)
        case "hold":
            let flags: NSEvent.ModifierFlags = rest == "cmd" ? .command : []
            if let window = NSApp.keyWindow, let event = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                                                          context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55) {
                NSApp.postEvent(event, atStart: false)
            }
        case "type": rest.forEach { press(0xFF, String($0), []) }
        case "height":
            model.preferences.shelfHeight = Double(rest) ?? 332
            model.windows?.layoutShelf()
        case "quiet": model.windows?.isQuiet = true
        case "width":
            model.windows?.testWidth = Double(rest).map { CGFloat($0) }
            model.windows?.layoutShelf()
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "settings": model.windows?.openSettings()
        case "welcome": model.windows?.openWelcome()
        case "queue": model.toggleQueue()
        case "open": model.openShelf()
        case "gesture": model.preferences.trackpadGesture = TrackpadGesture(rawValue: rest) ?? .off
        case "pull", "click": (NSApp.delegate as? AppDelegate)?.trackpad.simulate(pull: Int(rest) ?? 0, clicks: parts[0] == "click")
        case "shortcuts": model.windows?.openSettings(.shortcuts)
        case "syncsettings": model.windows?.openSettings(.sync)
        case "pin": model.boards.first(where: \.isShared).map { model.pin(model.selectedClips, to: $0) }
        case "sync", "join":
            // The code comes from the file that the other test run left next to the folder.
            let root = URL(fileURLWithPath: rest), codeFile = URL(fileURLWithPath: rest + ".code")
            let key = (try? String(contentsOf: codeFile, encoding: .utf8)).flatMap(SyncKey.init(code:)) ?? SyncKey()
            do {
                if parts[0] == "sync" {
                    try model.sync.turnOn(at: root, key: key)
                    try key.code.write(to: codeFile, atomically: true, encoding: .utf8)
                } else {
                    model.openWhenAvailable(try model.sync.join(at: root, key: key))
                }
            } catch { model.show("\(error)") }
        case "share":
            guard let board = model.boards.first(where: { !$0.isShared }), let shared = try? model.sync.share(board, at: URL(fileURLWithPath: rest)) else { return }
            try? model.sync.code(for: shared.sharedVault ?? "")?.write(toFile: rest + ".code", atomically: true, encoding: .utf8)
            model.reload()
        case "stop":
            if let board = model.boards.first(where: \.isShared) { Task { try? await model.sync.stopSharing(board, keepsCopy: true) } }
        case "code": model.windows?.openCode(for: model.boards.first(where: \.isShared)?.sharedVault ?? "", title: "Invite people")
        case "paste": model.advanceQueue()
        case "mouse":
            let words = rest.split(separator: " ")
            model.windows?.testClick(x: Double(words[0]) ?? 0, y: Double(words[1]) ?? 0, in: words.count > 2)
        case "rename": model.renamingClip = model.cursor
        case "edit": model.windows?.openEditor(for: model.cursorClip)
        case "remove": model.delete(model.selectedClips)
        case "erase": model.eraseHistory()
        case "record": model.preferences.recordingShortcut = "Open Clipboard Plus"
        case "insert": model.windows?.testInsert(rest)
        case "save": model.windows?.testSave()
        case "closeall": model.windows?.testClose()
        case "state":
            let state = "shelf=\(model.windows?.isShelfVisible == true) gesture=\(model.preferences.trackpadGesture) frames=\(Trackpad.frameCount) list=\(model.list) words='\(model.words)' search=\(model.isSearchFocused) clips=\(model.clips.count) "
                + "selected=\(model.selectedClips.map { $0.text.prefix(18) }) boards=\(model.boards.map(\.name)) "
                + "queue=\(model.queue.clips.map { $0.text.prefix(12) }) paused=\(model.pausedUntil != nil) "
                + "renaming=\(model.renamingClip != nil || model.renamingBoard != nil) titles=\(model.clips.compactMap(\.title)) \(model.windows?.testState ?? "") recording=\(model.preferences.recordingShortcut != nil) pasteKey=\(DirectPaste.pasteKey()) "
                + "pasteboard='\(AppEnvironment.pasteboard.string(forType: .string)?.prefix(40) ?? "-")' notice=\(model.notice ?? "-")\n"
            let url = AppEnvironment.dataDirectory.appendingPathComponent("state.log")
            let old = (try? Data(contentsOf: url)) ?? Data()
            try? (old + Data(state.utf8)).write(to: url)
        default: break
        }
    }

    private static func press(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) {
        if AppModel.shared.windows?.isQuiet == true {
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                _ = AppModel.shared.handle(event)
            }
            return
        }
        guard let window = NSApp.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: characters,
                                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }
}
#endif
