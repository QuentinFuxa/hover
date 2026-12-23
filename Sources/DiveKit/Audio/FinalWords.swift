import Foundation

/// The final words of an utterance, once it is over: Parakeet on the Mac, or Whisper on a GPU pod
/// (`speechEngine whisper-gpu`).
public enum FinalWords {
    /// Whether the model knows `language` (nil: automatic). Parakeet writes other words for one it does not know.
    public static func knows(_ language: String?) -> Bool { WhisperGPU.remote != nil || language.map(SpokenLanguage.onThisMac) ?? true }
    private static var usable: Bool { knows(SpokenLanguage.chosen) }

    public static var available: Bool { WhisperGPU.remote != nil || Parakeet.installed && usable }
    /// The model answers: words can come from it now.
    public static var ready: Bool { WhisperGPU.remote != nil || Parakeet.shared.ready && usable }

    /// Loads the model, or waits for the pod. Returns whether it answers.
    public static func start() async -> Bool {
        WhisperGPU.remote != nil ? await WhisperGPU.start() : await Parakeet.shared.start()
    }

    /// 16 kHz mono 16-bit PCM → text, empty when nothing was heard. `prompt` biases Whisper's vocabulary.
    public static func transcribe(pcm: Data, prompt: String) async -> String {
        if WhisperGPU.remote != nil { return (try? await WhisperGPU.transcribe(pcm: pcm, prompt: prompt)) ?? "" }
        guard usable else { return "" }
        return await Task.detached { Parakeet.shared.transcribe(pcm: pcm) ?? "" }.value
    }
}
