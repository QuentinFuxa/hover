import AppKit

/// Tells a hand resting on the trackpad from someone taking over.
///
/// Every pointer event used to hold clicks back for half a second and drop the click being checked, and every scroll event
/// counted as a take-over. macOS can send a scroll event when two fingers rest on the pad, before anything moves, and
/// goes on sending them after the fingers left. Small movements are now ignored; clicks, keys, Escape and a real
/// movement still count at once.
struct TouchFilter {
    /// Points of movement within `window` that mean "I am taking over". 0: every event counts, as before.
    let tolerance: Double
    static let window = 0.5
    private var moves: [(t: TimeInterval, d: Double)] = []
    private var scrolls: [(t: TimeInterval, d: Double)] = []

    init(tolerance: Double = Preferences.touchTolerance) { self.tolerance = tolerance }

    /// Whether this event of the user's is meant.
    mutating func counts(_ event: NSEvent, at t: TimeInterval) -> Bool {
        switch event.type {
        case .mouseMoved: return moved(event.deltaX, event.deltaY, at: t)
        case .scrollWheel:
            // A mouse wheel turns in lines: each notch is meant.
            let scale = event.hasPreciseScrollingDeltas ? 1.0 : 1000
            return scrolled(event.scrollingDeltaX * scale, event.scrollingDeltaY * scale, momentum: !event.momentumPhase.isEmpty, at: t)
        // As for a movement: 5 % or 5° within `window` (`TouchPause` alone listens to them).
        case .magnify: return scrolled(event.magnification * 600, 0, momentum: false, at: t)
        case .rotate: return scrolled(Double(event.rotation) * 6, 0, momentum: false, at: t)
        default: return true
        }
    }

    mutating func moved(_ dx: Double, _ dy: Double, at t: TimeInterval) -> Bool { Self.add(hypot(dx, dy), to: &moves, at: t, over: tolerance) }

    mutating func scrolled(_ dx: Double, _ dy: Double, momentum: Bool, at t: TimeInterval) -> Bool {
        if tolerance > 0, momentum { return false }
        return Self.add(hypot(dx, dy), to: &scrolls, at: t, over: tolerance)
    }

    private static func add(_ d: Double, to list: inout [(t: TimeInterval, d: Double)], at t: TimeInterval, over tolerance: Double) -> Bool {
        guard tolerance > 0 else { return true }
        list.removeAll { t - $0.t > window }
        list.append((t, d))
        return list.reduce(0) { $0 + $1.d } >= tolerance
    }
}
