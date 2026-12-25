import Foundation

/// Decides, from the microphone alone, when the user is talking to Hover.
///
/// Every 20 ms frame is measured: its loudness above the room's floor, and its crest (peak over
/// RMS), which tells a key click or a knock (one sharp spike) from a voice. Silero VAD, once loaded,
/// says which audible frames are speech instead. Speech begins only after `onset` of voiced
/// frames inside the last 300 ms, so a click, a cough or a chair never starts a turn. A frame
/// counts only if it is near the user's own loudness, learned from their accepted turns (per
/// microphone): a colleague a few metres away is 15–20 dB quieter.
public struct VoiceGate: Sendable {
    struct Settings: Sendable {
        /// dB above the floor for a voiced frame.
        let snr: Float = 15
        /// Seconds of voiced frames within 300 ms that start speech.
        let onset: Double = 0.16
        /// dB under the user's learned loudness still accepted (a farther voice is ignored).
        let margin: Float = 13
        /// Seconds of voiced frames an utterance needs to count.
        let minVoiced: Double = 0.18
    }

    public enum Event: Equatable, Sendable { case none, start }

    let settings = Settings()
    /// The user's typical speech loudness (dBFS) on this microphone, once learned.
    public private(set) var userLevel: Float?
    /// Seconds of voice left out as too far, and whether a turn was accepted, since `calibrate`.
    private var tooFar: Double = 0
    private var learned = false
    /// Someone spoke and nobody was heard: the learned level is probably wrong (another gain, a louder day).
    public var outOfReach: Bool { !learned && tooFar >= 1 }
    /// Silero's probability that the audio now is speech, while it runs.
    public var speech: Float?
    public private(set) var floor: Float = -60
    /// Audio time fed so far, in seconds.
    public private(set) var now: Double = 0
    public private(set) var speaking = false
    /// Audio time of the last voiced frame of the current utterance.
    public private(set) var lastVoiced: Double = 0
    public private(set) var startedAt: Double = 0
    /// Voiced seconds and their mean loudness in the current utterance.
    public private(set) var voiced: Double = 0
    public var level: Float { voicedFrames > 0 ? levelSum / Float(voicedFrames) : -120 }

    static let frame = 0.02
    private var window: [Bool] = []
    private var voicedFrames = 0
    private var levelSum: Float = 0
    private var pending: [Float] = []
    private var rate: Double = 16_000

    public init(userLevel: Float? = nil) { self.userLevel = userLevel }

    /// Starts from the level learned for a microphone, if any.
    public mutating func calibrate(_ level: Float?) { userLevel = level; tooFar = 0; learned = false }

    /// Feeds samples (any rate); returns `.start` when speech begins in them.
    public mutating func feed(_ samples: UnsafeBufferPointer<Float>, rate: Double) -> Event {
        if rate != self.rate { self.rate = rate; pending.removeAll() }
        let n = max(1, Int(rate * Self.frame))
        var event = Event.none
        var i = 0
        if !pending.isEmpty {
            let need = n - pending.count
            if samples.count < need { pending.append(contentsOf: samples); return .none }
            pending.append(contentsOf: samples[0..<need])
            if analyze(pending) { event = .start }
            pending.removeAll(keepingCapacity: true)
            i = need
        }
        while i + n <= samples.count {
            if analyze(Array(samples[i..<(i + n)])) { event = .start }
            i += n
        }
        if i < samples.count { pending.append(contentsOf: samples[i...]) }
        return event
    }

    /// Clears the current utterance (keeps the floor and the learned level).
    public mutating func reset() {
        speaking = false; voiced = 0; voicedFrames = 0; levelSum = 0
        window.removeAll(keepingCapacity: true)
    }

    /// Whether the utterance just ended is the user's, by length and loudness.
    public func accepts() -> Bool {
        guard voiced >= settings.minVoiced else { return false }
        if let user = userLevel, level < user - settings.margin { return false }
        return true
    }

    /// An accepted turn teaches the user's loudness (slowly, so one odd turn moves it little).
    @discardableResult
    public mutating func learnLevel(_ l: Float) -> Float? {
        guard l > -100 else { return userLevel }
        learned = true
        userLevel = userLevel.map { $0 * 0.8 + l * 0.2 } ?? l
        return userLevel
    }

    /// One 20 ms frame. Returns true when speech starts here.
    private mutating func analyze(_ x: [Float]) -> Bool {
        now += Self.frame
        var sum: Float = 0, peak: Float = 0
        for v in x { sum += v * v; peak = max(peak, abs(v)) }
        let rms = (sum / Float(x.count)).squareRoot()
        let db = 20 * log10(max(rms, 1e-7))
        let crest = peak / max(rms, 1e-7)
        // The floor falls quickly and rises slowly, so speech never becomes the floor.
        floor = db < floor ? floor + (db - floor) * 0.5 : floor + (db - floor) * 0.002
        // Near the user's own loudness (a farther voice neither starts nor prolongs a turn).
        let near = userLevel.map { db >= $0 - settings.margin } ?? true
        // A softer threshold than a voice needs alone: enough to keep the ends of words.
        let audible = db > floor + settings.snr - 7 && db > -66
        // A voice: clearly over the floor and not one sharp spike or, when Silero runs, an audible
        // frame it hears as speech (its answer covers 32 ms and comes after them: the frame's own
        // loudness says when the sound stops). And near enough.
        let sounds = speech.map { audible && $0 >= SileroVAD.speech } ?? (db > floor + settings.snr && db > -62 && crest < 6.5)
        let isVoice = sounds && near
        if sounds, !near { tooFar += Self.frame }
        // While speaking, an audible frame prolongs it (hysteresis).
        let lingers = audible && (speech.map { $0 >= SileroVAD.lingering } ?? true)
        let keeps = lingers && (userLevel.map { db >= $0 - settings.margin + 2 } ?? true)
        window.append(isVoice)
        if window.count > 15 { window.removeFirst(window.count - 15) }
        if speaking {
            if keeps { lastVoiced = now }
            if isVoice { voiced += Self.frame; voicedFrames += 1; levelSum += db }
            return false
        }
        let count = window.filter { $0 }.count
        guard Double(count) * Self.frame >= settings.onset else { return false }
        speaking = true
        startedAt = now - Double(window.count) * Self.frame
        lastVoiced = now
        voiced = Double(count) * Self.frame
        voicedFrames = count; levelSum = db * Float(count)
        return true
    }
}
