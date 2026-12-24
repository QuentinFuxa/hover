import AppKit

/// A spring as SwiftUI names it: `response` in seconds, `damping` 1 for no overshoot. A new target keeps the speed, so
/// nothing ever restarts.
final class Spring {
    var x: CGFloat
    var to: CGFloat
    var v: CGFloat = 0
    private var stiffness: CGFloat = 0, friction: CGFloat = 0

    init(_ x: CGFloat, _ response: CGFloat, _ damping: CGFloat) {
        self.x = x; to = x
        tune(response, damping)
    }

    @discardableResult func tune(_ response: CGFloat, _ damping: CGFloat) -> Spring {
        let pull = 2 * .pi / response
        stiffness = pull * pull; friction = 2 * damping * pull
        return self
    }

    func step(_ dt: CGFloat) {
        v += (stiffness * (to - x) - friction * v) * dt
        x += v * dt
    }

    func end() { x = to; v = 0 }
    func jump(_ place: CGFloat) { x = place; to = place; v = 0 }
    /// The ground under it moved, not the spring.
    func shift(_ d: CGFloat) { x += d; to += d }
    var rests: Bool { abs(to - x) < 0.01 && abs(v) < 0.1 }
}

enum Motion {
    /// Reduce Motion: everything is at its place at once.
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Moves them all by one display frame. True while one still moves.
    static func step(_ springs: [Spring], _ dt: CGFloat) -> Bool {
        if still {
            // What moved may be what others wait for: they get their frame.
            let moved = springs.contains { $0.x != $0.to }
            springs.forEach { $0.end() }
            return moved
        }
        let turns = max(1, Int((dt * 240).rounded(.up)))
        var moving = false
        for spring in springs {
            if spring.rests { spring.end(); continue }
            moving = true
            for _ in 0..<turns { spring.step(dt / CGFloat(turns)) }
        }
        return moving
    }

    /// How fast something runs, from -1 to 1; `half` points a second give 0.5.
    static func pace(_ v: CGFloat, half: CGFloat = 700) -> CGFloat { still ? 0 : v / (abs(v) + half) }
}

func mix(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat { a + (b - a) * k }

/// 0 before `a`, 1 after `b`, smooth between them.
func ramp(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
    let k = ((x - a) / (b - a)).clamped(0, 1)
    return k * k * (3 - 2 * k)
}

extension CGFloat {
    func clamped(_ low: CGFloat, _ high: CGFloat) -> CGFloat { Swift.min(Swift.max(self, low), Swift.max(low, high)) }
}
