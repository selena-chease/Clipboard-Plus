#if DEBUG
import AppKit
import ClipboardCore

/// Lets a test script press keys inside an isolated test run. Not part of release builds.
/// Post a distributed notification named `TestDriver.name` whose object is one command per line:
/// `key <code> <characters> [cmd|shift|opt|ctrl…]`, `type <text>`, `height <points>`,
/// `light`, `dark`, `settings`, `welcome`, `queue`, `paste`, `state`.
@MainActor
enum TestDriver {
    static let name = Notification.Name("com.macoding.clipboardplus.test-driver")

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
        case "type": rest.forEach { press(0xFF, String($0), []) }
        case "height":
            model.preferences.shelfHeight = Double(rest) ?? 320
            model.windows?.layoutShelf()
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "settings": model.windows?.openSettings()
        case "welcome": model.windows?.openWelcome()
        case "queue": model.toggleQueue()
        case "paste": model.advanceQueue()
        case "state":
            let state = "list=\(model.list) words='\(model.words)' search=\(model.isSearchFocused) clips=\(model.clips.count) "
                + "selected=\(model.selectedClips.map { $0.text.prefix(18) }) boards=\(model.boards.map(\.name)) "
                + "queue=\(model.queue.clips.map { $0.text.prefix(12) }) paused=\(model.pausedUntil != nil) "
                + "pasteboard='\(AppEnvironment.pasteboard.string(forType: .string)?.prefix(40) ?? "-")' notice=\(model.notice ?? "-")\n"
            let url = AppEnvironment.dataDirectory.appendingPathComponent("state.log")
            let old = (try? Data(contentsOf: url)) ?? Data()
            try? (old + Data(state.utf8)).write(to: url)
        default: break
        }
    }

    private static func press(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) {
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
