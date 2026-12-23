import AVFoundation

/// Microphone capture: native buffers for on-device recognition (`onBuffer`), optional
/// 16 kHz PCM16 chunks (`onMicrophone`), and a 24 kHz PCM16 player.
public final class VoiceIO: @unchecked Sendable {
    public enum VoiceError: Error, CustomStringConvertible {
        case microphoneDenied, echoCancellationUnavailable, engine(String)
        public var description: String {
            switch self {
            case .microphoneDenied: return "Microphone access is off"
            case .echoCancellationUnavailable: return "Echo cancellation unavailable. Check your audio devices."
            case .engine(let m): return "Couldn’t open the microphone: \(m)"
            }
        }
    }

    /// Called on an audio thread with ~100 ms of 16 kHz mono PCM16.
    public var onMicrophone: ((Data) -> Void)?
    /// Input level 0…1, for the UI.
    public var onLevel: ((Float) -> Void)?
    /// Microphone input after echo cancellation, shared by all recognizers.
    public var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    /// The microphone was opened again after it went quiet (another device, sleep); any queue.
    public var onReopened: (() -> Void)?
    /// The microphone went quiet and could not be opened again; any queue. Capture has stopped.
    public var onLost: ((String) -> Void)?
    public private(set) var muted = false
    public private(set) var echoCancellationActive = false

    static func wantsEchoCancellation(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: "voiceProcessing") == nil || defaults.bool(forKey: "voiceProcessing")
    }

    /// Processed and plain input have different levels. A video that the old
    /// path mistook for a command must not calibrate the processed microphone.
    static func calibrationKey(_ microphone: String, processed: Bool) -> String {
        processed ? microphone + ".aec" : microphone
    }

    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    /// Opening, closing and checking the devices happen here, one at a time.
    private let control = DispatchQueue(label: "hover.voiceio", qos: .userInitiated)
    private var health = CaptureHealth(now: 0)
    private var openedMicrophone = ""
    private var watch: DispatchSourceTimer?
    private var observer: NSObjectProtocol?
    private var lastError = "no sound from it"
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    private let micFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?
    private var pending = Data()
    private let lock = NSLock()
    private var scheduled = 0
    private var quietUntil = Date.distantPast
    public private(set) var running = false

    public init() {}

    public static var permission: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "authorized";
        case .denied: return "denied"
        case .restricted: return "restricted";
        default: return "notDetermined"
        }
    }

    /// The microphone in use (its learned voice level is kept apart from the others).
    public static var microphoneID: String {
        AVCaptureDevice.default(for: .audio)?.uniqueID ?? "default"
    }

    public static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    /// Whether the model's voice is still playing.
    public var speaking: Bool { lock.lock(); defer { lock.unlock() }; return scheduled > 0 }

    public func start() async throws {
        guard !running else { return }
        guard await Self.requestAccess() else { throw VoiceError.microphoneDenied }
        try control.sync {
            lock.withLock { health = CaptureHealth(now: Self.now()) }
            try open()
            running = true
            let timer = DispatchSource.makeTimerSource(queue: control)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in self?.checkHealth() }
            timer.resume()
            watch = timer
        }
    }

    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func checkHealth() {
        guard running else { return }
        let intact = engine.isRunning && Self.microphoneID == openedMicrophone
        switch lock.withLock({ health.check(now: Self.now(), intact: intact) }) {
        case .fine: return
        case .reopen:
            close()
            do { try open(); onReopened?() } catch { lastError = "\(error)" }
        case .lost:
            shutDown()
            onLost?("The microphone stopped: \(lastError)")
        }
    }

    /// A fresh engine on the current devices: one that lost its device does not reliably start again.
    private func open() throws {
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        openedMicrophone = Self.microphoneID
        let input = engine.inputNode
        let process = Self.wantsEchoCancellation()
        if process {
            // Configure both sides of VoiceProcessingIO before reading the hardware
            // format. Its reference includes playback from other Mac applications.
            do { try input.setVoiceProcessingEnabled(true) } catch { throw VoiceError.echoCancellationUnavailable }
            input.isVoiceProcessingBypassed = false
            input.isVoiceProcessingAGCEnabled = false
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            guard input.isVoiceProcessingEnabled, !input.isVoiceProcessingBypassed else {
                throw VoiceError.echoCancellationUnavailable
            }
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: outFormat)

        let hw = input.outputFormat(forBus: 0)
        guard hw.sampleRate > 0, hw.channelCount > 0 else { throw VoiceError.engine("no microphone input") }
        // VoiceProcessingIO requires identical client formats in both directions.
        // Keep the 24 kHz player behind the mixer, never on the hardware bus.
        let captureFormat: AVAudioFormat
        if process {
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: hw.sampleRate, channels: 1) else {
                throw VoiceError.echoCancellationUnavailable
            }
            captureFormat = mono
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: mono)
        } else {
            captureFormat = hw
        }
        guard let conv = AVAudioConverter(from: captureFormat, to: micFormat) else {
            throw VoiceError.engine("no microphone input")
        }
        converter = conv
        input.installTap(onBus: 0, bufferSize: 2048, format: captureFormat) { [weak self] buffer, _ in
            self?.noteSound()
            guard let mic = Self.microphoneBuffer(buffer, processed: process) else { return }
            self?.capture(mic)
        }
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw VoiceError.engine(error.localizedDescription)
        }
        echoCancellationActive = input.isVoiceProcessingEnabled && !input.isVoiceProcessingBypassed
        if process && !echoCancellationActive {
            input.removeTap(onBus: 0)
            engine.stop()
            throw VoiceError.echoCancellationUnavailable
        }
        player.play()
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            // Echo cancellation changes the configuration as it starts, and devices change in several steps: look once it settled.
            self?.control.asyncAfter(deadline: .now() + 0.3) { self?.checkHealth() }
        }
    }

    private func noteSound() { lock.withLock { health.heard(at: Self.now()) } }

    public func stop() {
        control.sync {
            guard running else { return }
            shutDown()
        }
    }

    private func shutDown() {
        watch?.cancel(); watch = nil
        running = false
        close()
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        echoCancellationActive = false
        lock.lock(); scheduled = 0; pending.removeAll(); lock.unlock()
    }

    public func setMuted(_ on: Bool) { muted = on }

    /// Keep the gate, speech recognizer and 16 kHz conversion on the same
    /// microphone channel. Never downmix auxiliary channels into a voice turn.
    static func microphoneBuffer(_ buffer: AVAudioPCMBuffer, processed: Bool) -> AVAudioPCMBuffer? {
        guard processed, buffer.format.channelCount > 1 else { return buffer }
        guard let source = buffer.floatChannelData?[0],
            let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
            let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
            let dst = mono.floatChannelData?[0]
        else { return nil }
        mono.frameLength = buffer.frameLength
        let stride = buffer.stride
        for i in 0..<Int(buffer.frameLength) { dst[i] = source[i * stride] }
        return mono
    }

    private func capture(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        if !muted, !speaking { onBuffer?(buffer) }
        if let ch = buffer.floatChannelData?[0] {
            var peak: Float = 0
            for i in stride(from: 0, to: Int(buffer.frameLength), by: 8) { peak = max(peak, abs(ch[i])) }
            onLevel?(min(1, peak * 2))
        }
        guard onMicrophone != nil else { return }
        let ratio = micFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: micFormat, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true; status.pointee = .haveData; return buffer
        }
        guard error == nil, out.frameLength > 0, let samples = out.int16ChannelData?[0] else { return }
        let chunk = Data(bytes: samples, count: Int(out.frameLength) * 2)
        lock.lock()
        // Echo gate: while the model's voice plays (and briefly after), send silence so the
        // model never hears itself through the speakers.
        let echo = scheduled > 0 || Date() < quietUntil
        pending.append(muted || echo ? Data(count: chunk.count) : chunk)
        let ready = pending.count >= 3200 ? pending : nil  // 100 ms
        if ready != nil { pending.removeAll(keepingCapacity: true) }
        lock.unlock()
        if let ready { onMicrophone?(ready) }
    }

    /// Plays model audio (24 kHz mono PCM16).
    public func play(_ pcm: Data) {
        guard running else { return }
        let frames = pcm.count / 2
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        let dst = buffer.floatChannelData![0]
        pcm.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: Int16.self)
            for i in 0..<frames { dst[i] = Float(Int16(littleEndian: src[i])) / 32768 }
        }
        lock.lock(); scheduled += 1; lock.unlock()
        player.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.scheduled = max(0, self.scheduled - 1)
            if self.scheduled == 0 { self.quietUntil = Date().addingTimeInterval(0.4) }
            self.lock.unlock()
        }
        if !player.isPlaying { player.play() }
    }

    /// The user talked over the model: drop what is queued.
    public func flush() {
        guard running else { return }
        player.stop()
        lock.lock(); scheduled = 0; quietUntil = Date().addingTimeInterval(0.4); lock.unlock()
        player.play()
    }
}
