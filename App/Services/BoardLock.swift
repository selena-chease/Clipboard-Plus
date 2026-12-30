import AppKit
import LocalAuthentication

/// One unlock opens every locked board until the shelf has been closed for three minutes,
/// or the Mac sleeps or locks.
@MainActor @Observable
final class BoardLock {
    private(set) var isUnlocked = false
    /// True while macOS asks for Touch ID or the password.
    @ObservationIgnored private(set) var isAsking = false
    @ObservationIgnored private var relock: Task<Void, Never>?
    @ObservationIgnored var onLock: () -> Void = {}

    init() {
        let lockNow: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.lock() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lockNow)
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: lockNow)
    }

    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        // An unavailable authentication service must not silently unlock private content.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        isAsking = true
        defer { isAsking = false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    func unlock() async -> Bool {
        if !isUnlocked { isUnlocked = await authenticate(reason: "open your locked boards") }
        return isUnlocked
    }

    func lock() {
        relock?.cancel()
        guard isUnlocked else { return }
        isUnlocked = false
        onLock()
    }

    func shelfOpened() { relock?.cancel() }

    func shelfClosed() {
        relock?.cancel()
        guard isUnlocked else { return }
        relock = Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            if !Task.isCancelled { self?.lock() }
        }
    }
}
