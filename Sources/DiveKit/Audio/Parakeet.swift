import CoreML
import Foundation

/// Parakeet TDT 0.6b v3 (NVIDIA, CC BY 4.0): speech to text on this Mac, with no account. It gives the live words of an
/// utterance (`Ears.hearLocally`) and its final ones, with punctuation and capitals, in about 40 ms for a
/// sentence. The model hears 25 European languages and picks one by itself; only word pieces the
/// speech language is written with are taken, so a lone word is not heard as Russian or Greek.
///
/// `ParakeetDownload` installs FluidInference's Core ML conversion under
/// `~/.cache/parakeet`: the mel spectrogram, the encoder, the prediction network and the joint
/// network that ranks the tokens and says how many frames to skip. Voice never leaves the Mac.
public final class Parakeet: @unchecked Sendable {
    public static let shared = Parakeet()

    static let parts = ["Preprocessor", "Encoder", "Decoder", "JointDecisionv3"]
    static let vocabulary = "parakeet_vocab.json"

    static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/parakeet")

    static func home() -> URL? {
        let files = parts.map { $0 + ".mlmodelc" } + [vocabulary]
        return files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) } ? directory : nil
    }

    public static var installed: Bool { home() != nil }

    /// The models take 15 s at 16 kHz.
    static let window = 240_000
    /// Tokens the joint network may emit on one frame before the decoder moves on (NeMo's limit).
    static let tokensPerFrame = 10

    private struct Network {
        let preprocessor, encoder, decoder, joint: MLModel
        /// Word pieces by token; the token after the last one is the blank.
        let pieces: [String]
    }

    private let lock = NSLock()
    private var network: Network?
    private var starting: Task<Bool, Never>?
    /// One reading at a time: the live words and the final ones share the models.
    private let reading = NSLock()

    /// Loaded, and the models answer.
    public var ready: Bool { lock.withLock { network != nil } }

    /// Deletes the models from this Mac.
    public func remove() throws {
        lock.withLock {
            network = nil; starting = nil
        }
        guard FileManager.default.fileExists(atPath: Self.directory.path) else { return }
        try FileManager.default.removeItem(at: Self.directory)
    }

    /// Loads the models (once). Returns whether they answer.
    public func start() async -> Bool {
        let task: Task<Bool, Never> = lock.withLock {
            if let starting { return starting }
            let task = Task<Bool, Never> { [weak self] in
                guard let self, let network = Self.load(), self.transcribe(pcm: Data(count: 32_000), with: network) != nil else { return false }
                self.lock.withLock { self.network = network }
                return true
            }
            starting = task
            return task
        }
        let ok = await task.value
        if !ok { lock.withLock { starting = nil } }
        return ok
    }

    private static func load() -> Network? {
        guard let home = home() else { return nil }
        func model(_ name: String) -> MLModel? {
            try? MLModel(contentsOf: home.appendingPathComponent(name + ".mlmodelc"), configuration: MLModelConfiguration())
        }
        guard let data = try? Data(contentsOf: home.appendingPathComponent(vocabulary)),
            let table = try? JSONDecoder().decode([String: String].self, from: data), !table.isEmpty,
            let preprocessor = model(parts[0]), let encoder = model(parts[1]),
            let decoder = model(parts[2]), let joint = model(parts[3])
        else { return nil }
        return Network(
            preprocessor: preprocessor, encoder: encoder, decoder: decoder, joint: joint, pieces: (0..<table.count).map { table[String($0)] ?? "" })
    }

    /// 16 kHz mono 16-bit PCM → text; nil when the models are not loaded or do not answer.
    public func transcribe(pcm: Data) -> String? {
        guard let network = lock.withLock({ network }) else { return nil }
        return transcribe(pcm: pcm, with: network)
    }

    private func transcribe(pcm: Data, with network: Network) -> String? {
        reading.lock()
        defer { reading.unlock() }
        let samples: [Float] = pcm.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32_768 } }
        let alphabet = allowed(network.pieces)
        var tokens: [Int] = []
        for part in Self.windows(samples) {
            guard let heard = try? Self.tokens(samples[part], network, alphabet) else { return nil }
            tokens += heard
        }
        return Self.text(tokens, network.pieces)
    }

    /// The pieces the model may write, for the language expected now (one reading at a time).
    private var writable: (language: String?, pieces: [Bool])?
    private func allowed(_ pieces: [String]) -> [Bool] {
        let language = SpokenLanguage.chosen
        if let writable, writable.language == language, writable.pieces.count == pieces.count { return writable.pieces }
        let letters = SpokenLanguage.alphabet(for: language)
        let made = pieces.map { Self.written($0, letters) }
        writable = (language, made)
        return made
    }

    static func written(_ piece: String, _ letters: CharacterSet) -> Bool {
        piece.precomposedStringWithCanonicalMapping.unicodeScalars.allSatisfy { $0.isASCII || letters.contains($0) }
    }

    /// Audio longer than the models' window, cut where it is quietest in the last 3 s of each window
    /// (between two words rather than through one).
    static func windows(_ samples: [Float]) -> [Range<Int>] {
        var out: [Range<Int>] = [], start = 0
        let frame = 1600
        while samples.count - start > window {
            var cut = start + window, quietest = Float.infinity
            for at in stride(from: start + window - 48_000, through: start + window - frame, by: frame / 2) {
                let energy = samples[at..<at + frame].reduce(0) { $0 + $1 * $1 }
                if energy < quietest { quietest = energy; cut = at + frame / 2 }
            }
            out.append(start..<cut)
            start = cut
        }
        out.append(start..<samples.count)
        return out
    }

    /// Greedy token-and-duration decoding of one window: on each frame the joint network ranks its best
    /// tokens (the blank among them) and says how many frames to skip; the first one the speech language
    /// is written with is taken, and a token moves the prediction network forward.
    private static func tokens(_ samples: ArraySlice<Float>, _ network: Network, _ alphabet: [Bool]) throws -> [Int] {
        let audio = try MLMultiArray(shape: [1, NSNumber(value: window)], dataType: .float32)
        audio.withUnsafeMutableBufferPointer(ofType: Float32.self) { out, _ in
            out.initialize(repeating: 0)
            for (i, sample) in samples.enumerated() { out[i] = sample }
        }
        let mel = try network.preprocessor.prediction(
            from: MLDictionaryFeatureProvider(dictionary: [
                "audio_signal": audio, "audio_length": try scalar(samples.count, shape: [1]),
            ]))
        guard let spectrum = mel.featureValue(for: "mel"), let spectrumLength = mel.featureValue(for: "mel_length") else { throw Failure.output }
        let encoded = try network.encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["mel": spectrum, "mel_length": spectrumLength]))
        guard let frames = encoded.featureValue(for: "encoder")?.multiArrayValue, frames.dataType == .float32, frames.shape.count == 3,
            let length = encoded.featureValue(for: "encoder_length")?.multiArrayValue, length.count > 0
        else { throw Failure.output }
        let size = frames.shape[1].intValue, count = min(length[0].intValue, frames.shape[2].intValue)
        let across = frames.strides[1].intValue, along = frames.strides[2].intValue
        let frame = try MLMultiArray(shape: [1, NSNumber(value: size), 1], dataType: .float32)

        let blank = network.pieces.count
        var state = try (h: zeros([2, 1, 640]), c: zeros([2, 1, 640]))
        func predict(_ token: Int) throws -> MLFeatureValue {
            let out = try network.decoder.prediction(
                from: MLDictionaryFeatureProvider(dictionary: [
                    "targets": try scalar(token, shape: [1, 1]), "target_length": try scalar(1, shape: [1]), "h_in": state.h, "c_in": state.c,
                ]))
            guard let prediction = out.featureValue(for: "decoder"), let h = out.featureValue(for: "h_out")?.multiArrayValue,
                let c = out.featureValue(for: "c_out")?.multiArrayValue
            else { throw Failure.output }
            state = (h, c)
            return prediction
        }
        var prediction = try predict(blank)
        var tokens: [Int] = [], at = 0, onFrame = 0
        while at < count {
            frames.withUnsafeBufferPointer(ofType: Float32.self) { source in
                frame.withUnsafeMutableBufferPointer(ofType: Float32.self) { out, _ in
                    for i in 0..<size { out[i] = source[i * across + at * along] }
                }
            }
            let decision = try network.joint.prediction(
                from: MLDictionaryFeatureProvider(dictionary: [
                    "encoder_step": frame, "decoder_step": prediction,
                ]))
            guard let ranked = decision.featureValue(for: "top_k_ids")?.multiArrayValue,
                let scores = decision.featureValue(for: "top_k_logits")?.multiArrayValue, scores.count == ranked.count,
                let duration = decision.featureValue(for: "duration")?.multiArrayValue, duration.count > 0
            else { throw Failure.output }
            var token = blank, best = -Float.infinity
            for k in 0..<ranked.count {
                let candidate = ranked[k].intValue, score = scores[k].floatValue
                guard score > best, candidate == blank || (alphabet.indices.contains(candidate) && alphabet[candidate]) else { continue }
                token = candidate; best = score
            }
            var skip = duration[0].intValue
            if token != blank {
                tokens.append(token)
                prediction = try predict(token)
                onFrame += 1
            }
            // A blank, or too many tokens on one frame, always moves on.
            if skip == 0, token == blank || onFrame >= tokensPerFrame { skip = 1 }
            if skip > 0 { onFrame = 0 }
            at += skip
        }
        return tokens
    }

    /// Word pieces joined (a space starts a word); markers such as `<unk>` are not words.
    static func text(_ tokens: [Int], _ pieces: [String]) -> String {
        tokens.compactMap { token -> String? in
            guard pieces.indices.contains(token) else { return nil }
            let piece = pieces[token]
            return piece.hasPrefix("<") && piece.hasSuffix(">") && piece.count > 2 ? nil : piece
        }.joined().trimmingCharacters(in: .whitespaces)
    }

    private enum Failure: Error { case output }

    private static func scalar(_ value: Int, shape: [NSNumber]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape, dataType: .int32)
        array[0] = NSNumber(value: value)
        return array
    }

    private static func zeros(_ shape: [NSNumber]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape, dataType: .float32)
        array.withUnsafeMutableBufferPointer(ofType: Float32.self) { out, _ in out.initialize(repeating: 0) }
        return array
    }
}
