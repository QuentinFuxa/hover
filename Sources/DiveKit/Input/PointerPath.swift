import CoreGraphics
import Foundation

/// The way of the pointer from one place to another: a curve that leaves in the direction the last one ended and lands almost
/// straight, so one movement follows from the other.
public struct PointerPath: Sendable {
    private let from, leave, land, to: CGPoint

    /// `heading`: the direction of the last movement. `room`: what the curve must not leave, such as the display.
    /// `bow`: how far it swings, as a share of the distance; 0 for a straight line.
    public init(from: CGPoint, to: CGPoint, heading: CGVector? = nil, in room: CGRect? = nil, bow: Double = 0.15) {
        let dx = to.x - from.x, dy = to.y - from.y, distance = hypot(dx, dy)
        let normal = distance > 0 ? CGVector(dx: -dy / distance, dy: dx / distance) : .zero
        // How much of the last movement goes across this one. Without any, it swings upwards, as a wrist does.
        let across = heading.map { $0.dx * normal.dx + $0.dy * normal.dy } ?? 0
        let side: Double = abs(across) > 0.05 ? (across > 0 ? 1 : -1) : normal.dy > 0 ? -1 : 1
        let swing = min(110, distance * bow) * (0.6 + 0.4 * min(1, abs(across)))
        func path(_ h: Double) -> PointerPath {
            func at(_ share: Double, _ off: Double) -> CGPoint {
                CGPoint(x: from.x + dx * share + normal.dx * off, y: from.y + dy * share + normal.dy * off)
            }
            return PointerPath(from: from, leave: at(1 / 3, h), land: at(2 / 3, h * 0.45), to: to)
        }
        // Along an edge of the display it swings the other way, or not at all.
        let allowed = room.map { $0.insetBy(dx: 2, dy: 2).union(CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(dx), height: abs(dy))) }
        let fits = [side * swing, -side * swing].map(path).first { way in
            allowed.map { room in (1..<10).allSatisfy { room.insetBy(dx: -0.01, dy: -0.01).contains(way.point(Double($0) / 10)) } } ?? true
        }
        self = fits ?? path(0)
    }

    private init(from: CGPoint, leave: CGPoint, land: CGPoint, to: CGPoint) {
        self.from = from; self.leave = leave; self.land = land; self.to = to
    }

    /// `share`: how much of the way is done, 0 to 1.
    public func point(_ share: Double) -> CGPoint {
        let t = min(1, max(0, share)), u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * from.x + b * leave.x + c * land.x + d * to.x, y: a * from.y + b * leave.y + c * land.y + d * to.y)
    }

    /// The direction it ends in, of length 1.
    public var heading: CGVector? {
        let dx = to.x - land.x, dy = to.y - land.y, length = hypot(dx, dy)
        return length > 0.5 ? CGVector(dx: dx / length, dy: dy / length) : nil
    }

    /// How much of the way is done after `time`, both 0 to 1: a soft start, the most speed a little before the middle, a long landing.
    public static func ease(_ time: Double) -> Double {
        let t = pow(min(1, max(0, time)), 0.9)
        return t * t * t * (10 - 15 * t + 6 * t * t)
    }
}
