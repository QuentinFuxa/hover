import CoreML
import Foundation

/// Smart Turn v3.2 (pipecat-ai): whether the user sounds finished, judged from the audio of their
/// words so far (intonation and pace, not the text). A request that sounds unfinished waits like
/// one that stops on "and" or "the".
///
/// Requires explicit opt-in and a local model. `scripts/smart-turn.py` converts the published
/// weights to `~/.cache/smart-turn/SmartTurn.mlmodelc`. The model takes the last 8 s at 16 kHz and
/// does Whisper's feature extraction itself. Voice never leaves the Mac.
public final class SmartTurn: @unchecked Sendable {
    public static let shared = SmartTurn()

    public static var enabled: Bool { Preferences.smartTurn }

    public static func model() -> URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/smart-turn/SmartTurn.mlmodelc")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public static var available: Bool { enabled && model() != nil }

    /// At or under this probability of "finished", the request waits for more.
    static let threshold: Float = 0.5
    /// The model's window: 8 s at 16 kHz, the words at its end.
    static let window = 128_000

    private let lock = NSLock()
    private var loaded: MLModel?
    private var starting: Task<Bool, Never>?

    /// Loads the model (once). Returns whether it answers.
    public func start() async -> Bool {
        let task: Task<Bool, Never> = lock.withLock {
            if let starting { return starting }
            let task = Task<Bool, Never> { [weak self] in
                guard let self, let url = Self.model() else { return false }
                let configuration = MLModelConfiguration()
                configuration.computeUnits = .cpuOnly  // about 8 ms a call
                guard let model = try? MLModel(contentsOf: url, configuration: configuration) else { return false }
                self.lock.withLock { self.loaded = model }
                return self.finished(pcm: Data(count: 3200)) != nil
            }
            starting = task
            return task
        }
        let ok = await task.value
        if !ok { lock.withLock { starting = nil } }
        return ok
    }

    /// Probability that the speaker has finished, from the utterance so far (16 kHz mono PCM16).
    public func finished(pcm: Data) -> Float? {
        guard let model = lock.withLock({ loaded }),
            let audio = try? MLMultiArray(shape: [1, NSNumber(value: Self.window)], dataType: .float32)
        else { return nil }
        let count = min(pcm.count / 2, Self.window)
        audio.withUnsafeMutableBufferPointer(ofType: Float32.self) { out, _ in
            out.initialize(repeating: 0)
            pcm.withUnsafeBytes { raw in
                let samples = raw.bindMemory(to: Int16.self)
                let first = samples.count - count, offset = Self.window - count
                for i in 0..<count { out[offset + i] = Float(samples[first + i]) / 32_768 }
            }
        }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: ["audio": MLFeatureValue(multiArray: audio)]),
            let output = try? model.prediction(from: input),
            let probability = output.featureValue(for: "probability")?.multiArrayValue, probability.count > 0
        else { return nil }
        let value = probability[0].floatValue
        return (0...1).contains(value) ? value : nil
    }
}
