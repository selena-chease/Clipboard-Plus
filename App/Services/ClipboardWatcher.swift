import AppKit
import ClipboardCore

/// Polls the pasteboard's change count; macOS has no notification for copies.
@MainActor
final class ClipboardWatcher {
    private let pasteboard = AppEnvironment.pasteboard
    private var lastChange: Int
    private var timer: Timer?
    private var emptyChecks = 0
    var rules: () -> CaptureRules = { CaptureRules() }
    var isPaused: () -> Bool = { false }
    var onCopy: (ClipRecord) -> Void = { _ in }

    init() { lastChange = pasteboard.changeCount }

    func start() {
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check() {
        guard pasteboard.changeCount != lastChange else { return }
        // Apps clear the pasteboard first and fill it a moment later, without a second change.
        // While it is empty, look again on the next ticks before giving up on this change.
        if !isPaused(), pasteboard.types?.isEmpty ?? true, emptyChecks < 15 {
            emptyChecks += 1
            return
        }
        emptyChecks = 0
        lastChange = pasteboard.changeCount
        guard !isPaused() else { return }
        let app = NSWorkspace.shared.frontmostApplication
        if let record = PasteboardIO.read(pasteboard, sourceID: app?.bundleIdentifier,
                                          sourceName: app?.localizedName, rules: rules()) {
            onCopy(record)
        }
    }
}
