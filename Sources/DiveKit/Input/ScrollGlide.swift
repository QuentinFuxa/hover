import Foundation

/// How a scroll is spread over time: it sets off softly, as under a finger, and dies away slowly. All of it is sent, to the unit.
struct ScrollGlide {
    /// Wheel units, points or lines; positive = further down/right.
    let down: Int, right: Int
    let seconds: Double
    /// The smallest step but for the last one.
    let grain: Int
    private var sent = (down: 0, right: 0)

    init(down: Int, right: Int, points: Double, grain: Int = 1) {
        self.down = down; self.right = right; self.grain = grain
        seconds = InputDriver.motionDuration(distance: points, rate: 1200)
    }

    /// How much of the way is done after `time`, both 0 to 1. The most speed comes a third of the way in.
    static func ease(_ time: Double) -> Double { PointerPath.ease(pow(min(1, max(0, time)), 0.8)) }

    /// What to send at `time`, 0 to 1, after what was sent before.
    mutating func step(at time: Double) -> (down: Int, right: Int) {
        func due(_ all: Int) -> Int { time >= 1 ? all : Int(Double(all) * Self.ease(time)) / grain * grain }
        let now = (down: due(down), right: due(right))
        defer { sent = now }
        return (now.down - sent.down, now.right - sent.right)
    }
}
