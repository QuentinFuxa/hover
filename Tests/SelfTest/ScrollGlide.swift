import CoreGraphics
import Foundation
@testable import DiveKit

/// A scroll sets off and stops softly, and goes exactly as far as asked.
@MainActor func scrollGlideChecks() async {
    for (down, right, grain) in [(785, 0, 1), (-785, 0, 1), (98, 0, 1), (30, -412, 1), (0, 15, 1), (-1003, 0, 5), (0, -15, 3), (0, 0, 1)] {
        var glide = ScrollGlide(down: down, right: right, points: Double(max(abs(down), abs(right))), grain: grain)
        let steps = (1...60).map { glide.step(at: Double($0) / 60) }, name = "\(down),\(right) by \(grain)"
        check(steps.reduce(0) { $0 + $1.down } == down && steps.reduce(0) { $0 + $1.right } == right, "it goes as far as asked: \(name)")
        check(steps.allSatisfy { $0.down * down >= 0 && $0.right * right >= 0 }, "never back: \(name)")
        check(steps.dropLast().allSatisfy { $0.down % grain == 0 && $0.right % grain == 0 }, "by whole steps: \(name)")
    }
    var glide = ScrollGlide(down: 785, right: 0, points: 785)
    let steps = (1...60).map { glide.step(at: Double($0) / 60).down }, most = steps.max()!, top = steps.firstIndex(of: most)!
    check(steps.first! <= 1 && steps.last! <= 1 && steps[0..<6].max()! < most / 2, "no jump at its ends: \(steps)")
    check(most < 785 / 30 && (15..<27).contains(top), "the most speed comes early, and stays under twice the mean: \(most) at \(top)")
    check((0.5..<0.62).contains(glide.seconds) && ScrollGlide(down: 98, right: 0, points: 98).seconds < 0.2, "a small one is short: \(glide.seconds) s")

    // What the Mac would get, by the clock.
    let before = InputDriver.reached
    defer { InputDriver.reached = before }
    var events = 0
    InputDriver.reached = { _ in events += 1 }
    let began = Date()
    await InputDriver().scroll(pixelsDown: 785, right: 0)
    let took = Date().timeIntervalSince(began)
    check(took > 0.5 && took < 0.8 && events > 6, "a screen: \(took) s, \(events) events")
}
