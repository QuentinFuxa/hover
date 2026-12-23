import CoreVideo
import Foundation
@testable import DiveKit

/// Waiting for the screen: a dialog fading out is waited for, a video next to it is not.
@MainActor func settlingChecks() async {
    let dialog = CGRect(x: 300, y: 150, width: 400, height: 300), video = CGRect(x: 800, y: 80, width: 240, height: 135)
    let caret = CGRect(x: 100, y: 600, width: 2, height: 14)
    typealias Change = MovingAreas.Change
    func every(_ gap: Double, from: Double, to: Double, _ r: CGRect) -> [Change] {
        stride(from: from, through: to, by: gap).map { ($0, r) }
    }
    check(MovingAreas.find(in: every(0.033, from: 8, to: 9.98, video), at: 10) == [video], "a video moves on its own")
    check(MovingAreas.find(in: every(0.5, from: 8.1, to: 9.7, caret), at: 10) == [caret], "so does a blinking caret")
    check(MovingAreas.find(in: every(0.016, from: 9.6, to: 9.85, dialog), at: 10).isEmpty, "a dialog that just opened does not")
    check(MovingAreas.find(in: every(0.016, from: 8.4, to: 9.1, dialog), at: 10).isEmpty, "nor does a long animation that ended")
    check(MovingAreas.find(in: [(9.9, dialog)], at: 10).isEmpty, "nor one hover effect")
    check(
        MovingAreas.find(in: every(0.033, from: 8, to: 9.98, video) + every(0.016, from: 9.6, to: 9.9, dialog), at: 10) == [video],
        "a video beside a dialog: only the video")
    check(!MovingAreas.holds([caret], dialog) && !MovingAreas.holds([video], dialog), "a larger change is not hidden by a small moving area")

    // The same through the stream, with the timing of a real close: the dialog opened 0.3 s before the click, then fades.
    func run(sustained: Bool, fading: Double, playing: Bool) async -> (ms: Int, early: Bool) {
        var pixels: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        CVPixelBufferCreate(nil, 1120, 725, kCVPixelFormatType_32BGRA, attributes, &pixels)
        let sample = pixels!
        let stream = ScreenStream(display: 1, maxWidth: 1120, sustainedOnly: sustained)
        func play(_ seconds: Double, _ extra: CGRect?) async {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            while ProcessInfo.processInfo.systemUptime < end {
                let rects = (extra.map { [$0] } ?? []) + (playing ? [video] : [])
                if !rects.isEmpty { stream.receive(sample, dirty: rects) }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
        await play(0.7, nil); await play(0.15, dialog); await play(0.15, nil)
        stream.markAction()
        let start = ProcessInfo.processInfo.systemUptime
        var still = true
        let screen = Task {
            await play(fading, dialog); still = false; await play(1.2, nil)
        }
        _ = await stream.settled(since: start)
        let result = (Int((ProcessInfo.processInfo.systemUptime - start) * 1000), still)
        screen.cancel()
        return result
    }
    let old = await run(sustained: false, fading: 0.3, playing: false), new = await run(sustained: true, fading: 0.3, playing: false)
    check(old.early && !new.early, "a closing dialog is waited for (before: \(old.ms) ms, half faded; now: \(new.ms) ms)")
    let both = await run(sustained: true, fading: 0.3, playing: true)
    check(!both.early && both.ms < 800, "also beside a playing video, without waiting for the video (\(both.ms) ms)")
    let quiet = await run(sustained: true, fading: 0, playing: true)
    check(quiet.ms < 300, "a video alone does not hold the next step (\(quiet.ms) ms)")
}
