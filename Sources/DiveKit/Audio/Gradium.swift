import Foundation

/// A cloud speech-to-text stream for one utterance (ElevenLabs Scribe or Gradium), as the ears use it:
/// audio in, live words out, the final text on commit.
public protocol CloudSpeechSession: AnyObject {
    /// Live words of the current utterance (any queue).
    var onPartial: ((String) -> Void)? { get set }
    var createdAt: Date { get }
    var isOpen: Bool { get }
    var isDead: Bool { get }
    /// 16 kHz mono PCM16, in order.
    func send(_ pcm: Data)
    /// Final text of the audio sent since the last commit (the session stays open for more).
    func commitSegment(timeout: TimeInterval) async -> String?
    /// Ends the utterance: the final text of what is left, then the session closes.
    func commit(timeout: TimeInterval) async -> String?
    /// Words that came after the last commit was answered.
    var late: String { get }
    func close()
}

extension CloudSpeechSession {
    public func commitSegment() async -> String? { await commitSegment(timeout: 1.5) }
    public func commit() async -> String? { await commit(timeout: 1.5) }
    public var late: String { "" }
}

/// Which speech engine listens: `speechEngine` (elevenlabs, gradium, local, whisper-gpu) when set, else
/// ElevenLabs when it is connected, else Gradium when there is a Gradium key, else Parakeet on this Mac.
/// Without its key, a service leaves the voice to Parakeet.
public enum CloudSpeech {
    public static var engine: String {
        engine(setting: Preferences.speechEngine, hasElevenLabs: hasElevenLabs, hasGradiumKey: Credentials.gradiumKey() != nil)
    }

    static func engine(setting: String?, hasElevenLabs: Bool, hasGradiumKey: Bool) -> String {
        // Older versions named the voice on this Mac after Apple's recognizer or Whisper.
        if let setting, !setting.isEmpty { return ["apple", "whisper"].contains(setting) ? "local" : setting }
        return hasElevenLabs ? "elevenlabs" : hasGradiumKey ? "gradium" : "local"
    }

    /// `speechEngine` once a key leaves the Vault: a choice of that key's engine no longer holds (nil: the default
    /// again), any other choice stays. Adding a key never sets it: the default already prefers ElevenLabs.
    public static func setting(afterRemoving keyID: String, current: String?) -> String? {
        let engine = ["GRADIUM_API_KEY": "gradium", "ELEVENLABS_API_KEY": "elevenlabs"][keyID]
        return engine != nil && current == engine ? nil : current
    }

    /// `speechEngine` from the Vault's ElevenLabs switch: off is Gradium when it has a key, else the Mac.
    public static func setting(elevenLabs on: Bool, hasGradiumKey: Bool) -> String {
        on ? "elevenlabs" : hasGradiumKey ? "gradium" : "local"
    }

    public static var hasElevenLabs: Bool {
        Credentials.elevenLabsKey() != nil || (ElevenLabsConnection.connected && ElevenLabsConnection.supported)
    }

    /// Key-based sessions start immediately. ScribeLink prepares signed-in Scribe sessions asynchronously.
    static func session() -> CloudSpeechSession? {
        switch engine {
        case "gradium": return Credentials.gradiumKey().map { GradiumSession(key: $0) }
        case "elevenlabs": return Credentials.elevenLabsKey().map { ScribeSession(auth: .key($0)) }
        default: return nil
        }
    }

    static var available: Bool {
        switch engine {
        case "gradium": return Credentials.gradiumKey() != nil
        case "elevenlabs": return hasElevenLabs
        default: return false
        }
    }
}

/// Gradium streaming speech to text (one WebSocket, docs.gradium.ai): words arrive while the user speaks,
/// and a flush returns the rest of the turn once the server has processed all the audio sent.
public final class GradiumSession: NSObject, CloudSpeechSession, @unchecked Sendable, URLSessionWebSocketDelegate {
    public var onPartial: ((String) -> Void)?
    public let createdAt = Date()
    /// Where Gradium processes the audio, from its ready message ("pinned; zone=eu", …).
    public private(set) var residency: String?

    static let endpoint = URL(string: "wss://api.gradium.ai/api/speech/asr")!

    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private let lock = NSLock()
    private var opened = false
    private var dead = false
    private var refused = false
    private let flushes = FlushQueue()
    private var readyWaiter: CheckedContinuation<Void, Never>?
    /// Seconds of quiet audio sent last.
    private var trailingQuiet: TimeInterval = 0
    /// How much audio must follow a word before a flush: the model's own look-ahead. With less (0.5 s before), the last word of
    /// "descends jusqu'aux commentaires" came after the answer to the flush, and was lost.
    private let lookahead: TimeInterval
    private let rate: Int

    public var isOpen: Bool { lock.withLock { opened && !dead } }
    public var isDead: Bool { lock.withLock { dead } }

    init(key: String, rate: Int = 16_000) {
        self.rate = rate
        // Frames are 80 ms; Gradium's default lookahead is 10 frames (0.8 s), less is faster but rougher.
        let delay = Preferences.gradiumDelayFrames
        lookahead = Self.lookahead(delay: delay)
        super.init()
        var request = URLRequest(url: Self.endpoint)
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        self.session = session
        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()
        receive()
        message([
            "type": "setup",
            "model_name": Preferences.gradiumModel,
            "input_format": "pcm_\(rate)",
            "json_config": Self.config(delay: delay),
        ])
    }

    /// Gradium refuses a setup without a language. "any" has it tell the language of each session, which is one utterance here.
    static func config(delay: Int) -> [String: Any] { ["language": SpokenLanguage.chosen ?? "any", "delay_in_frames": delay] }

    static func lookahead(delay: Int) -> TimeInterval { max(0.5, Double(delay) * 0.08) }

    public var late: String { flushes.late }

    public func send(_ pcm: Data) {
        guard !pcm.isEmpty, !isDead else { return }
        let quiet = Self.level(pcm) < 400  // about -38 dBFS: a pause, not a word
        let seconds = Double(pcm.count / 2) / Double(rate)
        lock.withLock { trailingQuiet = quiet ? trailingQuiet + seconds : 0 }
        message(["type": "audio", "audio": pcm.base64EncodedString()])
    }

    /// Mean absolute amplitude of PCM16 samples.
    static func level(_ pcm: Data) -> Int {
        pcm.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            guard !samples.isEmpty else { return 0 }
            return samples.reduce(0) { $0 + abs(Int($1)) } / samples.count
        }
    }

    public func commitSegment(timeout: TimeInterval) async -> String? {
        guard !isDead else { return nil }
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            let id = flushes.begin(c)
            // Top up what the pause already sent (push to talk sends none).
            let missing = max(0, lookahead - lock.withLock { trailingQuiet })
            if missing > 0.04 { message(["type": "audio", "audio": Data(count: Int(missing * Double(rate)) * 2).base64EncodedString()]) }
            lock.withLock { trailingQuiet = max(trailingQuiet, lookahead) }
            message(["type": "flush", "flush_id": id])
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [flushes] in flushes.expire(id) }
            if isDead { flushes.close() }
        }
    }

    public func commit(timeout: TimeInterval) async -> String? {
        let text = await commitSegment(timeout: timeout)
        close()
        return text
    }

    public func close() {
        lock.withLock { dead = true }
        task?.cancel(with: .normalClosure, reason: nil)
        session?.finishTasksAndInvalidate()
        finishAll()
    }

    /// Whether Gradium takes the key: it answers `ready` to the setup (no audio is sent, nothing is billed).
    public static func check(key: String, timeout: TimeInterval = 8) async -> Vault.Check {
        let s = GradiumSession(key: key)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            s.lock.lock()
            if s.opened || s.dead { s.lock.unlock(); c.resume(); return }
            s.readyWaiter = c
            s.lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak s] in s?.wakeReady() }
        }
        let (open, refused, zone) = s.lock.withLock { (s.opened && !s.dead, s.refused, s.residency) }
        s.close()
        if open { return .ok(zone.map { "Connected · \($0)" } ?? "Connected") }
        if refused { return .refused("The service refused this key") }
        return .unreachable("No answer: check your connection")
    }

    // MARK: private

    private func finishAll() {
        flushes.close()
        wakeReady()
    }

    private func wakeReady() {
        let c: CheckedContinuation<Void, Never>? = lock.withLock {
            defer { readyWaiter = nil }; return readyWaiter
        }
        c?.resume()
    }

    private func message(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let text = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(text)) { [weak self] error in if error != nil { self?.fail() } }
    }

    private func fail(refused: Bool = false) {
        lock.withLock {
            dead = true; if refused { self.refused = true }
        }
        finishAll()
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure:
                let status = (self.task?.response as? HTTPURLResponse)?.statusCode ?? 0
                self.fail(refused: status == 401 || status == 403)
            case .success(let msg):
                var data: Data?
                switch msg {
                case .string(let s): data = s.data(using: .utf8);
                case .data(let d): data = d;
                @unknown default: break
                }
                if let data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { self.handle(json) }
                if !self.isDead { self.receive() }
            }
        }
    }

    private func handle(_ json: [String: Any]) {
        switch json["type"] as? String ?? "" {
        case "ready":
            lock.withLock {
                opened = true; residency = json["residency"] as? String
            }
            wakeReady()
        case "text":
            let piece = (json["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { return }
            onPartial?(flushes.heard(piece))
        case "flushed":
            if let id = json["flush_id"] as? Int { flushes.answer(id) }
        case "error":
            // 1008: policy violation, such as an invalid key.
            fail(refused: (json["code"] as? Int) == 1008)
        case "end_of_stream":
            fail()
        default:
            break  // step (voice activity every 80 ms), end_text
        }
    }

    public func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        fail(refused: closeCode.rawValue == 1008)
    }
}

/// The words Gradium has sent and the flush that waits for the rest of them. A flush that ends without its answer gives
/// nil, not half a sentence, and its words open the next one.
final class FlushQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var words: [String] = []
    private var lastID = 0
    private var waiter: (id: Int, continuation: CheckedContinuation<String?, Never>)?

    /// A flush is about to be sent. One still waiting ends without its text.
    func begin(_ continuation: CheckedContinuation<String?, Never>) -> Int {
        let (id, displaced) = lock.withLock {
            lastID += 1
            defer { waiter = (lastID, continuation) }
            return (lastID, waiter)
        }
        displaced?.continuation.resume(returning: nil)
        return id
    }

    /// Another piece of the transcript: the words since the last answered flush.
    func heard(_ piece: String) -> String {
        lock.withLock {
            words.append(piece)
            return SpokenLanguage.join(words)
        }
    }

    /// The words since the last answered flush.
    var late: String { lock.withLock { SpokenLanguage.join(words) } }

    /// The server has sent all the words of this flush.
    func answer(_ id: Int) {
        let finished: (CheckedContinuation<String?, Never>, String)? = lock.withLock {
            guard let w = waiter, w.id == id else { return nil }
            defer { waiter = nil; words = [] }
            return (w.continuation, SpokenLanguage.join(words))
        }
        finished?.0.resume(returning: finished?.1)
    }

    /// The time is up for this flush only.
    func expire(_ id: Int) { finish { $0 == id } }

    /// The session is over.
    func close() { finish { _ in true } }

    private func finish(_ matches: (Int) -> Bool) {
        let w = lock.withLock {
            guard let w = waiter, matches(w.id) else { return nil as CheckedContinuation<String?, Never>? }
            waiter = nil
            return w.continuation
        }
        w?.resume(returning: nil)
    }
}
