import AppKit
import CoreVideo
@testable import DiveKit

// Quiet-window overlap and wake-up measurements use synthetic display samples.
// No screen capture, input events, API keys, paid calls or OCR text in the output.
func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
func makeBuffer(_ shade: UInt8) -> CVPixelBuffer {
    var p: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
    precondition(CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, attrs, &p) == kCVReturnSuccess)
    let buffer = p!
    CVPixelBufferLockBaseAddress(buffer, [])
    for y in 0..<180 {
        let row = CVPixelBufferGetBaseAddress(buffer)!.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer))
        row.assumingMemoryBound(to: UInt32.self).initialize(repeating: 0xff000000 | 0x010101 * UInt32(shade), count: 320)
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
}
let dark = makeBuffer(0), light = makeBuffer(255)
let screen = ScreenStream(display: CGMainDisplayID(), maxWidth: 320)
var ordinary = [Double](), overlap = [Double](), wake = [Double]()
for i in 0..<9 {
    for optimized in i.isMultiple(of: 2) ? [true, false] : [false, true] {
        screen.receive(dark, dirty: nil)
        let end = now()
        try await Task.sleep(nanoseconds: 80_000_000)  // simulated response tail
        let since = ScreenStream.settleStart(actionEnded: optimized ? end : nil, navigated: false, timeout: 1)
        let frame = await screen.settled(since: since)
        let elapsed = now() - end
        precondition(frame != nil && elapsed >= 0.12, "quiet window was shortened")
        if optimized { overlap.append(elapsed) } else { ordinary.append(elapsed) }
    }
    let before = screen.frame()!
    let start = now()
    let update = Task {
        try await Task.sleep(nanoseconds: 60_000_000)
        screen.receive(light, dirty: nil)
    }
    let changed = await screen.waitForChange(from: before, timeout: 0.5)
    try await update.value
    precondition(changed)
    wake.append(now() - start)
}
func median(_ samples: [Double]) -> Int { Int((samples.sorted()[samples.count / 2] * 1000).rounded()) }
print("Local timing n=9, median in ms. 80 ms simulated stream tail + quiet window:", median(ordinary), "→", median(overlap))
print("Wait capped at 500 ms with change scheduled at 60 ms:", median(wake))
