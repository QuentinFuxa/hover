import AppKit
import AVFoundation
import DiveKit

// --e2e CASES.json: end-to-end latency from the end of speech to the first action, paired ablations.
// Each trial replays one recorded request in real time through the ears, and makes two real model
// calls on a fixed screenshot: one started at the pause (speculative) and one at the end of the turn.
// Every condition is read from these measured streams, relative to the end of the audio:
//   full       speculation + streamed execution: the speculative call's first tool call, gated by
//              the end of the turn; if the final words differ, the call started at the turn.
//   no-spec    the call started at the end of the turn, first tool call (streamed execution).
//   no-stream  speculation, but acting only once the answer is complete.
//   single     no speculation, no streamed execution, the screenshot encoded after the turn.

final class E2ECall: @unchecked Sendable {
    var start = 0.0, firstByte: Double?, first: Double?, done: Double?, name = "", args: [String: Any] = [:], error: String?
    var net: HoloClient.NetMetrics?
}

/// Network metrics come back by tag: one tag per call.
final class E2ENet: @unchecked Sendable {
    static let shared = E2ENet()
    private let lock = NSLock()
    private var calls: [String: E2ECall] = [:]
    func register(_ tag: String, _ call: E2ECall) { lock.withLock { calls[tag] = call } }
    func record(_ m: HoloClient.NetMetrics) { lock.withLock { calls[m.tag]?.net = m } }
}

final class E2ETrial {
    var pause: Double?, pauseText = "", turn: Double?, turnText = "", dropped = false, partial = ""
    var spec: (E2ECall, Task<Void, Never>)?
    var specCount = 0
    var replacement = false
    var turnCall: (E2ECall, Task<Void, Never>)?
    var encode = 0.0
}

func e2eClock() -> Double { ProcessInfo.processInfo.systemUptime }

func e2eJPEG(_ image: CGImage, maxWidth: Int = 1280) -> Data {
    let scale = min(1, Double(maxWidth) / Double(image.width))
    let w = Int(Double(image.width) * scale), h = Int(Double(image.height) * scale)
    let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ScreenCapture.encodeJPEG(ctx.makeImage()!)!
}

func e2eCall(client: HoloClient, model: String, text: String, jpeg: Data, context: String, letFinish: Bool = false) -> (E2ECall, Task<Void, Never>) {
    let call = E2ECall()
    call.start = e2eClock()
    let tag = UUID().uuidString
    E2ENet.shared.register(tag, call)
    let task = Task.detached {
        var options = HoloClient.Options()
        options.model = model
        options.thinking = false
        options.letFinish = letFinish
        options.tag = tag
        let messages: [Message] = [
            .system(Agent.systemPrompt()), .user("The user says: \(text)"), Agent.observation(jpeg, context: context),
        ]
        do {
            for try await event in client.stream(messages: messages, tools: HoloTools.schemas, options: options) {
                switch event {
                case .firstByte:
                    if call.firstByte == nil { call.firstByte = e2eClock() }
                case .toolCall(let c):
                    if call.first == nil { call.first = e2eClock(); call.name = c.name; call.args = c.args }
                case .done:
                    call.done = e2eClock()
                default: break
                }
            }
        } catch { call.error = "\(error)" }
        if call.done == nil { call.done = e2eClock() }
    }
    return (call, task)
}

func e2eSameAction(_ a: E2ECall, _ b: E2ECall) -> Bool {
    guard a.name == b.name else { return false }
    func num(_ v: Any?) -> Double? { (v as? Double) ?? (v as? Int).map(Double.init) ?? (v as? String).flatMap(Double.init) }
    if let ax = num(a.args["x"]), let ay = num(a.args["y"]), let bx = num(b.args["x"]), let by = num(b.args["y"]) {
        return hypot(ax - bx, ay - by) <= 30
    }
    if let at = a.args["text"] as? String, let bt = b.args["text"] as? String {
        let n: (String) -> String = { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        return n(at) == n(bt)
    }
    return true
}

func e2eStats(_ values: [Double]) -> [String: Double] {
    let v = values.sorted()
    guard !v.isEmpty else { return [:] }
    func q(_ p: Double, _ s: [Double]) -> Double {
        let k = Double(s.count - 1) * p, f = Int(k), c = min(f + 1, s.count - 1)
        return s[f] + (s[c] - s[f]) * (k - Double(f))
    }
    var medians: [Double] = []
    var rng = SystemRandomNumberGenerator()
    for _ in 0..<2000 {
        let sample = (0..<v.count).map { _ in v[Int.random(in: 0..<v.count, using: &rng)] }.sorted()
        medians.append(q(0.5, sample))
    }
    medians.sort()
    return [
        "n": Double(v.count), "p10": q(0.1, v), "p50": q(0.5, v), "p90": q(0.9, v),
        "mean": v.reduce(0, +) / Double(v.count), "ci_lo": q(0.025, medians), "ci_hi": q(0.975, medians),
    ]
}

func runE2E(_ casesPath: String, option: (String) -> String?) async throws {
    guard let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) else {
        print("No key"); exit(1)
    }
    let cases = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: casesPath))) as! [[String: Any]]
    let base = URL(fileURLWithPath: casesPath).deletingLastPathComponent()
    let model = option("model") ?? "holo4-27b"
    let runs = Int(option("runs") ?? "1") ?? 1
    let gap = Double(option("gap") ?? "4.5") ?? 4.5
    let label = option("label") ?? "run"
    let mode = option("mode") ?? "paired"
    let client = HoloClient(apiKey: key)
    HoloClient.onMetrics = { E2ENet.shared.record($0) }
    await client.warmUp(connections: Int(option("warm") ?? "2") ?? 2)
    // A speculation is kept when the final words are the same (politeness aside).
    func keep(_ spoken: String, _ final: String) -> Bool { Agent.intentKey(spoken) == Agent.intentKey(final) }
    // Where the pause comes from: the ears' own pause event (the app's path), or a fixed 150 ms after the audio.
    let earsPause = option("pause-source") == "ears"
    let specModes: Set<String> = ["spec", "specnc", "speclf"]
    // A fresh recognizer for every trial: late results of one utterance must not leak into the next.
    func freshEars() async throws -> Ears {
        let ears = Ears()
        try await ears.start(locale: Locale(identifier: option("locale") ?? "en-US"))
        ears.isCommand = { InstantCommand.parse($0, lenient: false) != nil || LocalIntent.isStop($0) }
        if FinalWords.available {
            for _ in 0..<80 where !ears.finalWordsReady { try await Task.sleep(nanoseconds: 250_000_000) }
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        return ears
    }
    let probe = try await freshEars()
    print(
        "model \(model) · engine \(Preferences.speechEngine ?? "default") · final words \(probe.finalWordsReady) · scribe \(ScribeLink.enabled) · \(cases.count) cases × \(runs)"
    )
    probe.stop()
    var rows: [[String: Any]] = []
    for run in 1...runs {
        for (i, c) in cases.enumerated() {
            let image = NSImage(contentsOf: base.appendingPathComponent(c["image"] as! String))!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            let live = e2eJPEG(image)  // the live stream's frame, already in memory
            let context = c["context"] as? String ?? ""
            let file = try AVAudioFile(forReading: base.appendingPathComponent(c["audio"] as! String))
            let format = file.processingFormat
            let trial = E2ETrial()
            let ears = try await freshEars()
            ears.onPartial = { text in if trial.turn == nil { trial.partial = text } }
            // A pause: start (or restart, at most twice, as the app does) a speculative call on the words so far.
            // "spec" cancels a dropped call; "speclf" cancels it with letFinish (the app's way: the response runs
            // to its end); "specnc" never touches it.
            let pauseLetFinish = mode == "speclf" || mode == "specnc" || mode == "paired"
            func firePause(_ text: String) {
                guard trial.turn == nil, mode != "nospec" else { return }
                if trial.pause == nil { trial.pause = e2eClock() }
                guard text.split(separator: " ").count >= 2, LocalIntent.match(text) == nil, !LocalIntent.isStop(text) else { return }
                if let (_, st) = trial.spec {
                    if keep(trial.pauseText, text) { return }
                    guard trial.specCount < 2 else { return }
                    if mode == "spec" || mode == "speclf" { st.cancel() }
                }
                trial.pauseText = text; trial.specCount += 1
                trial.spec = e2eCall(client: client, model: model, text: text, jpeg: live, context: context, letFinish: pauseLetFinish)
            }
            if earsPause { ears.onStable = { text in firePause(text) } }
            ears.onTurn = { text in
                guard trial.turn == nil else { return }
                trial.turn = e2eClock(); trial.turnText = text
                if specModes.contains(mode), let (sc, st) = trial.spec {
                    if keep(trial.pauseText, text) {
                        trial.turnCall = (sc, st)  // kept: the speculative call is the only call
                        return
                    }
                    if mode == "spec" || mode == "speclf" { st.cancel() }
                    trial.replacement = true
                }
                trial.turnCall = e2eCall(
                    client: client, model: model, text: text, jpeg: live, context: context,
                    letFinish: mode == "speclf")
                let e0 = e2eClock(); _ = e2eJPEG(image); trial.encode = e2eClock() - e0
            }
            ears.onSpeechDropped = { trial.dropped = true }
            let chunk: AVAudioFrameCount = 1600
            while file.framePosition < file.length {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
                try file.read(into: buffer, frameCount: chunk)
                ears.feed(buffer)
                try await Task.sleep(nanoseconds: UInt64(Double(buffer.frameLength) / format.sampleRate * 1e9))
            }
            let end = e2eClock()
            let pauseDelay = Double(option("pause") ?? "0.15") ?? 0.15
            for _ in 0..<160 where trial.turn == nil {
                // The pause detector: a short silence after the last voiced audio, with the words so far.
                if !earsPause, trial.pause == nil, e2eClock() - end >= pauseDelay { firePause(trial.partial) }
                let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
                silence.frameLength = chunk
                ears.feed(silence)
                try await Task.sleep(nanoseconds: UInt64(Double(chunk) / format.sampleRate * 1e9))
            }
            guard let turn = trial.turn, let (ns, nsTask) = trial.turnCall else {
                print(String(format: "%@ %2d.%d no turn (dropped %@)", label, i, run, trial.dropped ? "yes" : "no"))
                rows.append(["case": i, "run": run, "turn": NSNull()])
                ears.stop()
                try await Task.sleep(nanoseconds: UInt64(gap * 1e9)); continue
            }
            ears.stop()
            await nsTask.value
            if let (_, specTask) = trial.spec { await specTask.value }
            try await Task.sleep(nanoseconds: 250_000_000)  // network metrics arrive just after the stream ends
            guard let nsFirst = ns.first, let nsDone = ns.done else {
                print(String(format: "%@ %2d.%d no tool call: %@", label, i, run, ns.error ?? "?")); continue
            }
            let accepted: Bool = trial.spec.map { _ in keep(trial.pauseText, trial.turnText) } ?? false
            let acceptedWords: Bool = trial.spec.map { _ in Agent.intentKey(trial.pauseText) == Agent.intentKey(trial.turnText) } ?? false
            var full = nsFirst - end, noStream = nsDone - end
            var agree: Any = NSNull()
            if specModes.contains(mode) {
                // One call: the speculative one when kept, gated by the turn; else the call at the turn.
                full = max(turn, nsFirst) - end; noStream = max(turn, nsDone) - end
            } else if let (sc, _) = trial.spec, sc.first != nil {
                // Paired: both calls ran to the end, so the speculative action is known even when its words were dropped.
                if accepted, let sf = sc.first, let sd = sc.done { full = max(turn, sf) - end; noStream = max(turn, sd) - end }
                agree = e2eSameAction(sc, ns)
            }
            let single = nsDone + trial.encode - end
            let row: [String: Any] = [
                "case": i, "run": run, "request": c["request"] as? String ?? "", "heard": trial.turnText,
                "pause": trial.pause.map { $0 - end } ?? NSNull(), "turn": turn - end, "pause_text": trial.pauseText,
                "spec_fired": trial.spec != nil, "accepted": accepted, "accepted_words": acceptedWords, "agree": agree,
                "spec_count": trial.specCount, "replacement": trial.replacement,
                "spec_start": trial.spec.map { $0.0.start - end } ?? NSNull(),
                "spec_first": trial.spec?.0.first.map { $0 - end } ?? NSNull(),
                "turn_call_start": ns.start - end,
                "ttfb": ns.firstByte.map { $0 - ns.start } ?? NSNull(),
                "net_reused": ns.net?.reused ?? NSNull(), "net_proto": ns.net?.proto ?? NSNull(),
                "net_ttfb": ns.net?.ttfbMs.map { $0 / 1000 } ?? NSNull(), "net_connect": ns.net?.connectMs.map { $0 / 1000 } ?? NSNull(),
                "net_build": ns.net?.buildMs.map { $0 / 1000 } ?? NSNull(), "net_queue": ns.net?.queueMs.map { $0 / 1000 } ?? NSNull(),
                "net_upload": ns.net?.uploadMs.map { $0 / 1000 } ?? NSNull(),
                "m1": nsFirst - ns.start, "m": nsDone - ns.start, "encode": trial.encode,
                "full": full, "no_spec": nsFirst - end, "no_stream": noStream, "single": single,
                "action": ns.name, "spec_action": trial.spec?.0.name ?? NSNull(), "spec_args": (trial.spec?.0.args ?? [:]).mapValues { "\($0)" }, "mode": mode,
                "args": ns.args.mapValues { "\($0)" }, "spec_error": trial.spec?.0.error ?? NSNull(), "error": ns.error ?? NSNull(),
            ]
            rows.append(row)
            print(
                String(
                    format: "%@ %2d.%d turn %+.2f · full %.2f · no-spec %.2f · no-stream %.2f · single %.2f · spec %@ · %@",
                    label, i, run, turn - end, full, nsFirst - end, noStream, single,
                    trial.spec == nil ? "-" : (accepted ? "kept" : "dropped"), trial.turnText))
            try await Task.sleep(nanoseconds: UInt64(gap * 1e9))
        }
    }
    var summary: [String: Any] = ["label": label, "model": model, "rows": rows]
    let ok = rows.filter { $0["full"] != nil }
    for k in ["turn", "pause", "full", "no_spec", "no_stream", "single", "m1", "m", "encode"] {
        let s = e2eStats(ok.compactMap { $0[k] as? Double })
        summary[k] = s
        if let p50 = s["p50"] {
            print(
                String(
                    format: "%-10@ n=%2.0f  p50 %.3f  [%.3f, %.3f]  p10 %.3f  p90 %.3f", k as NSString, s["n"]!, p50, s["ci_lo"]!, s["ci_hi"]!, s["p10"]!,
                    s["p90"]!))
        }
    }
    let diffs = ok.compactMap { r -> Double? in
        guard let a = r["single"] as? Double, let b = r["full"] as? Double else { return nil }; return a - b
    }
    summary["single_minus_full"] = e2eStats(diffs)
    let fired = ok.filter { $0["spec_fired"] as? Bool == true }
    let kept = fired.filter { $0["accepted"] as? Bool == true }
    let agreed = kept.filter { $0["agree"] as? Bool == true }
    summary["spec"] = ["fired": fired.count, "kept": kept.count, "agree": agreed.count, "trials": ok.count, "no_turn": rows.count - ok.count]
    print("speculation: fired \(fired.count)/\(ok.count), kept \(kept.count), same action \(agreed.count)/\(kept.count)")
    if let out = option("out") {
        try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted]).write(to: URL(fileURLWithPath: out))
    }
}
