import Foundation

/// The trackpad gesture that opens and closes the shelf.
public enum TrackpadGesture: String, CaseIterable, Sendable {
    case off, threeFingerClick, threeFingerPullDown, fourFingerPullDown

    public var fingers: Int {
        switch self {
        case .off: 0
        case .threeFingerClick, .threeFingerPullDown: 3
        case .fourFingerPullDown: 4
        }
    }

    public var isPullDown: Bool { self == .threeFingerPullDown || self == .fourFingerPullDown }
}

/// Follows the fingers on one trackpad and says when they make the chosen gesture.
public struct GestureTracker: Sendable {
    /// A finger on the trackpad, in millimeters from the bottom left corner.
    public struct Touch: Sendable {
        public var id: Int32
        public var x, y: Double

        public init(id: Int32, x: Double, y: Double) {
            self.id = id
            self.x = x
            self.y = y
        }
    }

    /// How far the fingers move down, in millimeters, and how long they may take.
    static let distance = 15.0, duration = 0.8

    public let gesture: TrackpadGesture
    private var count = 0
    private var start: [Int32: Touch] = [:]
    private var startTime = 0.0
    /// Set after a pull down, or when too many fingers touch, until every finger is lifted.
    private var isDone = false
    private var isPressing = false

    public init(_ gesture: TrackpadGesture) { self.gesture = gesture }

    /// Takes the fingers now on the trackpad. Returns true once per pull down.
    public mutating func move(_ touches: [Touch], at time: Double) -> Bool {
        count = touches.count
        guard gesture.isPullDown else { return false }
        if touches.isEmpty { isDone = false }
        if touches.count > gesture.fingers { isDone = true }
        guard !isDone, touches.count == gesture.fingers else {
            start = [:]
            return false
        }
        guard touches.allSatisfy({ start[$0.id] != nil }), time - startTime <= Self.duration else {
            start = Dictionary(touches.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            startTime = time
            return false
        }
        let moves = touches.map { (across: $0.x - start[$0.id]!.x, down: start[$0.id]!.y - $0.y) }
        let down = moves.map(\.down).reduce(0, +) / Double(moves.count)
        let across = moves.map(\.across).reduce(0, +) / Double(moves.count)
        // Every finger has to take part, so a resting thumb doesn't turn a scroll into a pull down.
        guard down >= Self.distance, abs(across) < down / 2, moves.allSatisfy({ $0.down > down / 2 }) else { return false }
        isDone = true
        return true
    }

    /// True while a click would be the gesture, or while one is held down.
    public var wantsClicks: Bool { gesture == .threeFingerClick && (count == gesture.fingers || isPressing) }

    /// The trackpad was pressed. Returns true if this click is the gesture.
    public mutating func press() -> Bool {
        isPressing = gesture == .threeFingerClick && count == gesture.fingers
        return isPressing
    }

    /// The trackpad was released. Returns true if the press belonged to the gesture.
    public mutating func release() -> Bool {
        defer { isPressing = false }
        return isPressing
    }

    public var isHoldingClick: Bool { isPressing }
}
