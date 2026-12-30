import AppKit
import ClipboardCore
import IOKit

/// Watches the trackpad for the gesture that opens and closes the shelf.
///
/// macOS has no public way to see fingers on the trackpad while another app is in front, so this uses the system's
/// own MultitouchSupport library. If a future macOS drops it, the gestures stop working and the rest of the app doesn't.
@MainActor
final class Trackpad {
    var onGesture: () -> Void = {}
    private(set) var gesture = TrackpadGesture.off
    private var devices: NSArray?
    private var tapSource: CFRunLoopSource?
    private var arrivals: IONotificationPortRef?

    static var isAvailable: Bool { Multitouch.shared != nil }

    func use(_ new: TrackpadGesture) {
        guard new != gesture else { return }
        gesture = new
        watchForChanges()
        restart()
    }

    /// Trackpads fall silent after sleep, and Bluetooth ones come and go.
    private func watchForChanges() {
        guard arrivals == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        arrivals = port
        IONotificationPortSetDispatchQueue(port, .main)
        var iterator: io_iterator_t = 0
        IOServiceAddMatchingNotification(port, kIOMatchedNotification, IOServiceMatching("AppleMultitouchDevice"), { context, iterator in
            Trackpad.drain(iterator)
            let trackpad = Unmanaged<Trackpad>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { trackpad.restartSoon() }
        }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
        Self.drain(iterator)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartSoon() }
        }
    }

    /// The notification only fires again once every device in it was read.
    nonisolated private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    private func restartSoon() {
        Task {
            try? await Task.sleep(for: .seconds(1))
            restart()
        }
    }

    private func restart() {
        guard let multitouch = Multitouch.shared else { return }
        if let old = devices {
            multitouch.stop(old)
            // A last frame may still be on its way, so the devices outlive it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { _ = old.count }
        }
        devices = nil
        removeTap()
        guard gesture != .off else { return }
        fingers.onGesture = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.recognized() } }
        }
        fingers.onMissingTap = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.addTap() } }
        }
        devices = multitouch.start(gesture)
        addTap()
    }

    private func recognized() {
        guard gesture != .off, !Self.isBusyElsewhere else { return }
        onGesture()
    }

    /// True on the lock screen, in another user's session, and in Mission Control, which a pull down closes.
    private static var isBusyElsewhere: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        if session["CGSSessionScreenIsLocked"] as? Bool == true || session["kCGSSessionOnConsoleKey"] as? Bool == false { return true }
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard ["Dock", "WindowManager"].contains(window[kCGWindowOwnerName as String] as? String),
                  let layer = window[kCGWindowLayer as String] as? Int, (14...19).contains(layer),
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return NSScreen.screens.contains { $0.frame.width == bounds["Width"] && $0.frame.height == bounds["Height"] }
        }
    }

    // MARK: Clicks

    /// Keeps the three-finger click from also pressing what is under the pointer. Needs the same permission as direct paste.
    private func addTap() {
        guard gesture == .threeFingerClick, tapSource == nil, DirectPaste.isAllowed else { return }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
            fingers.handle(type) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        tapSource = source
        fingers.setTap(tap)
    }

    private func removeTap() {
        fingers.setTap(nil)
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tapSource = nil
    }

    // MARK: Settings

    /// What else happens on this Mac when you make the gesture, if anything.
    static func conflict(with gesture: TrackpadGesture) -> String? {
        func value(_ key: String, _ domain: String) -> Int? {
            (CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber)?.intValue
        }
        let trackpad = "com.apple.AppleMultitouchTrackpad"
        if gesture.fingers == 3, value("TrackpadThreeFingerDrag", trackpad) == 1 {
            return "Three-finger drag is on in macOS, so dragging can also open the shelf. Four fingers avoid this."
        }
        let swipe = gesture == .fourFingerPullDown ? "TrackpadFourFingerVertSwipeGesture" : "TrackpadThreeFingerVertSwipeGesture"
        if gesture.isPullDown, value("showAppExposeGestureEnabled", "com.apple.dock") == 1, value(swipe, trackpad) ?? 2 == 2 {
            return "macOS also shows App Exposé for this gesture. You can turn that off in Trackpad settings."
        }
        return nil
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")!)
    }

    #if DEBUG
    static var frameCount: Int { fingers.frameCount }

    /// Sends made-up fingers through the same path as real ones.
    func simulate(pull count: Int, clicks: Bool) {
        let pad = UnsafeRawPointer(bitPattern: 1)!
        fingers.add(pad, GestureTracker(gesture), size: CGSize(width: 1, height: 1))
        defer { _ = fingers.remove(pad) }
        for step in 0...10 {
            let touches = (0..<count).map { GestureTracker.Touch(id: Int32($0), x: 30 + Double($0) * 15, y: 60 - (clicks ? 0 : Double(step) * 3)) }
            fingers.move(pad, touches, at: Double(step) * 0.01)
        }
        if clicks { _ = fingers.handle(.leftMouseDown); _ = fingers.handle(.leftMouseUp) }
        fingers.move(pad, [], at: 0.2)
    }
    #endif
}

private let fingers = Fingers()

/// The fingers on every trackpad. The trackpad reports from a thread of its own, and clicks arrive on the main one.
private final class Fingers: @unchecked Sendable {
    private let lock = NSLock()
    private var trackers: [UnsafeRawPointer: GestureTracker] = [:]
    /// In millimeters.
    private var sizes: [UnsafeRawPointer: CGSize] = [:]
    private var tap: CFMachPort?
    private var isTapOn = false
    private var gestureHandler: @Sendable () -> Void = {}
    private var missingTapHandler: @Sendable () -> Void = {}

    #if DEBUG
    private var frames = 0
    var frameCount: Int { lock.withLock { frames } }
    #endif

    var onGesture: @Sendable () -> Void {
        get { lock.withLock { gestureHandler } }
        set { lock.withLock { gestureHandler = newValue } }
    }
    var onMissingTap: @Sendable () -> Void {
        get { lock.withLock { missingTapHandler } }
        set { lock.withLock { missingTapHandler = newValue } }
    }

    func add(_ pad: UnsafeRawPointer, _ tracker: GestureTracker, size: CGSize) {
        lock.withLock {
            trackers[pad] = tracker
            sizes[pad] = size
        }
    }

    /// Returns false for a device that was never added, such as a mouse.
    func remove(_ pad: UnsafeRawPointer) -> Bool {
        lock.withLock {
            sizes[pad] = nil
            defer { updateTap() }
            return trackers.removeValue(forKey: pad) != nil
        }
    }

    func setTap(_ new: CFMachPort?) {
        lock.withLock {
            if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
            tap = new
            if let new { CGEvent.tapEnable(tap: new, enable: false) }
            isTapOn = false
            updateTap()
        }
    }

    /// The tap is on only while three fingers rest on the trackpad, so every other click goes its usual way.
    private func updateTap() {
        let isWanted = trackers.values.contains { $0.wantsClicks }
        guard isWanted != isTapOn else { return }
        isTapOn = isWanted
        if let tap { CGEvent.tapEnable(tap: tap, enable: isWanted) } else if isWanted { missingTapHandler() }
    }

    /// Takes places from 0 to 1 across the trackpad.
    func move(_ pad: UnsafeRawPointer, _ places: [GestureTracker.Touch], at time: Double) {
        let handler: (@Sendable () -> Void)? = lock.withLock {
            #if DEBUG
            frames += 1
            #endif
            let size = sizes[pad] ?? .zero
            let touches = places.map { GestureTracker.Touch(id: $0.id, x: $0.x * size.width, y: $0.y * size.height) }
            let isRecognized = trackers[pad]?.move(touches, at: time) ?? false
            updateTap()
            return isRecognized ? gestureHandler : nil
        }
        handler?()
    }

    /// Returns true for events that belong to the gesture and should go no further.
    func handle(_ type: CGEventType) -> Bool {
        let (isOurs, handler): (Bool, (@Sendable () -> Void)?) = lock.withLock {
            defer { updateTap() }
            switch type {
            case .leftMouseDown, .rightMouseDown:
                var isOurs = false
                for pad in trackers.keys where trackers[pad]!.press() { isOurs = true }
                return (isOurs, isOurs ? gestureHandler : nil)
            case .leftMouseUp, .rightMouseUp:
                var isOurs = false
                for pad in trackers.keys where trackers[pad]!.release() { isOurs = true }
                return (isOurs, nil)
            case .leftMouseDragged, .rightMouseDragged:
                return (trackers.values.contains { $0.isHoldingClick }, nil)
            default:
                // macOS turned the tap off, for example because it was slow to answer.
                isTapOn = false
                return (false, nil)
            }
        }
        handler?()
        return isOurs
    }
}

/// The few functions this app needs from the system's MultitouchSupport library.
private struct Multitouch: @unchecked Sendable {
    typealias Frame = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    typealias Size = UnsafeMutablePointer<Int32>

    private let list: @convention(c) () -> Unmanaged<CFArray>?
    private let register: @convention(c) (UnsafeRawPointer, Frame) -> Void
    private let unregister: @convention(c) (UnsafeRawPointer, Frame) -> Void
    private let start: @convention(c) (UnsafeRawPointer, Int32) -> Int32
    private let stop: @convention(c) (UnsafeRawPointer) -> Int32
    private let size: @convention(c) (UnsafeRawPointer, Size, Size) -> Int32

    static let shared = Multitouch()

    private init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let list = dlsym(library, "MTDeviceCreateList"),
              let register = dlsym(library, "MTRegisterContactFrameCallback"),
              let unregister = dlsym(library, "MTUnregisterContactFrameCallback"),
              let start = dlsym(library, "MTDeviceStart"),
              let stop = dlsym(library, "MTDeviceStop"),
              let size = dlsym(library, "MTDeviceGetSensorSurfaceDimensions") else { return nil }
        self.list = unsafeBitCast(list, to: (@convention(c) () -> Unmanaged<CFArray>?).self)
        self.register = unsafeBitCast(register, to: (@convention(c) (UnsafeRawPointer, Frame) -> Void).self)
        self.unregister = unsafeBitCast(unregister, to: (@convention(c) (UnsafeRawPointer, Frame) -> Void).self)
        self.start = unsafeBitCast(start, to: (@convention(c) (UnsafeRawPointer, Int32) -> Int32).self)
        self.stop = unsafeBitCast(stop, to: (@convention(c) (UnsafeRawPointer) -> Int32).self)
        self.size = unsafeBitCast(size, to: (@convention(c) (UnsafeRawPointer, Size, Size) -> Int32).self)
    }

    /// One finger in a frame is 96 bytes: its number at 16, what it is doing at 20, and its place from 0 to 1 at 32 and 36.
    private static let frame: Frame = { pad, data, count, time, _ in
        guard let pad else { return 0 }
        var touches: [GestureTracker.Touch] = []
        if let data, count > 0 {
            for index in 0..<Int(count) {
                let finger = data + index * 96
                // 3 is a finger landing and 4 one that touches; the others hover or lift.
                guard (3...4).contains(finger.load(fromByteOffset: 20, as: Int32.self)) else { continue }
                touches.append(.init(id: finger.load(fromByteOffset: 16, as: Int32.self),
                                     x: Double(finger.load(fromByteOffset: 32, as: Float.self)),
                                     y: Double(finger.load(fromByteOffset: 36, as: Float.self))))
            }
        }
        fingers.move(pad, touches, at: time)
        return 0
    }

    func start(_ gesture: TrackpadGesture) -> NSArray? {
        guard let devices = list()?.takeRetainedValue() else { return nil }
        for pad in pads(devices) {
            var width: Int32 = 0, height: Int32 = 0
            // In hundredths of a millimeter. A Magic Mouse is taller than wide, and a Touch Bar only a few millimeters high.
            guard size(pad, &width, &height) == 0, width > height, height > 3000 else { continue }
            fingers.add(pad, GestureTracker(gesture), size: CGSize(width: Double(width) / 100, height: Double(height) / 100))
            register(pad, Self.frame)
            _ = start(pad, 0)
        }
        return devices
    }

    func stop(_ devices: NSArray) {
        for pad in pads(devices) where fingers.remove(pad) {
            unregister(pad, Self.frame)
            _ = stop(pad)
        }
    }

    private func pads(_ devices: CFArray) -> [UnsafeRawPointer] {
        (0..<CFArrayGetCount(devices)).compactMap { CFArrayGetValueAtIndex(devices, $0) }
    }
}
