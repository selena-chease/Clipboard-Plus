import AppKit
import Carbon.HIToolbox
import ClipboardCore

struct Shortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt
    var key: String

    init(_ keyCode: Int, _ flags: NSEvent.ModifierFlags, _ key: String) {
        self.keyCode = UInt16(keyCode)
        modifiers = flags.intersection(.shortcut).rawValue
        self.key = key
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.shortcut)
        guard !flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        let named: [Int: String] = [kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                                    kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥"]
        let key = named[Int(event.keyCode)] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? "?"
        self.init(Int(event.keyCode), flags, key)
    }

    var flags: NSEvent.ModifierFlags { .init(rawValue: modifiers) }
    var label: String { flags.symbols + key }

    func matches(_ event: NSEvent) -> Bool {
        event.keyCode == keyCode && event.modifierFlags.intersection(.shortcut) == flags
    }

    static let openShelf = Shortcut(kVK_ANSI_V, [.command, .shift], "V")
    static let openQueue = Shortcut(kVK_ANSI_C, [.command, .shift], "C")
    static let nextList = Shortcut(kVK_RightArrow, .command, "→")
    static let previousList = Shortcut(kVK_LeftArrow, .command, "←")
    static let pasteAll = Shortcut(kVK_ANSI_V, [.command, .control, .option], "V")
}

extension NSEvent.ModifierFlags {
    static let shortcut: Self = [.command, .shift, .option, .control]

    var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
            + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

struct IgnoredApp: Codable, Equatable, Identifiable {
    var id: String
    var name: String
}

@MainActor @Observable
final class Preferences {
    nonisolated static let mcpKey = "mcpEnabled"
    @ObservationIgnored private let defaults = AppEnvironment.defaults
    /// Called when a change must reach something outside the interface, such as a hot key.
    @ObservationIgnored var onChange: () -> Void = {}

    /// While Settings records new keys, the current ones must not open the shelf.
    /// The name of the row that records, so only one does at a time.
    var recordingShortcut: String? { didSet { onChange() } }

    var retention: Retention { didSet { save(retention.rawValue, "retention") } }
    var pastesToActiveApp: Bool { didSet { save(pastesToActiveApp, "pastesToActiveApp") } }
    var alwaysPlainText: Bool { didSet { save(alwaysPlainText, "alwaysPlainText") } }
    var fetchesLinkPreviews: Bool { didSet { save(fetchesLinkPreviews, "fetchesLinkPreviews") } }
    var showsMenuBarIcon: Bool { didSet { save(showsMenuBarIcon, "showsMenuBarIcon") } }
    var ignoresConfidential: Bool { didSet { save(ignoresConfidential, "ignoresConfidential") } }
    var ignoresTransient: Bool { didSet { save(ignoresTransient, "ignoresTransient") } }
    var showsInScreenSharing: Bool { didSet { save(showsInScreenSharing, "showsInScreenSharing") } }
    var ignoredApps: [IgnoredApp] { didSet { saveCoded(ignoredApps, "ignoredApps") } }
    var showsSuggestions: Bool { didSet { save(showsSuggestions, "showsSuggestions") } }
    var mcpEnabled: Bool { didSet { save(mcpEnabled, Self.mcpKey) } }
    var shelfHeight: Double { didSet { save(shelfHeight, "shelfHeight") } }
    /// Nil follows macOS.
    var accentColor: UInt32? {
        didSet {
            AccentColor.shared.custom = accentColor
            save(AccentColor.text(accentColor), "accentColor")
        }
    }
    var appIcon: AppIcon {
        didSet {
            save(appIcon.rawValue, "appIcon")
            appIcon.apply(defaults)
        }
    }
    var hasSeenWelcome: Bool { didSet { save(hasSeenWelcome, "hasSeenWelcome") } }

    var openShelf: Shortcut { didSet { saveCoded(openShelf, "openShelf") } }
    var trackpadGesture: TrackpadGesture { didSet { save(trackpadGesture.rawValue, "trackpadGesture") } }
    var openQueue: Shortcut { didSet { saveCoded(openQueue, "openQueue") } }
    var nextList: Shortcut { didSet { saveCoded(nextList, "nextList") } }
    var previousList: Shortcut { didSet { saveCoded(previousList, "previousList") } }
    var quickPasteModifier: UInt { didSet { save(Int(quickPasteModifier), "quickPasteModifier") } }
    var plainTextModifier: UInt { didSet { save(Int(plainTextModifier), "plainTextModifier") } }

    init() {
        let d = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        func coded<T: Decodable>(_ key: String, _ fallback: T) -> T {
            d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
        }
        func modifier(_ key: String, _ fallback: NSEvent.ModifierFlags) -> UInt {
            (d.object(forKey: key) as? Int).map(UInt.init) ?? fallback.rawValue
        }
        retention = (d.object(forKey: "retention") as? Int).flatMap(Retention.init) ?? .month
        pastesToActiveApp = bool("pastesToActiveApp", true)
        alwaysPlainText = bool("alwaysPlainText", false)
        fetchesLinkPreviews = bool("fetchesLinkPreviews", false)
        showsMenuBarIcon = bool("showsMenuBarIcon", true)
        ignoresConfidential = bool("ignoresConfidential", true)
        ignoresTransient = bool("ignoresTransient", true)
        showsInScreenSharing = bool("showsInScreenSharing", true)
        ignoredApps = coded("ignoredApps", [IgnoredApp(id: "com.apple.Passwords", name: "Passwords"),
                                            IgnoredApp(id: "com.apple.keychainaccess", name: "Keychain Access")])
        showsSuggestions = bool("showsSuggestions", true)
        mcpEnabled = bool(Self.mcpKey, false)
        shelfHeight = d.object(forKey: "shelfHeight") as? Double ?? 332
        hasSeenWelcome = bool("hasSeenWelcome", false)
        accentColor = AccentColor.hex(from: d.string(forKey: "accentColor"))
        appIcon = d.string(forKey: "appIcon").flatMap(AppIcon.init) ?? .classic
        openShelf = coded("openShelf", .openShelf)
        trackpadGesture = d.string(forKey: "trackpadGesture").flatMap(TrackpadGesture.init) ?? .off
        openQueue = coded("openQueue", .openQueue)
        nextList = coded("nextList", .nextList)
        previousList = coded("previousList", .previousList)
        quickPasteModifier = modifier("quickPasteModifier", .command)
        plainTextModifier = modifier("plainTextModifier", .shift)
        AccentColor.shared.custom = accentColor
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange()
    }

    private func saveCoded<T: Encodable>(_ value: T, _ key: String) {
        save((try? JSONEncoder().encode(value)) ?? Data(), key)
    }

    func resetShortcuts() {
        openShelf = .openShelf
        trackpadGesture = .off
        openQueue = .openQueue
        nextList = .nextList
        previousList = .previousList
        quickPasteModifier = NSEvent.ModifierFlags.command.rawValue
        plainTextModifier = NSEvent.ModifierFlags.shift.rawValue
    }

    var captureRules: CaptureRules {
        var rules = CaptureRules()
        rules.ignoredApps = Set(ignoredApps.map(\.id))
        rules.ignoreConfidential = ignoresConfidential
        rules.ignoreTransient = ignoresTransient
        return rules
    }
}

extension NSEvent {
    /// The letter of a ⌘ shortcut. Layouts such as Russian or Greek type Latin letters while ⌘ is held.
    var commandCharacter: String {
        (characters(byApplyingModifiers: .command) ?? charactersIgnoringModifiers ?? "").lowercased()
    }
}
