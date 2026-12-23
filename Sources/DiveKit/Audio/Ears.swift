import AVFoundation

/// The "ears": listens while the agent acts, so the user can talk at any moment.
///
/// `VoiceGate` decides from the microphone when the user speaks (a voice near the user's own
/// loudness, held long enough: no key clicks, coughs or far colleagues). Speech that starts
/// calls `onSpeechStart` at once (the agent pauses its actions: barge-in). While it lasts, the
/// audio streams to Gradium or ElevenLabs Scribe, or Parakeet reads it on this Mac (`FinalWords` has the last word). The turn ends after
/// a silence that adapts to the words: short for a one-word command, longer after "and", "the",
/// "to"… or when the request sounds unfinished (`SmartTurn`, without Scribe), shorter when it sounds
/// finished. The end of a turn is
/// soft: the agent takes it back if the user goes on before it acts (`isSpeaking`). An utterance
/// that is not the user's ends in `onSpeechDropped` and nothing is sent.
public final class Ears: @unchecked Sendable {
    public enum EarsError: Error, CustomStringConvertible {
        case noVoice, localVoice, language
        public var description: String {
            switch self {
            case .noVoice: return "To talk to Hover, download the voice model or connect ElevenLabs in Settings › Vault"
            case .localVoice: return "The voice model on this Mac did not start. Remove it and download it again in Settings › Vault"
            case .language:
                return "The voice model on this Mac does not know the language you chose. Connect ElevenLabs in Settings › Vault, or change Spoken Input"
            }
        }
    }

    /// Something can turn speech into text: a connected service, or a model on this Mac.
    public static var available: Bool { ScribeLink.enabled || FinalWords.available }

    /// The words of the current utterance so far, on the main queue.
    public var onPartial: ((String) -> Void)?
    /// A short pause: the words so far (speculation point), on the main queue.
    public var onStable: ((String) -> Void)?
    /// End of the user's turn, on the main queue.
    public var onTurn: ((String) -> Void)?
    /// The user started speaking (main queue): the agent holds its next action.
    public var onSpeechStart: (() -> Void)?
    /// What began as speech was not the user's turn (noise, too short, too far, nothing said).
    public var onSpeechDropped: (() -> Void)?
    /// The user spoke and nothing could transcribe it: the cloud engine did not answer and this Mac has no voice model (main queue).
    public var onUnanswered: (() -> Void)?
    /// The service had lost the end of an utterance and got its recording again: how long that took (ms), and whether it
    /// answered (main queue).
    public var onAskedAgain: ((Int, Bool) -> Void)?
    /// Smart Turn's probability that the request is finished, at a pause (main queue).
    public var onTurnJudged: ((Float) -> Void)?
    /// The microphone in use: the user's learned loudness is kept per microphone.
    public var microphone = "default" { didSet { lock.withLock { gate.userLevel = Self.storedLevel(microphone) } } }
    /// Silence that ends a sentence (s); a one-word command ends after `quickSilence`, a sentence
    /// that stops on "and", "the", "to"… waits `continuationSilence`.
    public var sentenceSilence: TimeInterval = Preferences.silenceMs.map { $0 / 1000 } ?? 0.55
    public var continuationSilence: TimeInterval = 1.1

    /// The user's English voice: a reply in another language gets a voice of its own (`SpokenLanguage.voice`).
    public private(set) var locale = Ears.preferredLocale()

    /// Reads the utterance under way again and again with Parakeet, for its live words.
    private var live: Task<Void, Never>?
    /// Between `start` and `stop`.
    private var listening = false
    private var timer: DispatchSourceTimer?
    /// When `tick` last looked after the service's connection.
    private var linkedAt: TimeInterval = 0

    private let lock = NSLock()
    private var localText = ""  // Parakeet's words of the current utterance so far
    private var localBytes = 0  // how much of `utterance` they cover
    private var heardVoice = false  // voice since the last turn
    private var voiceStart: Date?
    /// The current utterance as 16 kHz mono PCM16 (for the final words), with a short pre-roll.
    private var utterance = Data()
    private var preroll = Data()
    private var pcmConverter: AVAudioConverter?
    private let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    public var quickSilence: TimeInterval = 0.3
    /// A pause this long hands the words so far to `onStable`, so the model call can start before the
    /// turn ends (its actions stay held until the turn really ends).
    public var pauseSilence: TimeInterval = Preferences.pauseMs.map { $0 / 1000 } ?? 0.15
    private var pauseAnnounced: Double = -1
    /// Time between two readings of the utterance under way (each takes about 40 ms).
    static let liveInterval: TimeInterval = 0.15
    /// Whether the final words come from `FinalWords` yet (the model takes a moment to load).
    public var finalWordsReady: Bool { FinalWords.ready }
    /// Silero VAD, once loaded: the gate then takes its word for what is speech.
    private var silero: SileroVAD?
    public var sileroReady: Bool { lock.withLock { silero != nil } }
    /// Smart Turn is loaded: pauses are judged by how the request sounds.
    private var smartTurn = false
    public var smartTurnReady: Bool { lock.withLock { smartTurn } }
    /// Silence before Smart Turn judges the words so far (it expects a short one after them).
    public var judgeSilence: TimeInterval = 0.2
    /// Silence that ends a sentence Smart Turn heard as finished. Measured on 80 human clips of the
    /// Smart Turn test set with the agent's soft end: 7 cut against 13 today, 0.16 s sooner (median).
    public var finishedSilence: TimeInterval = 0.35
    /// The pause Smart Turn last judged (`VoiceGate.lastVoiced`), and its probability that the request is finished.
    private var judgedAt = -1.0
    private var finishedProbability: Float?
    /// Push to talk: while held, no automatic end of turn; the release ends it.
    private var holding = false
    /// Hands-free: turns end by themselves on silence. Off: only push to talk produces turns.
    public var handsFree = Preferences.handsFree ?? true
    /// Explicit speech hints. The bench can override them for a single recording.
    public var context = Vocabulary.terms().joined(separator: ", ")

    private var gate = VoiceGate()
    private var scribe: CloudSpeechSession?
    private var scribeText = ""
    /// Committed pieces of the current utterance (Scribe), the one in flight, and what they said.
    private var segments: [String] = []
    private var probing = false
    private var probedAt = -1.0
    private var trailing = false
    /// The last probe got no answer: what was said since the last piece is still to be asked for.
    private var unheard = false
    private var utteranceID = 0
    private var order = SpeechOrder()
    /// The utterance (`SpeechOrder.started`) of a push to talk that was released, while its words are still awaited.
    private var awaitedHold: Int?
    /// Silence after which Scribe is asked for the words so far (to tell an end from a hesitation);
    /// after a word or two, a shorter one, so a command ("left", "stop") goes out at once.
    public var probeSilence: TimeInterval = 0.4
    public var quickProbe: TimeInterval = 0.22
    /// Whether words are a complete command on their own (directions, keys, stop).
    public var isCommand: ((String) -> Bool)?

    public init() {
        gate.userLevel = Self.storedLevel(microphone)
    }

    static func storedLevel(_ mic: String) -> Float? {
        Preferences.voiceLevel(mic).map { Float($0) }
    }

    /// Keep a regional English voice. Ignore legacy language settings on upgrades.
    static func englishLocale(_ candidate: Locale) -> Locale {
        candidate.language.languageCode?.identifier == "en" ? candidate : Locale(identifier: "en-US")
    }

    public static func preferredLocale() -> Locale {
        englishLocale(Locale(identifier: Preferences.speechLocale))
    }

    public func start(locale requested: Locale = Ears.preferredLocale()) async throws {
        locale = Self.englishLocale(requested)
        guard Self.available else { throw Parakeet.installed ? EarsError.language : EarsError.noVoice }
        if ScribeLink.enabled {
            // The service hears everything; the model on this Mac, if there is one, takes over when it does not answer.
            Task { _ = await FinalWords.start() }
        } else {
            guard await FinalWords.start() else { throw EarsError.localVoice }
            // Whisper on a pod has the final words only: Parakeet still gives the live ones.
            if WhisperGPU.remote != nil { Task { _ = await Parakeet.shared.start() } }
        }
        listening = true
        if SileroVAD.available {
            Task { [weak self] in
                let vad = SileroVAD()
                guard let self else { return }
                self.lock.withLock { self.silero = vad }
            }
        }
        if SmartTurn.available {
            Task { [weak self] in
                let ok = await SmartTurn.shared.start()
                guard let self else { return }
                self.lock.withLock { self.smartTurn = ok }
            }
        }
        if ScribeLink.enabled { ScribeLink.shared.prepare() }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.05, repeating: 0.025)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    public func stop() {
        timer?.cancel(); timer = nil
        listening = false
        live?.cancel(); live = nil
        lock.withLock {
            scribe?.close(); scribe = nil
            localText = ""; localBytes = 0; heardVoice = false
        }
    }

    /// Microphone buffers in their native format (audio thread).
    public func feed(_ buffer: AVAudioPCMBuffer) {
        guard listening else { return }
        let pcm = pcm16(buffer)
        if let ch = buffer.floatChannelData?[0] {
            let samples = UnsafeBufferPointer(start: ch, count: Int(buffer.frameLength))
            let vad = lock.withLock { silero }
            let heard = pcm.flatMap { vad?.feed($0) } ?? []
            lock.lock()
            if vad == nil || pcm == nil { gate.speech = nil }
            // Silero answers every 32 ms: the gate takes each answer from the sample that completed it.
            var event = VoiceGate.Event.none
            var fed = 0
            for (after, probability) in heard {
                let cut = max(fed, Int(after * Double(samples.count)))
                if gate.feed(UnsafeBufferPointer(rebasing: samples[fed..<cut]), rate: buffer.format.sampleRate) == .start { event = .start }
                gate.speech = probability
                fed = cut
            }
            if gate.feed(UnsafeBufferPointer(rebasing: samples[fed...]), rate: buffer.format.sampleRate) == .start { event = .start }
            var startedScribe: CloudSpeechSession?
            if event == .start, !holding, !heardVoice {
                heardVoice = true; voiceStart = Date()
                utterance = preroll
                scribeText = ""; segments = []; probing = false; probedAt = -1; trailing = false; unheard = false
                judgedAt = -1; finishedProbability = nil
                utteranceID += 1
                order.start()
                hearLocally(utteranceID)
            }
            // The service's session, now or as soon as it is connected: it gets the utterance from its start.
            if heardVoice, scribe == nil, ScribeLink.enabled, let s = ScribeLink.shared.takeOnceOpen() {
                scribe = s; startedScribe = s
                listen(to: s)
            }
            let pre = utterance
            lock.unlock()
            if let startedScribe { startedScribe.send(pre) }
            if event == .start, !holding { DispatchQueue.main.async { [weak self] in self?.onSpeechStart?() } }
        }
        if let pcm { record(pcm) }
    }

    /// Scribe's live words become the utterance's (they win over Parakeet's).
    private func listen(to s: CloudSpeechSession) {
        s.onPartial = { [weak self] text in
            guard let self else { return }
            self.lock.withLock { self.scribeText = text }
            DispatchQueue.main.async { self.onPartial?(text) }
        }
    }

    /// Takes the sensitivity and the learned voice level from the preferences again.
    public func retune() {
        lock.withLock {
            gate.settings = .of(.current)
            gate.userLevel = Self.storedLevel(microphone)
        }
    }

    /// Forget the words heard so far (the agent's own voice, a cancelled turn, a new turn).
    public func reset() {
        lock.lock()
        // The service's session holds the forgotten audio: the next utterance needs another one.
        let forgotten = scribe
        scribe = nil; scribeText = ""; segments = []; probing = false
        utteranceID += 1
        localText = ""; localBytes = 0; heardVoice = false
        voiceStart = nil; utterance = Data()
        gate.reset()
        lock.unlock()
        forgotten?.close()
        pauseAnnounced = -1
    }

    /// Parakeet's live words, for an utterance no service hears. It has no streaming mode: it reads the whole utterance
    /// again each time, off the audio thread, until the utterance ends or a service takes it.
    private func hearLocally(_ id: Int) {
        live?.cancel()
        guard SpokenLanguage.chosen.map(SpokenLanguage.onThisMac) ?? true else { return }
        live = Task.detached(priority: .userInitiated) { [weak self] in
            var read = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.liveInterval * 1e9))
                guard let audio = self?.unheardUtterance(id) else { return }
                // Nothing new to read, or the model is still loading.
                guard audio.count - read >= 3_200, let text = Parakeet.shared.transcribe(pcm: audio) else { continue }
                read = audio.count
                self?.handle(text, bytes: read, id)
            }
        }
    }

    /// The audio of utterance `id` while it lasts and no service hears it.
    private func unheardUtterance(_ id: Int) -> Data? {
        lock.withLock { utteranceID == id && heardVoice && scribe == nil ? utterance : nil }
    }

    private func handle(_ text: String, bytes: Int, _ id: Int) {
        let text = Self.liveWords(text)
        let isNew: Bool = lock.withLock {
            // Late words of an utterance that ended never open the next one.
            guard utteranceID == id, heardVoice, scribeText.isEmpty else { return false }
            localBytes = bytes
            defer { localText = text }
            return localText != text
        }
        guard isNew else { return }
        DispatchQueue.main.async { [weak self] in self?.onPartial?(text) }
    }

    /// Parakeet closes whatever it hears with a period, even half a sentence: the period of live words says nothing.
    static func liveWords(_ text: String) -> String {
        text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) : text
    }

    /// Push to talk pressed: forget what came before, listen until `holdEnd`.
    public func holdBegin() {
        reset()
        var held: CloudSpeechSession?
        let pre: Data = lock.withLock {
            holding = true; heardVoice = true; voiceStart = Date(); utterance = preroll
            utteranceID += 1
            order.start()
            scribe?.close(); scribe = nil; scribeText = ""
            if ScribeLink.enabled, let s = ScribeLink.shared.takeOnceOpen() {
                scribe = s; held = s
                listen(to: s)
            }
            hearLocally(utteranceID)
            return utterance
        }
        held?.send(pre)
    }

    public var isHolding: Bool { lock.withLock { holding } }

    /// Push to talk is held, or its words have not been handed out yet.
    public var awaitsHold: Bool { lock.withLock { holding || awaitedHold != nil } }

    /// A hands-free utterance is under way (the user spoke again since the last turn ended).
    public var isSpeaking: Bool { lock.withLock { heardVoice && !holding } }

    /// Push to talk cancelled (a tap): nothing is handed out.
    public func cancelHold() {
        lock.withLock {
            holding = false
            scribe?.close(); scribe = nil
        }
        reset()
    }

    /// Push to talk released: the turn ends now. The service has the last word; without one, or when it does not
    /// answer, `FinalWords` reads up to 30 s of speech, and the live words are the fallback.
    public func holdEnd() {
        let (audio, live, span, held, spoken): (Data, String, TimeInterval, CloudSpeechSession?, Int) = lock.withLock {
            defer { holding = false; scribe = nil }
            return (utterance, localText, voiceStart.map { Date().timeIntervalSince($0) } ?? 0, scribe, order.started)
        }
        reset()
        guard span >= 0.15 else { held?.close(); return }
        lock.withLock { awaitedHold = spoken }
        let prompt = (context.isEmpty ? "" : context + ". ") + Self.commandHints
        Task { [weak self] in
            let answer = await held?.commit()
            var text = answer ?? ""
            if text.isEmpty, span <= 30 { text = await FinalWords.transcribe(pcm: audio, prompt: prompt) }
            var lost = answer == nil
            if text.isEmpty, lost, span <= 30, let again = await self?.askAgain(audio) { text = again; lost = false }
            if text.isEmpty { text = live }
            let words = text, failed = lost
            DispatchQueue.main.async {
                guard let self else { return }
                if words.isEmpty {
                    if failed, self.isLatest(spoken) { self.reportUnanswered() }
                } else {
                    self.handOut(words, spoken)
                }
                self.lock.withLock { if self.awaitedHold == spoken { self.awaitedHold = nil } }
            }
        }
    }

    /// No other utterance has begun since: what depends on the user's silence can happen.
    private func isLatest(_ spoken: Int) -> Bool { lock.withLock { order.started == spoken } }

    /// Gives the words of utterance `spoken` to the agent, unless those of a later one went first: they can be late when
    /// the service was asked again, and "send it" must not run after "stop" (main queue).
    private func handOut(_ text: String, _ spoken: Int) {
        guard lock.withLock({ order.handOut(spoken) }) else { return }
        onPartial?(text); onTurn?(text)
    }

    /// The service's words for a recording it did not hear to the end, when nothing on this Mac can read it.
    private func askAgain(_ audio: Data) async -> String? {
        guard listening, Self.unanswered(cloud: ScribeLink.enabled, local: FinalWords.ready) else { return nil }
        let start = ProcessInfo.processInfo.systemUptime
        let text = await ScribeLink.shared.transcribe(audio)
        let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        DispatchQueue.main.async { [weak self] in self?.onAskedAgain?(ms, text != nil) }
        return text
    }

    private func reportUnanswered() {
        guard Self.unanswered(cloud: ScribeLink.enabled, local: FinalWords.ready) else { return }
        DispatchQueue.main.async { [weak self] in self?.onUnanswered?() }
    }

    /// Whether an utterance without words is the engine's failure rather than silence: a cloud engine alone, with nothing
    /// on this Mac to say otherwise.
    static func unanswered(cloud: Bool, local: Bool) -> Bool { cloud && !local }

    private func tick() {
        // On the Mac's clock: the gate's follows the audio, in steps that can skip any given value.
        let clock = ProcessInfo.processInfo.systemUptime
        if clock - linkedAt >= 1 {
            linkedAt = clock
            if ScribeLink.enabled { ScribeLink.shared.prepare() }
        }
        if lock.withLock({ holding }) || !handsFree { return }
        lock.lock()
        let speaking = gate.speaking && heardVoice
        let now = gate.now
        let quiet = now - gate.lastVoiced
        let span = gate.lastVoiced - gate.startedAt
        let lastVoiced = gate.lastVoiced
        let words = scribeText.isEmpty ? localText : scribeText
        // Parakeet's words count at a pause once they cover the speech before it.
        let caughtUp = !scribeText.isEmpty || Double(utterance.count - localBytes) <= quiet * 32_000
        let stream = scribe, isProbing = probing, probed = probedAt, trails = trailing, id = utteranceID
        let judges = smartTurn, judged = judgedAt == lastVoiced, judgement = judged ? finishedProbability : nil
        lock.unlock()
        guard speaking else { return }
        if span > 25 { return endUtterance(id) }
        // A short pause, once per pause: the words so far, for a speculative call.
        if quiet >= pauseSilence, lastVoiced != pauseAnnounced, !words.isEmpty, caughtUp {
            pauseAnnounced = lastVoiced
            DispatchQueue.main.async { [weak self] in self?.onStable?(words) }
        }
        let short = span < 0.7
        guard let stream else {
            // No Scribe: the silence decides. Smart Turn hears each pause of a sentence once; its
            // answer comes well before the shortest silence that could end the turn.
            if judges, !short, !judged, quiet >= judgeSilence { judge(lastVoiced, id) }
            if quiet >= endSilence(span: span, words: words, finished: judgement) { endUtterance(id) }
            return
        }
        // After a short silence, ask Scribe for the words so far. A command or a finished sentence
        // ends the turn at once; a sentence that trails off ("open Slack and…") or a lone word that
        // may go on ("wait,") waits for more.
        if !isProbing, probed != lastVoiced, quiet >= (short ? quickProbe : probeSilence) {
            lock.withLock {
                probing = true; probedAt = lastVoiced
            }
            Task { [weak self] in
                let answer = await stream.commitSegment()
                let text = answer ?? ""
                guard let self else { return }
                let (resumed, current): (Bool, Bool) = self.lock.withLock {
                    guard self.utteranceID == id else { return (true, false) }
                    self.probing = false
                    self.unheard = answer == nil
                    if !text.isEmpty { self.segments.append(text) }
                    self.trailing = text.isEmpty || Self.continues(text)
                    // Speech went on meanwhile: not the end.
                    let resumed = self.gate.lastVoiced > lastVoiced
                    return (resumed, true)
                }
                guard current, !resumed, !text.isEmpty else { return }
                let all = self.lock.withLock { Self.stitch(self.segments) }
                let finished = (self.isCommand?(all) ?? false) || (!short && !Self.continues(text))
                guard finished else { return }
                DispatchQueue.main.async { self.endUtterance(id) }
            }
            return
        }
        if !isProbing, probed == lastVoiced, quiet >= (trails ? continuationSilence : sentenceSilence + 0.3) { endUtterance(id) }
    }

    /// How long a silence ends this utterance, given Smart Turn's probability that it is finished (nil: not judged).
    /// Words that call for more ("and", "the", "uh") outweigh a voice that sounds finished.
    func endSilence(span: Double, words: String, finished: Float? = nil) -> Double {
        if span < 0.7 { return quickSilence }
        let sounds = finished.map { $0 > SmartTurn.threshold }
        if sounds == false || Self.continues(words) { return continuationSilence }
        return sounds == true ? min(finishedSilence, sentenceSilence) : sentenceSilence
    }

    /// Asks Smart Turn whether the words up to this pause sound finished.
    private func judge(_ pause: Double, _ id: Int) {
        let audio: Data = lock.withLock {
            judgedAt = pause; finishedProbability = nil; return utterance
        }
        Task { [weak self] in
            guard let self, let probability = SmartTurn.shared.finished(pcm: audio) else { return }
            self.lock.withLock {
                if self.utteranceID == id, self.judgedAt == pause { self.finishedProbability = probability }
            }
            DispatchQueue.main.async { self.onTurnJudged?(probability) }
        }
    }

    /// The words stop on one that needs more ("open Slack and", "click the", "send it to").
    static func continues(_ words: String) -> Bool {
        let words = words.trimmingCharacters(in: .whitespaces)
        // A filler at the end ("…a message like, uh.") means more is coming, whatever the punctuation.
        let lastBare = words.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
        if ["uh", "um", "uhm", "er", "erm", "hmm", "like", "euh", "heu", "äh", "ähm", "ehm"].contains(lastBare) { return true }
        // Scribe marks a sentence that trails off with "…".
        // Scribe marks a cut word with "-" ("Cl-"): the user was still talking.
        if ["...", "…", ",", "-", "—", "、", "،"].contains(where: words.hasSuffix) { return true }
        guard let end = words.last, !".?!。？！؟।".contains(end) else { return false }
        return SpokenLanguage.leftOpen(words)
    }

    /// The utterance is over: the user's turn, or nothing.
    private func endUtterance(_ id: Int? = nil) {
        lock.lock()
        if let id, id != utteranceID || !heardVoice { lock.unlock(); return }
        let accepted = gate.accepts()
        let level = gate.level, voiced = gate.voiced
        let audio = utterance, live = localText
        let stream = scribe; scribe = nil
        let done = segments
        // Nothing was said after the last committed piece: the pieces are the whole turn.
        let complete = !done.isEmpty && probedAt == gate.lastVoiced && !probing && !unheard
        utteranceID += 1
        let spoken = order.started
        lock.unlock()
        reset()
        let prompt = (context.isEmpty ? "" : context + ". ") + Self.commandHints
        Task { [weak self] in
            guard let self else { return }
            guard accepted else {
                stream?.close()
                DispatchQueue.main.async { self.onSpeechDropped?() }
                return
            }
            var pieces = done
            var endMissing = false
            if let stream {
                if complete {
                    // A word can still come after the answer to the last commit.
                    if !stream.late.isEmpty { pieces.append(stream.late) }
                    stream.close()
                } else if let rest = await stream.commit() {
                    if !rest.isEmpty { pieces.append(rest) }
                } else {
                    endMissing = true
                }
            }
            let cloud = Self.stitch(pieces)
            // Without its end, the cloud's text could be a different request: the Mac's own words for the whole turn come first.
            var text = endMissing ? "" : cloud
            if text.isEmpty { text = await FinalWords.transcribe(pcm: audio, prompt: prompt) }
            var lost = stream == nil || endMissing
            if text.isEmpty, lost, let again = await self.askAgain(audio) { text = again; lost = false }
            if text.isEmpty { text = live }
            if text.isEmpty { text = cloud }
            let failed = text.isEmpty && lost
            text = Self.finalTranscript(text, voiced: voiced)
            guard !text.isEmpty else {
                DispatchQueue.main.async {
                    // The user is speaking again: that utterance holds the actions, and says how it ends.
                    guard self.isLatest(spoken) else { return }
                    if failed { self.reportUnanswered() }
                    self.onSpeechDropped?()
                }
                return
            }
            let mic = self.microphone
            let learned: Float? = self.lock.withLock { self.gate.learnLevel(level) }
            if let learned { Preferences.setVoiceLevel(Double(learned), for: mic) }
            let words = text
            DispatchQueue.main.async { self.handOut(words, spoken) }
        }
    }

    /// Joins committed pieces: "Open Slack and..." + "Send a pull request." → one sentence.
    static func stitch(_ pieces: [String]) -> String {
        var out = ""
        for piece in pieces {
            var p = piece.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { continue }
            if out.hasSuffix("...") || out.hasSuffix("…") {
                out = String(out.dropLast(out.hasSuffix("...") ? 3 : 1))
                if let f = p.first, f.isUppercase, !(p.split(separator: " ").first.map { $0.count > 1 && $0.allSatisfy(\.isUppercase) } ?? false) {
                    p = f.lowercased() + p.dropFirst()
                }
            }
            out = SpokenLanguage.join([out, p])
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Keep the recognizer's spelling independent of earlier tasks and screen contents.
    static func finalTranscript(_ text: String, voiced: Double) -> String {
        dropInvented(Vocabulary.fixSpoken(text), voiced: voiced)
    }

    /// What recognizers write on noise ("Thank you.", "you") when there was little voice.
    static func dropInvented(_ text: String, voiced: Double) -> String {
        let key = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        let inventions: Set<String> = [
            "you", "thank you", "thanks", "thank you very much", "bye", "thanks for watching", "uh", "um", "hmm", "mm",
            "merci", "merci beaucoup", "euh", "heu", "merci d'avoir regardé cette vidéo", "danke", "vielen dank", "gracias", "grazie", "obrigado",
            "ご視聴ありがとうございました", "시청해주셔서 감사합니다", "شكرا", "धन्यवाद",
        ]
        _ = voiced
        if inventions.contains(key) { return "" }  // never a request on its own
        return text
    }

    /// The microphone audio as 16 kHz PCM16.
    private func pcm16(_ buffer: AVAudioPCMBuffer) -> Data? {
        if pcmConverter == nil || pcmConverter?.inputFormat != buffer.format {
            pcmConverter = AVAudioConverter(from: buffer.format, to: pcmFormat)
        }
        guard let conv = pcmConverter,
            let out = AVAudioPCMBuffer(
                pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate) + 64)
        else { return nil }
        var consumed = false
        var error: NSError?
        conv.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true; status.pointee = .haveData; return buffer
        }
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return nil }
        return Data(bytes: samples, count: Int(out.frameLength) * 2)
    }

    /// Keeps the audio: the utterance once voice began, otherwise a 0.7 s pre-roll so the first
    /// syllable is not cut.
    private func record(_ chunk: Data) {
        lock.lock()
        let stream = heardVoice ? scribe : nil
        if heardVoice {
            if utterance.count < 16_000 * 2 * 30 { utterance.append(chunk) }  // at most 30 s
        }
        preroll.append(chunk)
        if preroll.count > 22_400 { preroll.removeFirst(preroll.count - 22_400) }  // 0.7 s
        lock.unlock()
        stream?.send(chunk)
    }

    /// Words Whisper should expect: the instant commands.
    static var commandHints: String {
        let english = "up, down, left, right, enter, space, escape, again, stop"
        let french = "haut, bas, gauche, droite, entrée, espace, échap, encore, arrête, annule"
        switch SpokenLanguage.chosen {
        case nil: return english + ", " + french
        case "fr": return french + ", stop"
        default: return english
        }
    }
}

/// The utterances in the order they were begun, and which had their words handed out.
struct SpeechOrder {
    private(set) var started = 0
    private var handedOut = 0

    mutating func start() { started += 1 }

    /// Whether the words of `utterance` still count: false once a later one has been handed out.
    mutating func handOut(_ utterance: Int) -> Bool {
        guard utterance > handedOut else { return false }
        handedOut = utterance
        return true
    }
}
