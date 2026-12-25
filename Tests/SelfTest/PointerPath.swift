import CoreGraphics
import Foundation
@testable import DiveKit

/// The way of the pointer between two places.
@MainActor func pointerPathChecks() async {
    let display = CGRect(x: 0, y: 0, width: 1512, height: 982), shares = (0...100).map { Double($0) / 100 }
    let stops = [(200, 300), (900, 340), (1100, 800), (400, 700), (1500, 5), (8, 975), (8, 20), (1504, 20), (700, 500), (712, 508)].map {
        CGPoint(x: $0.0, y: $0.1)
    }
    var heading: CGVector?
    for (a, b) in zip(stops, stops.dropFirst()) {
        let path = PointerPath(from: a, to: b, heading: heading, in: display), way = shares.map { path.point(PointerPath.ease($0)) }
        let distance = hypot(b.x - a.x, b.y - a.y)
        check(way.first == a && hypot(way.last!.x - b.x, way.last!.y - b.y) < 0.001, "it goes from one end to the other: \(a) \(b)")
        check(way.allSatisfy { display.contains($0) }, "it stays on the display: \(a) \(b)")
        let off = way.map { abs((b.x - a.x) * ($0.y - a.y) - (b.y - a.y) * ($0.x - a.x)) / distance }.max()!
        check(off < min(75, distance * 0.11), "it stays near the straight line: \(off) for \(distance)")
        let steps = zip(way, way.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        check(steps.max()! < distance * 0.022 && steps.first! < 0.05 * steps.max()! && steps.last! < 0.05 * steps.max()!, "no jump on the way, nor at its ends")
        heading = path.heading
    }
    let straight = PointerPath(from: stops[0], to: stops[2], bow: 0).point(0.5)
    check(hypot(straight.x - 650, straight.y - 550) < 0.001, "without a bow it is a straight line")
    // It keeps to the side it was going to.
    for down in [1.0, -1] {
        let path = PointerPath(from: .zero, to: CGPoint(x: 600, y: 0), heading: CGVector(dx: 0, dy: down))
        check(path.point(0.4).y * down > 20, "it leaves the way the last one ended")
    }

    // What the Mac would get, by the clock.
    let before = InputDriver.reached
    defer { InputDriver.reached = before }
    var events = 0
    InputDriver.reached = { _ in events += 1 }
    let input = InputDriver(), start = input.pointer, far = CGPoint(x: start.x + 600, y: start.y)
    var seen: [CGPoint] = []
    input.onPointer = { seen.append($0) }
    let began = Date()
    await input.move(to: far)
    let took = Date().timeIntervalSince(began)
    check(took > 0.36 && took < 0.6 && seen.count == events && seen.count > 12 && seen.last == far, "600 points: \(took) s, \(seen.count) places")
    seen = []
    await input.move(to: far, speed: .fast)
    check(seen.count > 4 && seen.last == far, "a fast one glides too: \(seen.count) places")
}
