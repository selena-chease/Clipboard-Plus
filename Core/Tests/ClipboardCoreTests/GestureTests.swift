import Testing
@testable import ClipboardCore

/// Moves fingers in 10 steps of 10 ms and returns how often the gesture was recognized.
private func slide(_ tracker: inout GestureTracker, fingers: Int, down: Double, across: Double = 0, resting: Int = 0,
                   step: Double = 0.01, from time: Double = 0, lifts: Bool = true) -> Int {
    var count = 0
    for index in 0...10 {
        let part = Double(index) / 10
        let touches = (0..<fingers).map { finger in
            let moves = finger >= resting
            return GestureTracker.Touch(id: Int32(finger), x: 30 + Double(finger) * 15 + (moves ? across * part : 0), y: 60 - (moves ? down * part : 0))
        }
        if tracker.move(touches, at: time + Double(index) * step) { count += 1 }
    }
    if lifts, tracker.move([], at: time + 11 * step) { count += 1 }
    return count
}

@Suite struct GestureTests {
    @Test func pullDownCountsOnce() {
        for (gesture, fingers) in [(TrackpadGesture.threeFingerPullDown, 3), (.fourFingerPullDown, 4)] {
            var tracker = GestureTracker(gesture)
            #expect(slide(&tracker, fingers: fingers, down: 40) == 1)
            #expect(slide(&tracker, fingers: fingers, down: 40, from: 1) == 1, "works again after lifting")
        }
    }

    @Test func otherMovesAreIgnored() {
        var three = GestureTracker(.threeFingerPullDown)
        #expect(slide(&three, fingers: 3, down: -40) == 0, "up")
        #expect(slide(&three, fingers: 3, down: 5, across: 50) == 0, "sideways")
        #expect(slide(&three, fingers: 3, down: 30, across: 30) == 0, "diagonal")
        #expect(slide(&three, fingers: 3, down: 8) == 0, "short")
        #expect(slide(&three, fingers: 3, down: 20, step: 0.5) == 0, "slow drift")
        #expect(slide(&three, fingers: 2, down: 40) == 0, "scroll")
        #expect(slide(&three, fingers: 3, down: 60, resting: 1) == 0, "scroll with a resting thumb")
        #expect(slide(&three, fingers: 4, down: 40) == 0, "four fingers")
        var four = GestureTracker(.fourFingerPullDown)
        #expect(slide(&four, fingers: 3, down: 40) == 0)
        #expect(slide(&four, fingers: 5, down: 40) == 0)
    }

    @Test func fourFingersThatBecomeThreeAreNotAThreeFingerPull() {
        var tracker = GestureTracker(.threeFingerPullDown)
        #expect(slide(&tracker, fingers: 4, down: 5, lifts: false) == 0)
        #expect(slide(&tracker, fingers: 3, down: 40, from: 0.2) == 0)
        #expect(slide(&tracker, fingers: 3, down: 40, from: 0.4) == 1)
    }

    @Test func clickNeedsThreeFingers() {
        var tracker = GestureTracker(.threeFingerClick)
        #expect(slide(&tracker, fingers: 2, down: 0, lifts: false) == 0)
        #expect(!tracker.wantsClicks && !tracker.press() && !tracker.release())
        #expect(slide(&tracker, fingers: 3, down: 0, lifts: false) == 0)
        #expect(tracker.wantsClicks && tracker.press())
        #expect(slide(&tracker, fingers: 3, down: 40) == 0, "a pull is not a click")
        #expect(tracker.wantsClicks, "the release still belongs to the gesture after the fingers lift")
        #expect(tracker.release() && !tracker.wantsClicks && !tracker.press())
    }

    @Test func offDoesNothing() {
        var tracker = GestureTracker(.off)
        #expect(slide(&tracker, fingers: 3, down: 40, lifts: false) == 0)
        #expect(!tracker.wantsClicks && !tracker.press())
    }
}
