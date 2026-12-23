import AVFoundation
import AppKit
import DiveKit

/// --languages CASES.json: the first call for typed requests in several languages, with the tools and notes the app gives them.
/// Each case: lang, text, image, context, tools (any of them is right), box (where a click must land, 0-1000), says (words the
/// answer must hold), reply (its language, when it is not `lang`), session (cases with the same one follow each other in a conversation).
@MainActor func runLanguages(_ path: String, option: (String) -> String?) async throws {
    struct Case: Codable {
        var lang: String, text: String, image: String, context: String, tools: [String]
        var box: [Double]?, says: [String]?, reply: String?, session: String?
    }
    let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    let base = URL(fileURLWithPath: path).deletingLastPathComponent()
    guard let key = Credentials.holoKey() else { print("No Holo key"); exit(1) }
    let client = HoloClient(apiKey: key), gap = Double(option("gap") ?? "8") ?? 8
    await client.warmUp()
    var options = HoloClient.Options()
    options.model = option("model") ?? "holo4-27b"
    var history: [Message] = [], session: String?
    var actions: [String: (right: Int, of: Int)] = [:], replies: [String: (right: Int, of: Int)] = [:]
    for (i, c) in cases.enumerated() {
        if i > 0 { try await Task.sleep(nanoseconds: UInt64(gap * 1e9)) }
        let image = NSImage(contentsOf: base.appendingPathComponent(c.image))!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        if c.session == nil || c.session != session { history = [.system(Agent.systemPrompt())] }
        session = c.session
        let notes = Agent.hints(for: c.text)
        history.append(.user("The user says: \(c.text)" + (notes.isEmpty ? "" : "\n(Notes: " + notes.joined(separator: " ") + ")")))
        let seen = Agent.observation(e2eJPEG(image), context: c.context)
        var call: HoloClient.ToolCall?, content = "", failure: String?
        for attempt in 1...3 where call == nil && content.isEmpty {
            if attempt > 1 { try await Task.sleep(nanoseconds: 20_000_000_000) }
            do {
                for try await event in client.stream(messages: history + [seen], tools: HoloTools.schemas(for: c.text), options: options) {
                    switch event {
                    case .toolCall(let made): if call == nil { call = made }
                    case .content(let text): content += text
                    default: break
                    }
                }
                failure = nil
            } catch { failure = "\(error)" }
        }
        let said = call.flatMap { HoloTools.translate(name: $0.name, args: $0.args).answer } ?? (call == nil ? content : nil)
        history.append(call.map { .assistant("", calls: [$0]) } ?? .assistant(content))
        if let call { history.append(.tool(call.id, "✓")) }
        func number(_ name: String) -> Double? { (call?.args[name] as? NSNumber)?.doubleValue }
        var right = c.tools.contains(call?.name ?? "answer")
        if right, call?.name == "click", let box = c.box, let x = number("x"), let y = number("y") {
            right = (box[0]...box[2]).contains(x) && (box[1]...box[3]).contains(y)
        }
        if right, let said, let words = c.says { right = words.contains { said.localizedCaseInsensitiveContains($0) } }
        actions[c.lang, default: (0, 0)].of += 1
        if right { actions[c.lang]!.right += 1 }
        var note = ""
        if let said {
            let language = SpokenLanguage.of(said), wanted = c.reply ?? c.lang
            replies[c.lang, default: (0, 0)].of += 1
            if language == wanted { replies[c.lang]!.right += 1 } else { note = " · in \(language ?? "?"), not \(wanted)" }
        }
        let did = failure ?? said.map { "answer: " + $0 } ?? "\(call?.name ?? "nothing") \(call?.arguments ?? "")"
        let shown = did.replacingOccurrences(of: "\n", with: " ").prefix(220)
        print("\(right && note.isEmpty ? "✓" : "✗") \(c.lang)\(c.session.map { " [" + $0 + "]" } ?? "")  \(c.text)  →  \(shown)\(note)")
    }
    for (code, _) in SpokenLanguage.all {
        guard let a = actions[code] else { continue }
        print("\(code): right \(a.right)/\(a.of) · replies in the right language " + (replies[code].map { "\($0.right)/\($0.of)" } ?? "none asked"))
    }
    print("model \(options.model) at \(HoloModels.profile(options.model).baseURL.absoluteString)")
}

/// --hear CLIPS.json: recordings one after the other through one pair of ears, as in a conversation, with no language set.
/// Each clip: lang, text, audio. The time runs from the last sound of the clip to the final words, the pause that ends a turn
/// included. Without `-speechEngine`, the engine is the one Hover picks by itself. Word accuracy is 1 - (words wrong, missing or added) / (words said); characters for Japanese.
@MainActor func runHear(_ path: String, option: (String) -> String?) async throws {
    struct Clip: Codable { var lang: String; var text: String; var audio: String }
    let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    let base = URL(fileURLWithPath: path).deletingLastPathComponent()
    let ears = Ears()
    try await ears.start()
    ears.isCommand = { InstantCommand.parse($0, lenient: false) != nil || LocalIntent.isStop($0) }
    for _ in 0..<240 where FinalWords.available && !ears.finalWordsReady { try await Task.sleep(nanoseconds: 250_000_000) }
    print(
        "engine \(CloudSpeech.engine) · voice model on this Mac \(ears.finalWordsReady ? "ready" : "not ready") · language \(SpokenLanguage.chosen ?? "automatic")"
    )
    var heard: String?, dropped = false
    var turnAt = 0.0, seconds = 0.0, times: [String: [Double]] = [:]
    ears.onTurn = { words in
        heard = (heard.map { $0 + " " } ?? "") + words
        turnAt = e2eClock()
    }
    ears.onSpeechDropped = { dropped = true }
    var errors: [String: (wrong: Int, of: Int, exact: Int, clips: Int)] = [:]
    for clip in clips {
        heard = nil; dropped = false
        let file = try AVAudioFile(forReading: base.appendingPathComponent(clip.audio)), format = file.processingFormat
        let chunk = AVAudioFrameCount(format.sampleRate / 10)
        func feed(_ buffer: AVAudioPCMBuffer) async throws {
            ears.feed(buffer)
            try await Task.sleep(nanoseconds: UInt64(Double(buffer.frameLength) / format.sampleRate * 1e9))
        }
        var lastSound = e2eClock()
        while file.framePosition < file.length {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
            try file.read(into: buffer, frameCount: chunk)
            let samples = UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: Int(buffer.frameLength))
            let last = samples.lastIndex { abs($0) > 0.01 }
            if let last { lastSound = e2eClock() + Double(last) / format.sampleRate }
            try await feed(buffer)
        }
        seconds += Double(file.length) / format.sampleRate
        for i in 0..<60 where i < 12 || heard == nil && !dropped {
            let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
            silence.frameLength = chunk
            try await feed(silence)
        }
        let want = heardUnits(clip.text, clip.lang), got = heardUnits(heard ?? "", clip.lang), wrong = distance(want, got)
        var sum = errors[clip.lang] ?? (0, 0, 0, 0)
        sum.wrong += wrong; sum.of += want.count; sum.clips += 1
        if wrong == 0 { sum.exact += 1 }
        errors[clip.lang] = sum
        if heard != nil { times[clip.lang, default: []].append(turnAt - lastSound) }
        print("\(wrong == 0 ? "✓" : "✗") \(clip.lang)  \(clip.text)" + (wrong == 0 ? "" : "  →  \(heard ?? (dropped ? "(dropped)" : "(nothing)"))"))
    }
    ears.stop()
    for (code, _) in SpokenLanguage.all {
        guard let e = errors[code] else { continue }
        let accuracy = max(0, 100 * (1 - Double(e.wrong) / Double(e.of)))
        let t = (times[code] ?? []).sorted()
        print(
            String(
                format: "%@: word accuracy %.0f%% (%d words) · clips exact %d/%d · final words after %.2f s (median), %.2f s (slowest)", code, accuracy, e.of,
                e.exact, e.clips, t.isEmpty ? 0 : t[t.count / 2], t.last ?? 0))
    }
    print(String(format: "%.1f minutes of recordings", seconds / 60))
}

private func heardUnits(_ text: String, _ language: String) -> [String] {
    let plain = text.lowercased().folding(options: [.widthInsensitive], locale: nil)
    if language == "ja" { return plain.filter { $0.isLetter || $0.isNumber }.map(String.init) }
    return plain.split { !$0.isLetter && !$0.isNumber }.map(String.init)
}

private func distance(_ a: [String], _ b: [String]) -> Int {
    var row = Array(0...b.count)
    for (i, x) in a.enumerated() {
        var last = row[0]
        row[0] = i + 1
        for (j, y) in b.enumerated() {
            let kept = row[j + 1]
            row[j + 1] = min(row[j + 1] + 1, row[j] + 1, last + (x == y ? 0 : 1))
            last = kept
        }
    }
    return row[b.count]
}
