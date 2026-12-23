import Foundation

/// Whether the microphone still delivers sound, and what to do when it does not (headphones plugged in or out, sleep,
/// another app taking the device): open it again, a few times, then report it lost.
struct CaptureHealth {
    enum Step { case fine, reopen, lost }

    /// A tap delivers buffers all the time, silence included: none for this long means it is dead. Bluetooth
    /// headphones can take a second or two to start.
    static let patience: TimeInterval = 3
    static let attempts = 5

    private var lastSign: TimeInterval
    private var failures = 0

    init(now: TimeInterval) { lastSign = now }

    /// Sound arrived.
    mutating func heard(at now: TimeInterval) { lastSign = now; failures = 0 }

    /// Checked every second, and when macOS says the audio devices changed. `intact`: the engine runs, on the
    /// microphone it was opened with.
    mutating func check(now: TimeInterval, intact: Bool) -> Step {
        if intact, now - lastSign < Self.patience { return .fine }
        guard failures < Self.attempts else { return .lost }
        failures += 1
        lastSign = now
        return .reopen
    }
}
