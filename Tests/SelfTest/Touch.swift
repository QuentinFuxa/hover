import AppKit
import Foundation
@testable import DiveKit

/// The user's hand on the trackpad while a task runs: resting is not taking over. Events are built, never posted.
@MainActor func touchChecks() {
    func event(_ dy: Double, phase: Int64 = 0, momentum: Int64 = 0, precise: Bool = true) -> NSEvent {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1, wheel1: Int32(dy), wheel2: 0, wheel3: 0)!
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return NSEvent(cgEvent: e)!
    }
    func move(_ dx: Int64, _ dy: Int64) -> NSEvent {
        let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left)!
        e.setIntegerValueField(.mouseEventDeltaX, value: dx)
        e.setIntegerValueField(.mouseEventDeltaY, value: dy)
        return NSEvent(cgEvent: e)!
    }
    var touch = TouchFilter(tolerance: 30)
    check(!touch.counts(event(0, phase: 128), at: 1), "two fingers resting on the pad are not a scroll")
    check(!(0..<20).contains { touch.counts(event(40, momentum: 2), at: 1 + Double($0) * 0.016) }, "nor is what is left of an earlier one")
    check(touch.counts(event(40, phase: 2), at: 3), "a real scroll counts at once")
    check(touch.counts(event(1, precise: false), at: 5), "so does one notch of a mouse wheel")
    check(!(0..<8).contains { touch.counts(move(1, 1), at: 6 + Double($0) * 0.03) }, "a resting finger that drifts is not a take-over")
    var needed = 0
    for i in 0..<30 { needed = i + 1; if touch.counts(move(6, 0), at: 8 + Double(i) * 0.008) { break } }
    check(needed <= 6, "a real movement counts within \(needed * 8) ms")
    check(!(0..<10).contains { touch.counts(move(4, 0), at: 10 + Double($0)) }, "slow drift over seconds does not add up")
    var off = TouchFilter(tolerance: 0)
    check(off.counts(move(1, 0), at: 1) && off.counts(event(0, phase: 128), at: 1) && off.counts(event(5, momentum: 2), at: 1), "0: every event counts")
}
