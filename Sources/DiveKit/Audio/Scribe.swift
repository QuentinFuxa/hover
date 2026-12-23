import Foundation

/// ElevenLabs Scribe realtime (speech to text over a WebSocket): the user's words arrive while
/// they speak, and the final text about 130 ms after the end of the turn. Only audio the voice
/// gate has taken for the user's own speech is sent.
public final class ScribeSession: NSObject, CloudSpeechSession, @unchecked Sendable, URLSessionWebSocketDelegate {
    /// Live words of the current utterance (any queue).
    public var onPartial: ((String) -> Void)?

    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private let lock = NSLock()
    private var opened = false
    private var dead = false
    private let commits = CommitQueue()
    public let createdAt = Date()

    public var isOpen: Bool { lock.withLock { opened && !dead } }
    public var isDead: Bool { lock.withLock { dead } }

    enum Auth { case key(String), token(String) }

    static func request(auth: Auth, rate: Int = 16_000, terms: [String] = Vocabulary.terms()) -> URLRequest {
        var c = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
        c.queryItems =
            [
                .init(name: "model_id", value: Preferences.scribeModel),
                .init(name: "audio_format", value: "pcm_\(rate)"),
                .init(name: "commit_strategy", value: "manual"),
            ] + terms.map { .init(name: "keyterms", value: $0) }
        // Without a language, Scribe tells it from the audio.
        if let language = SpokenLanguage.chosen { c.queryItems?.append(.init(name: "language_code", value: language)) }
        if case .token(let token) = auth { c.queryItems?.append(.init(name: "token", value: token)) }
        var request = URLRequest(url: c.url!)
        if case .key(let key) = auth { request.setValue(key, forHTTPHeaderField: "xi-api-key") }
        return request
    }

    init(auth: Auth) {
        super.init()
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        self.session = session
        let task = session.webSocketTask(with: Self.request(auth: auth))
        self.task = task
        task.resume()
        receive()
    }

    /// 16 kHz mono PCM16, in order.
    public func send(_ pcm: Data) {
        guard !pcm.isEmpty, !isDead else { return }
        message(["message_type": "input_audio_chunk", "audio_base_64": pcm.base64EncodedString(), "commit": false, "sample_rate": 16_000])
    }

    /// Final text of the audio sent since the last commit (the session stays open for more).
    public func commitSegment(timeout: TimeInterval = 1.2) async -> String? {
        guard !isDead else { return nil }
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            let id = commits.begin(c)
            message(["message_type": "input_audio_chunk", "audio_base_64": "", "commit": true, "sample_rate": 16_000])
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [commits] in commits.expire(id) }
            if isDead { commits.close() }
        }
    }

    /// Ends the utterance: the final text of what is left, then the session closes.
    public func commit(timeout: TimeInterval = 1.5) async -> String? {
        let text = await commitSegment(timeout: timeout)
        close()
        return text
    }

    public func close() {
        lock.withLock { dead = true }
        task?.cancel(with: .normalClosure, reason: nil)
        session?.finishTasksAndInvalidate()
        commits.close()
    }

    private func message(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let text = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(text)) { [weak self] error in if error != nil { self?.fail() } }
    }

    private func fail() {
        lock.withLock { dead = true }
        commits.close()
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure: self.fail()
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
        let type = json["message_type"] as? String ?? ""
        let text = (json["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case "session_started": lock.withLock { opened = true }
        case "partial_transcript": if !text.isEmpty { onPartial?(text) }
        case "committed_transcript", "committed_transcript_with_timestamps": commits.answer(text)
        case "insufficient_audio_activity": commits.answer("")
        case "commit_throttled": commits.answer(nil)
        default: if type.contains("error") || type.contains("Error") { fail() }
        }
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    public func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        fail()
    }
}

/// Matches Scribe's answers to the commits that asked for them. The answers carry no ID but come in the order of the
/// commits, so one that arrives after its commit expired is recognised, and its words open the next answer.
final class CommitQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var lastID = 0
    /// Commits the server has not answered yet, oldest first.
    private var unanswered: [Int] = []
    private var waiter: (id: Int, continuation: CheckedContinuation<String?, Never>)?
    private var late = ""

    /// A commit is about to be sent. A commit still waiting ends without its text, which is kept for this one.
    func begin(_ continuation: CheckedContinuation<String?, Never>) -> Int {
        let (id, displaced) = lock.withLock {
            lastID += 1
            unanswered.append(lastID)
            defer { waiter = (lastID, continuation) }
            return (lastID, waiter)
        }
        displaced?.continuation.resume(returning: nil)
        return id
    }

    /// The server's answer to the oldest commit; nil when it refused it.
    func answer(_ text: String?) {
        let finished: (CheckedContinuation<String?, Never>, String?)? = lock.withLock {
            guard !unanswered.isEmpty else { return nil }
            let id = unanswered.removeFirst()
            guard let w = waiter, w.id == id else {
                late = Ears.stitch([late, text ?? ""])
                return nil
            }
            waiter = nil
            guard let text else { return (w.continuation, nil) }
            defer { late = "" }
            return (w.continuation, Ears.stitch([late, text]))
        }
        finished?.0.resume(returning: finished?.1)
    }

    /// The time is up for this commit only.
    func expire(_ id: Int) {
        finish { $0 == id }
    }

    /// The session is over: nothing more will be answered.
    func close() {
        finish { _ in true }
    }

    private func finish(_ matches: (Int) -> Bool) {
        let w = lock.withLock {
            guard let w = waiter, matches(w.id) else { return nil as CheckedContinuation<String?, Never>? }
            waiter = nil
            return w.continuation
        }
        w?.resume(returning: nil)
    }
}

/// Keeps one cloud speech session (Gradium or ElevenLabs Scribe, see `CloudSpeech.engine`) connected ahead
/// of time, so speech never waits for a handshake (~150 ms). A session serves one utterance; the next one is
/// opened at once. ElevenLabs closes a session that gets no audio for 15 s: its replacement is connected before
/// that, and the old one stays until the new one is open.
public final class ScribeLink: @unchecked Sendable {
    public static let shared = ScribeLink()
    private let lock = NSLock()
    private let connect: @Sendable () async -> CloudSpeechSession?
    private let renewAge: @Sendable () -> TimeInterval
    private let now: @Sendable () -> Date
    /// The session for the next utterance.
    private var spare: CloudSpeechSession?
    /// Its replacement, until it is open.
    private var next: CloudSpeechSession?
    private weak var active: CloudSpeechSession?
    private var preparing: Task<Void, Never>?
    private var retryAfter = Date.distantPast
    private var refusals = 0
    /// The spare has lasted long enough to show that the service takes the key.
    private var proven = false

    init(
        connect: @escaping @Sendable () async -> CloudSpeechSession? = ScribeLink.connect,
        renewAge: @escaping @Sendable () -> TimeInterval = { ScribeLink.renewAge(engine: CloudSpeech.engine) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.connect = connect; self.renewAge = renewAge; self.now = now
    }

    /// Seconds before connecting again after this many refusals in a row.
    static func pause(after refusals: Int) -> TimeInterval { min(60, pow(2, Double(refusals))) }

    /// Age at which an unused session is replaced. A signed-in ElevenLabs session takes up to 4 s to get.
    static func renewAge(engine: String) -> TimeInterval { engine == "elevenlabs" ? 9 : 240 }

    public static var enabled: Bool {
        CloudSpeech.available
    }

    @Sendable private static func connect() async -> CloudSpeechSession? {
        guard CloudSpeech.engine == "elevenlabs", ElevenLabsConnection.connected, ElevenLabsConnection.supported else { return CloudSpeech.session() }
        guard let token = try? await ElevenLabsConnection.token(), CloudSpeech.engine == "elevenlabs", ElevenLabsConnection.connected else { return nil }
        return ScribeSession(auth: .token(token))
    }

    /// Connects the spare session, or its replacement when it is lost or due. Call it when listening starts, then
    /// about every second. It never waits.
    public func prepare() {
        lock.withLock {
            settle()
            guard preparing == nil, next == nil, now() >= retryAfter else { return }
            if let spare, age(spare) < renewAge() { return }
            preparing = Task { [weak self, connect] in
                let session = await connect()
                guard let self else { session?.close(); return }
                self.finishPreparing(session)
            }
        }
    }

    private func finishPreparing(_ session: CloudSpeechSession?) {
        lock.withLock {
            guard !Task.isCancelled else { session?.close(); return }
            preparing = nil
            if let session { next = session } else { refused() }
        }
    }

    private func age(_ s: CloudSpeechSession) -> TimeInterval { now().timeIntervalSince(s.createdAt) }

    private func refused() {
        refusals += 1
        retryAfter = now().addingTimeInterval(Self.pause(after: refusals))
    }

    /// Puts the replacement in place once it is open, and forgets the sessions that are lost. Under the lock.
    private func settle() {
        if let s = next {
            if s.isOpen {
                spare?.close()
                spare = s; next = nil; proven = false
            } else if s.isDead || age(s) > 10 {
                s.close()
                next = nil
                refused()
            }
        }
        guard let s = spare else { return }
        if s.isDead {
            spare = nil
            // Dead as soon as it was opened: the key is refused, or there is no network.
            if age(s) < 5 { refused() }
        } else if age(s) > renewAge() + 6 {
            // After the Mac slept, a connection can look open for a while when it is not.
            s.close()
            spare = nil
        } else if age(s) >= 5, !proven {
            proven = true
            refusals = 0
        }
    }

    /// Whether an utterance that starts now is heard at once.
    var isReady: Bool {
        lock.withLock {
            settle(); return spare?.isOpen == true
        }
    }

    /// The ready session for the utterance that starts now (nil if none is connected yet: one that is connecting goes on).
    func takeOnceOpen() -> CloudSpeechSession? {
        let s: CloudSpeechSession? = lock.withLock {
            settle()
            guard let s = spare, s.isOpen else { return nil }
            spare = nil
            active = s
            return s
        }
        if s != nil { prepare() }
        return s
    }

    /// The words of an utterance that no session heard to its end, from its recording: a new session is connected for
    /// it. Empty when nothing was said, nil when the service does not answer.
    func transcribe(_ pcm: Data, connecting limit: TimeInterval = 5) async -> String? {
        let deadline = ContinuousClock.now.advanced(by: .seconds(limit))
        var attempt = ContinuousClock.now
        while ContinuousClock.now < deadline {
            // The user waits: every second, whatever the pause after earlier refusals.
            if ContinuousClock.now >= attempt {
                attempt = attempt.advanced(by: .seconds(1))
                lock.withLock { retryAfter = .distantPast }
            }
            if let session = takeOnceOpen() {
                // Half a second at a time.
                for start in stride(from: 0, to: pcm.count, by: 16_000) {
                    session.send(pcm.subdata(in: pcm.startIndex + start..<pcm.startIndex + min(start + 16_000, pcm.count)))
                }
                // Sent at once, a long recording takes the service longer.
                return await session.commit(timeout: 3 + Double(pcm.count) / 32_000 / 10)
            }
            prepare()
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return nil }
        }
        return nil
    }

    public func shutdown(closeActive: Bool = false) {
        lock.withLock {
            if closeActive { active?.close(); active = nil }
            preparing?.cancel()
            preparing = nil
            retryAfter = .distantPast; refusals = 0
            spare?.close(); spare = nil
            next?.close(); next = nil
        }
    }
}
