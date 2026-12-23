import CoreML
import Foundation

/// Silero VAD: how likely the microphone holds speech, for each 32 ms of audio. `VoiceGate` takes
/// its answer in place of its own loudness and crest test, so music, typing or a fan at the user's
/// level is not a voice, and a softer word still is.
///
/// Requires explicit opt-in and a local model. `scripts/silero-vad.py` converts the published
/// weights to `~/.cache/silero-vad/SileroVAD.mlmodelc`. Voice never leaves the Mac.
public final class SileroVAD: @unchecked Sendable {
    public static var enabled: Bool { Preferences.sileroVAD }

    public static func model() -> URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/silero-vad/SileroVAD.mlmodelc")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public static var available: Bool { enabled && model() != nil }

    /// At or over this probability a window starts or counts as speech; down to `lingering` it only
    /// prolongs speech that has begun (the values huggingface/speech-to-speech runs Silero with).
    static let speech: Float = 0.6
    static let lingering: Float = 0.45
    /// The model hears 512 new samples at 16 kHz after the last 64 of the window before.
    static let window = 512, context = 64, hidden = 128

    private let network: MLModel
    private let audio: MLMultiArray
    /// What the model keeps of the audio so far. Never cleared while listening: from a blank
    /// memory it takes music for speech several times more often.
    private var memory: MLMultiArray
    /// The context, then the samples of the window being filled.
    private var samples: [Float]

    /// Loads the model; nil when it is not installed or does not answer.
    public init?() {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        guard let url = Self.model(), let network = try? MLModel(contentsOf: url, configuration: configuration),
            let audio = try? MLMultiArray(shape: [1, NSNumber(value: Self.context + Self.window)], dataType: .float32),
            let memory = try? MLMultiArray(shape: [2, 1, NSNumber(value: Self.hidden)], dataType: .float32)
        else { return nil }
        self.network = network; self.audio = audio; self.memory = memory
        samples = [Float](repeating: 0, count: Self.context)
        samples.reserveCapacity(Self.context + Self.window)
        clear()
        guard hear() != nil else { return nil }
        clear()
    }

    private func clear() {
        memory.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in buffer.update(repeating: 0) }
    }

    /// Takes 16 kHz mono PCM16 as it comes (one caller at a time). Returns the speech probability
    /// of each window these samples complete, with the share of them it took to complete it.
    /// A failed window returns nil so the gate falls back to energy instead of repeating an old verdict.
    public func feed(_ pcm: Data) -> [(after: Double, probability: Float?)] {
        var heard: [(after: Double, probability: Float?)] = []
        pcm.withUnsafeBytes { raw in
            let input = raw.bindMemory(to: Int16.self)
            var taken = 0
            while taken < input.count {
                let take = min(input.count - taken, Self.context + Self.window - samples.count)
                for i in taken..<(taken + take) { samples.append(Float(input[i]) / 32768) }
                taken += take
                guard samples.count == Self.context + Self.window else { break }
                let probability = hear()
                if probability == nil { clear() }
                heard.append((Double(taken) / Double(input.count), probability))
                samples.removeFirst(Self.window)
            }
        }
        return heard
    }

    /// One window through the model.
    private func hear() -> Float? {
        audio.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            for i in buffer.indices { buffer[i] = i < samples.count ? samples[i] : 0 }
        }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: ["audio": audio, "memory": memory]),
            let output = try? network.prediction(from: input),
            let probability = output.featureValue(for: "probability")?.multiArrayValue, probability.count > 0,
            let remembered = output.featureValue(for: "remembered")?.multiArrayValue
        else { return nil }
        let value = probability[0].floatValue
        guard (0...1).contains(value) else { return nil }
        memory = remembered
        return value
    }
}
