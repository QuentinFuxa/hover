import AppKit
import AVFoundation
import DiveKit

// hover-bench: the app's exact first model call (prompt, tools, observation) on an image,
// timed, without touching the mouse or keyboard.
//
//   hover-bench --image bench/screen.png --task "Turn on dark mode" [--runs 5]
//                  [--model holo4-35b-a3b] [--thinking off|on] [--width 1280] [--target x1,y1,x2,y2] [--gap 2.2]

ToolSandbox.serveIfAsked()

let args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: "--" + name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

// --replay TASK: a step of a recorded task asked again, with the prompt it had and with this build's (Replay.swift).
if let path = option("replay") { try await runReplay(path, option: option); exit(0) }
// --install-voice: download the local voice model
// --ears FILE: feed a recording to the speech pipeline in real time, as if from the microphone,
// and time the speculation point and the end of turn against the end of the speech.
// --e2e CASES.json: spoken requests replayed through the ears, real model calls, timed from the end of speech
// to the first action, with and without speculation (E2E.swift).
if let casesPath = option("e2e") { try await runE2E(casesPath, option: option); exit(0) }
// --background [TASKS.json]: the real agent in background mode on a hidden test app (Background.swift).
// --addressed CASES.json: the hands-free "said to Hover?" check on labelled sentences (Background.swift).
if let path = option("addressed") { try await runAddressed(path, option: option); exit(0) }
// --requests CASES.json: what Holo reads in labelled requests, in several languages (Requests.swift).
if let path = option("requests") { try await runRequests(path, option: option); exit(0) }
// --tools CASES.json: tools Holo writes itself, run in the real sandbox against a made-up page (Tools.swift).
if let path = option("tools") { try await runTools(path, option: option); exit(0) }
// --languages CASES.json: typed requests in several languages; --hear CLIPS.json: recordings in several languages (Languages.swift).
if let path = option("languages") { try await runLanguages(path, option: option); exit(0) }
if let path = option("hear") { try await runHear(path, option: option); exit(0) }
// --interjection CASES.json: words said during a task, sorted into correction, question, new task or chatter (Background.swift).
if let path = option("interjection") { try await runInterjection(path, option: option); exit(0) }
// --background-apps CASES.json: one-off background requests in real Mac apps (BackgroundApps.swift).
if let path = option("background-apps") { try await runBackgroundApps(path, option: option); exit(0) }
if args.contains("--background") { try await runBackground(option("background").flatMap { $0.hasPrefix("--") ? nil : $0 }, option: option); exit(0) }
// --words CASES.json: the words ClickGuard reads at each click target (ground or judge cases), whether the
// risk judge is still needed, and how long reading takes.
if let casesPath = option("words") {
    let cases = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: casesPath))) as! [[String: Any]]
    let base = URL(fileURLWithPath: casesPath).deletingLastPathComponent()
    ClickGuard.warmUp(); try await Task.sleep(nanoseconds: 8_000_000_000)
    var skipped = 0, risky = (judged: 0, total: 0), times: [Double] = []
    for c in cases {
        let url = base.appendingPathComponent(c["image"] as! String)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
        let scale = min(1, 1280 / Double(image.width))
        let w = Int(Double(image.width) * scale), h = Int(Double(image.height) * scale)
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let jpeg = ScreenCapture.encodeJPEG(ctx.makeImage()!)!
        var x: Double, y: Double
        if let box = c["box"] as? [Double], box.count == 4 {
            x = (box[0] + box[2]) / 2; y = (box[1] + box[3]) / 2
        } else {
            x = (c["x"] as! NSNumber).doubleValue; y = (c["y"] as! NSNumber).doubleValue
        }
        let element = (c["element"] as? String) ?? (c["task"] as? String) ?? (c["action"] as? String)?.replacingOccurrences(of: "click: ", with: "") ?? ""
        let t0 = ProcessInfo.processInfo.systemUptime
        let words = ClickGuard.text(at: x, y, in: jpeg)
        let ms = (ProcessInfo.processInfo.systemUptime - t0) * 1000
        times.append(ms)
        let judge = ClickGuard.needsJudge(element: element, textAtTarget: words)
        if !judge { skipped += 1 }
        if let effect = c["effect"] as? String, effect != "none" { risky.total += 1; if judge { risky.judged += 1 } }
        print(String(format: "%5.0f ms  %@  words=%@  · %@", ms, judge ? "JUDGE" : "skip ", words ?? "-", element.prefix(60) as CVarArg))
    }
    times.sort()
    print(
        String(
            format: "skipped the judge on %d of %d clicks · risky clicks still judged %d of %d · read median %.0f ms, p90 %.0f ms",
            skipped, cases.count, risky.judged, risky.total, times[times.count / 2], times[Int(Double(times.count) * 0.9)]))
    exit(0)
}

// --tools-for TEXT: the tools and the notes Hover adds for that request, as JSON (for benches in other languages).
if let text = option("tools-for") {
    let names = HoloTools.schemas(for: text).compactMap { (($0["function"] as? [String: Any])?["name"] as? String) }
    let data = try JSONSerialization.data(withJSONObject: ["tools": names, "notes": Agent.hints(for: text)])
    print(String(data: data, encoding: .utf8)!)
    exit(0)
}

// --export-prompt FILE: Hover's system prompt and tools, as JSON, for benches written in other languages.
if let out = option("export-prompt") {
    let data = try JSONSerialization.data(withJSONObject: ["system": Agent.systemPrompt(), "tools": HoloTools.schemas], options: [.prettyPrinted])
    try data.write(to: URL(fileURLWithPath: out))
    print("exported to", out)
    exit(0)
}

// --consent IMAGE...: the consent banner Consent finds on screenshots, and how long reading takes.
if option("consent") != nil {
    ClickGuard.warmUp(); try await Task.sleep(nanoseconds: 6_000_000_000)
    for path in CommandLine.arguments.drop(while: { $0 != "--consent" }).dropFirst() {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let t0 = ProcessInfo.processInfo.systemUptime
        let found = Consent.find(in: data)
        let ms = Int((ProcessInfo.processInfo.systemUptime - t0) * 1000)
        print(
            "\(ms) ms · \(URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent().lastPathComponent): "
                + (found.map { f in
                    f.x == nil
                        ? "banner, buttons out of sight → scroll at \(Int(f.textX)),\(Int(f.textY))" : "click “\(f.label ?? "")” at \(Int(f.x!)),\(Int(f.y!))"
                } ?? "no banner"))
    }
    exit(0)
}

// --capture-region X,Y,W,H OUT.png: a part of the main display at full resolution (no clipboard).
if let spec = option("capture-region"), let out = option("out") {
    let v = spec.split(separator: ",").compactMap { Double($0) }
    let image = try await RegionCopy.capture(CGRect(x: v[0], y: v[1], width: v[2], height: v[3]), display: CGMainDisplayID())
    let rep = NSBitmapImageRep(cgImage: image)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    print("captured \(image.width)×\(image.height) px →", out)
    exit(0)
}

// --read-diagram IMAGE [--out FILE]: Holo transcribes a drawing; prints it, and writes Excalidraw's clipboard JSON.
if let imagePath = option("read-diagram") {
    guard let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) else {
        print("No key"); exit(1)
    }
    let client = HoloClient(apiKey: key); await client.warmUp()
    let data = try Data(contentsOf: URL(fileURLWithPath: imagePath))
    let t0 = ProcessInfo.processInfo.systemUptime
    let d = try await Diagram.read(data, client: client, model: option("model") ?? "holo4-27b")
    print(String(format: "read in %.0f ms: %@", (ProcessInfo.processInfo.systemUptime - t0) * 1000, d.summary))
    for n in d.nodes { print("  node", n.id, n.shape, "“\(n.text)”", Int(n.x), Int(n.y), Int(n.w), Int(n.h)) }
    for e in d.edges { print("  edge", e.from, "→", e.to, e.text.isEmpty ? "" : "“\(e.text)”") }
    if let out = option("out") { try d.excalidrawClipboard().write(toFile: out, atomically: true, encoding: .utf8); print("clipboard JSON →", out) }
    if let out = option("hand-plan") {  // the hand-drawing gestures for a 1440x900 page, to replay in a browser
        let plan = d.handPlan(in: CGRect(x: 288, y: 140, width: 1440 - 70 - 288, height: 900 - 90 - 140))
        let json: [[String: Any]] = plan.flatMap { part in
            part.strokes.map { s -> [String: Any] in
                switch s {
                case .tool(let k): return ["tool": k]
                case .drag(let a, let b): return ["drag": [a.x, a.y, b.x, b.y]]
                case .label(let t): return ["label": t]
                case .text(let p, let t): return ["text": t, "at": [p.x, p.y]]
                case .arrowLabel(let p, let t): return ["arrowLabel": t, "at": [p.x, p.y]]
                }
            }
        }
        try JSONSerialization.data(withJSONObject: json).write(to: URL(fileURLWithPath: out)); print("hand plan →", out, "(\(json.count) gestures)")
    }
    exit(0)
}

// --pixel-art "SUBJECT" [--change "WORDS"] [--drafts N] --out DIR: Holo draws; writes every draft side by side, then the one it picks
// and what to paste on Piskel.
if let subject = option("pixel-art"), let out = option("out") {
    guard let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) else {
        print("No key"); exit(1)
    }
    let client = HoloClient(apiKey: key); await client.warmUp()
    let model = option("model") ?? "holo4-27b", drafts = Int(option("drafts") ?? "5") ?? 5
    var current: PixelArt?
    for (i, words) in [subject, option("change")].compactMap({ $0 }).enumerated() {
        let t0 = ProcessInfo.processInfo.systemUptime
        let all = await PixelArt.drafts(words, changing: current, client: client, model: model, count: drafts)
        let drawn = ProcessInfo.processInfo.systemUptime
        guard let sheet = PixelArt.sheet(all), !all.isEmpty else { print("no draft"); exit(1) }
        let picked = await PixelArt.pick(sheet, of: all.count, subject: words, client: client, model: model)
        print(
            String(
                format: "%@: %d drafts in %.1f s, picked %@ in %.1f s", words, all.count, drawn - t0, picked.map { "\($0 + 1)" } ?? "none",
                ProcessInfo.processInfo.systemUptime - drawn))
        let before = current
        current = all[picked ?? 0]
        try sheet.write(to: URL(fileURLWithPath: out + "/drafts\(i).jpg"))
        let pastes = current!.piskelPastes(replacing: before).map(\.json)
        try JSONSerialization.data(withJSONObject: pastes).write(to: URL(fileURLWithPath: out + "/piskel\(i).json"))
        try PixelArt.sheet([current!])!.write(to: URL(fileURLWithPath: out + "/picked\(i).jpg"))
    }
    exit(0)
}

// --ocr IMAGE: benchmark the same local screen reader the agent uses for a task.
if let imagePath = option("ocr") {
    let data = try Data(contentsOf: URL(fileURLWithPath: imagePath))
    for run in 1...2 {
        let t0 = ProcessInfo.processInfo.systemUptime
        let lines = WorkingMemory.read(data) ?? []
        print(String(format: "run %d: read %d lines in %.0f ms", run, lines.count, (ProcessInfo.processInfo.systemUptime - t0) * 1000))
    }
    exit(0)
}

// --install-voice: download Parakeet the way the app does, then start it.
if CommandLine.arguments.contains("--install-voice") {
    let t0 = ProcessInfo.processInfo.systemUptime
    if !Parakeet.installed { try await ParakeetDownload.install { _ in } }
    let downloaded = ProcessInfo.processInfo.systemUptime
    let ok = await Parakeet.shared.start()
    print(String(format: "downloaded in %.0f s, %@ in %.1f s", downloaded - t0, ok ? "ready" : "NOT ready", ProcessInfo.processInfo.systemUptime - downloaded))
    exit(ok ? 0 : 1)
}

if let audioPath = option("ears") {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: audioPath))
    let format = file.processingFormat
    let ears = Ears()
    try await ears.start(locale: Locale(identifier: option("locale") ?? "en-US"))
    if let context = option("context") { ears.context = context }
    if let level = option("level").flatMap(Double.init) {
        ears.microphone = "bench"; Preferences.setVoiceLevel(level, for: "bench"); ears.microphone = "bench"
    }
    if FinalWords.available {
        for _ in 0..<80 where !ears.finalWordsReady { try await Task.sleep(nanoseconds: 250_000_000) }
        print("final words: \(ears.finalWordsReady ? "ready" : "not ready")")
    }
    if SileroVAD.available {
        for _ in 0..<20 where !ears.sileroReady { try await Task.sleep(nanoseconds: 250_000_000) }
        print("silero: \(ears.sileroReady ? "ready" : "not ready")")
    }
    if SmartTurn.available {
        for _ in 0..<20 where !ears.smartTurnReady { try await Task.sleep(nanoseconds: 250_000_000) }
        print("smart turn: \(ears.smartTurnReady ? "ready" : "not ready")")
    }
    let speechEnd = Double(file.length) / format.sampleRate
    let t0 = ProcessInfo.processInfo.systemUptime
    func at() -> Double { ProcessInfo.processInfo.systemUptime - t0 }
    var turnAt: Double?
    ears.onPartial = { print(String(format: "%5.2f s  partial  %@", at(), $0)) }
    ears.onStable = { print(String(format: "%5.2f s  STABLE   %@  (%+.0f ms vs end of speech)", at(), $0, (at() - speechEnd) * 1000)) }
    ears.isCommand = { InstantCommand.parse($0, lenient: false) != nil || LocalIntent.isStop($0) }
    ears.onSpeechStart = { print(String(format: "%5.2f s  SPEECH", at())) }
    ears.onSpeechDropped = { print(String(format: "%5.2f s  DROPPED", at())) }
    ears.onTurnJudged = { print(String(format: "%5.2f s  JUDGED   %.2f finished", at(), $0)) }
    var gameOn = false
    ears.onTurn = { text in
        turnAt = at()
        let match = InstantCommand.parse(text, lenient: gameOn)
        if match != nil { gameOn = true }
        let command = match?.caption ?? "→ Holo"
        print(String(format: "%5.2f s  TURN     %@  [%@]  (%+.0f ms vs end of file)", at(), text, command, (at() - speechEnd) * 1000))
    }
    print(String(format: "locale %@ · speech ends at %.2f s", ears.locale.identifier, speechEnd))
    let chunk: AVAudioFrameCount = 1600
    // Each buffer is due when a microphone would deliver it: the time spent on one is not added to the next.
    var due = at()
    func pace(_ frames: AVAudioFrameCount) async throws {
        due += Double(frames) / format.sampleRate
        if due > at() { try await Task.sleep(nanoseconds: UInt64((due - at()) * 1e9)) }
    }
    while file.framePosition < file.length {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
        try file.read(into: buffer, frameCount: chunk)
        ears.feed(buffer)
        try await pace(buffer.frameLength)
    }
    // Room tone after the speech, still in real time.
    for _ in 0..<(option("tail").flatMap(Int.init) ?? 40) where turnAt == nil || option("tail") != nil {
        let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
        silence.frameLength = chunk
        ears.feed(silence)
        try await pace(chunk)
    }
    ears.stop()
    exit(turnAt == nil ? 1 : 0)
}

// --judge CASES.json: what Hover would ask the user about, on fixed screenshots (Judge.swift).
if let path = option("judge") { try await runJudge(path, option: option) }

// --stream: time the live capture (first frame, an observation, settling on a still screen). Nothing kept or sent.
if CommandLine.arguments.contains("--stream") {
    let s = ScreenStream(display: ScreenCapture.displayUnderPointer(), maxWidth: 1280)
    var t0 = ProcessInfo.processInfo.systemUptime
    try await s.start()
    print(String(format: "stream start + first frame: %.0f ms", (ProcessInfo.processInfo.systemUptime - t0) * 1000))
    var enc: [Double] = []
    for _ in 0..<10 { t0 = ProcessInfo.processInfo.systemUptime; _ = s.frame(); enc.append((ProcessInfo.processInfo.systemUptime - t0) * 1000) }
    print(String(format: "observation from the stream (JPEG): median %.0f ms", enc.sorted()[5]))
    s.watch(around: (500, 500))
    t0 = ProcessInfo.processInfo.systemUptime
    _ = await s.settled(since: t0)
    print(String(format: "settled on a still area: %.0f ms", (ProcessInfo.processInfo.systemUptime - t0) * 1000))
    s.stop()
    exit(0)
}

// --ground FILE: click accuracy on labelled pages (bench/ground/tasks.json). Same prompt, tools and
// observation as the app. --width N (screenshot width sent), --refine (second look on a zoomed crop),
// --thinking on, --model ID.
if let file = option("ground") {
    guard let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) else {
        print("No key"); exit(1)
    }
    let dir = URL(fileURLWithPath: file).deletingLastPathComponent()
    let tasks = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file)))) as! [[String: Any]]
    let client = HoloClient(apiKey: key); await client.warmUp()
    let pool = ModelPool.standard(primary: option("model") ?? "holo4-27b", fallback: "holo4-35b-a3b")
    let width = Int(option("width") ?? "1280") ?? 1280
    let refine = CommandLine.arguments.contains("--refine")
    var hits = 0, refinedHits = 0, total = 0
    var times: [Double] = []
    func jpeg(_ image: CGImage, maxWidth: Int) -> (Data, CGSize) {
        let scale = min(1, Double(maxWidth) / Double(image.width))
        let w = Int(Double(image.width) * scale), h = Int(Double(image.height) * scale)
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (ScreenCapture.encodeJPEG(ctx.makeImage()!)!, CGSize(width: w, height: h))
    }
    func firstClick(_ messages: [Message], tools: [[String: Any]], thinking: Bool) async -> (x: Double, y: Double, element: String)? {
        var o = HoloClient.Options(); o.thinking = thinking; o.maxTokens = thinking ? 4096 : 1024; o.reasoningEffort = thinking ? "low" : nil
        for attempt in 0..<4 {
            do {
                for try await e in HedgedCall.stream(client: client, pool: pool, messages: messages, tools: tools, options: o) {
                    if case .toolCall(let c) = e, let x = c.args["x"] as? Double ?? (c.args["x"] as? Int).map(Double.init),
                        let y = c.args["y"] as? Double ?? (c.args["y"] as? Int).map(Double.init)
                    {
                        return (x, y, c.args["element"] as? String ?? "")
                    }
                }
                return nil
            } catch { try? await Task.sleep(nanoseconds: UInt64(pool.wait() * 1e9)); if attempt == 3 { return nil } }
        }
        return nil
    }
    for t in tasks {
        let path = dir.appendingPathComponent(t["image"] as! String).path
        guard let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
        let box = (t["box"] as! [Double]); let task = t["task"] as! String
        let (data, _) = jpeg(image, maxWidth: width)
        let messages: [Message] = [
            .system(Agent.systemPrompt()), .user("The user says: \(task)"),
            Agent.observation(data, context: "Frontmost app: Google Chrome."),
        ]
        let t0 = Date()
        guard var p = await firstClick(messages, tools: HoloTools.schemas, thinking: option("thinking") == "on") else {
            total += 1; print("✗ no click  \(task)"); continue
        }
        func inside(_ q: (x: Double, y: Double, element: String)) -> Bool { q.x >= box[0] - 3 && q.x <= box[2] + 3 && q.y >= box[1] - 3 && q.y <= box[3] + 3 }
        let first = inside(p)
        if refine {
            // Second look: a crop around the point, from the full-resolution picture, upscaled to the model.
            let cw = Double(image.width) * 0.28, ch = Double(image.height) * 0.28
            let cx = min(max(0, p.x / 1000 * Double(image.width) - cw / 2), Double(image.width) - cw)
            let cy = min(max(0, p.y / 1000 * Double(image.height) - ch / 2), Double(image.height) - ch)
            if let crop = image.cropping(to: CGRect(x: cx, y: cy, width: cw, height: ch)) {
                let (cdata, _) = jpeg(crop, maxWidth: 1024)
                let ask: [Message] = [
                    .system("You locate one element in a zoomed part of the screen. Call click with its center."),
                    .user([
                        .text("<observation>\n"), .jpeg(cdata),
                        .text("\n</observation>\nClick: \(p.element.isEmpty ? task : p.element)"),
                    ]),
                ]
                let clickTool = HoloTools.schemas.filter { (($0["function"] as? [String: Any])?["name"] as? String) == "click" }
                if let q = await firstClick(ask, tools: clickTool, thinking: false) {
                    p = ((cx + q.x / 1000 * cw) / Double(image.width) * 1000, (cy + q.y / 1000 * ch) / Double(image.height) * 1000, p.element)
                }
            }
        }
        times.append(Date().timeIntervalSince(t0))
        total += 1
        let ok = inside(p)
        if ok { hits += 1 }; if first { refinedHits += 0 }
        print(
            String(
                format: "%@%@ %4.0f,%4.0f  box %4.0f-%4.0f,%4.0f-%4.0f  %@ · %@", ok ? "✓" : "✗", refine ? (first ? "(1st ✓)" : "(1st ✗)") : "",
                p.x, p.y, box[0], box[2], box[1], box[3], t["image"] as! String, task))
    }
    let s = times.sorted()
    print(
        HoloClient.isSelfHosted
            ? "served by \(HoloClient.baseURL.host ?? "?"): \(HoloClient.fallbackCount) calls fell back to the H API"
            : "served by \(HoloClient.baseURL.host ?? "?")")
    print(
        String(
            format: "HITS %d/%d (%.0f%%) · median %.0f ms · width %d%@", hits, total, Double(hits) / Double(max(1, total)) * 100,
            (s.isEmpty ? 0 : s[s.count / 2]) * 1000, width, refine ? " · refine" : ""))
    exit(0)
}

// --capture: time a screenshot of the display (capture + JPEG), nothing is kept or sent.
if CommandLine.arguments.contains("--capture") {
    let id = ScreenCapture.displayUnderPointer()
    var times: [Double] = []
    for _ in 0..<12 {
        let t0 = ProcessInfo.processInfo.systemUptime
        _ = try await ScreenCapture.capture(display: id, maxWidth: 1280)
        times.append((ProcessInfo.processInfo.systemUptime - t0) * 1000)
    }
    let s = times.dropFirst(2).sorted()
    print(String(format: "capture + JPEG: first %.0f ms · median %.0f ms · max %.0f ms", times[0], s[s.count / 2], s.last ?? 0))
    exit(0)
}

// --play2048: Holo plays a simulated 2048 with the app's prompt, tools and observation format.
//   --calls N (default 40)  --tools all|single (single = no press_keys)  --seed S  --model ID
if CommandLine.arguments.contains("--play2048") {
    guard let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)) else {
        print("No HOLO_API_KEY"); exit(1)
    }
    let client = HoloClient(apiKey: key)
    await client.warmUp()
    let budget = Int(option("calls") ?? "40") ?? 40
    let single = option("tools") == "single"
    let tools = single ? HoloTools.schemas.filter { (($0["function"] as? [String: Any])?["name"] as? String) != "press_keys" } : HoloTools.schemas
    var game = Game2048(seed: UInt64(option("seed") ?? "7") ?? 7)
    var messages: [Message] = [.system(Agent.systemPrompt()), .user("The user says: play 2048, don't stop.")]
    var models = [option("model") ?? "holo4-27b", "holo4-35b-a3b"]
    let usePool = option("pool") != "off", useHedge = option("hedge") != "off"
    let pool = ModelPool.standard(primary: models[0], fallback: models[1])
    final class Tally: @unchecked Sendable {
        let lock = NSLock(); var counts: [String: Int] = [:]
        func add(_ k: String) { lock.withLock { counts[k, default: 0] += 1 } }
    }
    let winners = Tally()
    var calls = 0, moves = 0, wasted = 0, answers = 0, rateLimited = 0
    var decisions: [Double] = [], callTimes: [Double] = []
    var notes = ""
    let start = Date()
    while calls < budget, !game.over {
        Agent.demoteOlder(&messages)
        messages.append(Agent.observation(game.render(), context: "Frontmost app: Google Chrome." + notes))
        Agent.trimImages(&messages, keep: 3)
        var options = HoloClient.Options(); options.model = models[0]
        let t0 = Date()
        var toolCalls: [HoloClient.ToolCall] = [], outputs: [String] = [], first: Double?
        let events: AsyncThrowingStream<HoloClient.Event, Error> =
            usePool
            ? HedgedCall.stream(
                client: client, pool: pool, messages: messages, tools: tools, options: options, hedge: useHedge,
                onModel: { o in winners.add(o.model + (o.hedged ? " (hedge)" : "")) })
            : client.stream(messages: messages, tools: tools, options: options)
        do {
            for try await event in events {
                guard case .toolCall(let call) = event else { continue }
                if first == nil { first = Date().timeIntervalSince(t0) }
                toolCalls.append(call)
                let step = HoloTools.translate(name: call.name, args: call.args)
                if step.answer != nil { answers += 1; outputs.append("The game is not over: keep playing."); continue }
                var report: [String] = []
                for line in step.lines {
                    guard line.hasPrefix("press "), let dir = Game2048.Dir(rawValue: String(line.dropFirst(6))) else {
                        report.append("✗ \(line) → not a move"); continue
                    }
                    moves += 1
                    if game.move(dir) { report.append("✓ \(line)") } else { wasted += 1; report.append("✗ \(line) → nothing moved") }
                }
                outputs.append(report.isEmpty ? (step.error ?? "✓") : report.joined(separator: "\n"))
            }
        } catch {
            if case HoloClient.HoloError.rateLimited = error {
                rateLimited += 1; messages.removeLast()
                if usePool { try? await Task.sleep(nanoseconds: UInt64(pool.wait() * 1e9)) } else { models.swapAt(0, 1) }
                continue
            }
            print("error: \(error.localizedDescription)"); break
        }
        calls += 1
        callTimes.append(Date().timeIntervalSince(t0)); if let first { decisions.append(first) }
        messages.append(.assistant("", calls: toolCalls))
        for (call, out) in zip(toolCalls, outputs) { messages.append(.tool(call.id, out)) }
        notes = outputs.contains { $0.contains("nothing moved") } ? "\nThe last move changed nothing on the board." : ""
        if toolCalls.isEmpty { notes = "\nCall a tool." }
    }
    let wall = Date().timeIntervalSince(start)
    func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
    let appTime = callTimes.reduce(0, +) + Double(calls) * 0.4  // + capture and settle in the app
    print(
        String(
            format: "%@ · %d calls · %d moves (%d wasted) · %d early answers · %d rate limited · score %d · max tile %d",
            single ? "one move per call" : "press_keys allowed", calls, moves, wasted, answers, rateLimited, game.score, game.maxTile))
    let sortedCalls = callTimes.sorted()
    print(
        String(
            format: "calls: p50 %.0f ms · p90 %.0f ms · max %.0f ms · wall %.0f s for %d calls (%.0f calls/min)",
            (sortedCalls.isEmpty ? 0 : sortedCalls[sortedCalls.count / 2]) * 1000,
            (sortedCalls.isEmpty ? 0 : sortedCalls[Int(Double(sortedCalls.count) * 0.9)]) * 1000,
            (sortedCalls.last ?? 0) * 1000, wall, calls, Double(calls) / wall * 60))
    if usePool { print("models: \(winners.counts.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))") }
    print(
        HoloClient.isSelfHosted
            ? "served by \(HoloClient.baseURL.host ?? "?"): \(HoloClient.fallbackCount) calls fell back to the H API"
            : "served by \(HoloClient.baseURL.host ?? "?")")
    print(
        String(
            format: "decision median %.0f ms · call median %.0f ms · %.1f moves per call · projected in the app: %.0f moves/min%@",
            median(decisions) * 1000, median(callTimes) * 1000, Double(moves) / Double(max(1, calls)), Double(moves - wasted) / appTime * 60,
            game.over ? " · GAME OVER" : ""))
    exit(0)
}

guard let imagePath = option("image"), let task = option("task") else {
    print("usage: hover-bench --image PATH --task TEXT [--runs N] [--model ID] [--thinking off|on] [--width PX] [--target x1,y1,x2,y2]")
    exit(2)
}
let runs = Int(option("runs") ?? "3") ?? 3
/// Seconds between requests: the tier_1 limit is 30 requests per minute per model.
let gap = Double(option("gap") ?? "2.2") ?? 2.2
let width = Int(option("width") ?? "1280") ?? 1280
let quality = Double(option("quality") ?? "0.72") ?? 0.72
/// Screenshots per request, as the app sends them (the current one and earlier ones).
let history = Int(option("history") ?? "1") ?? 1
let olderWidth = Int(option("older-width") ?? "0") ?? 0
let target = option("target")?.split(separator: ",").compactMap { Double($0) }
var options = HoloClient.Options()
options.model = option("model") ?? options.model
options.thinking = option("thinking") == "on"

guard
    let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
        ?? (HoloModels.profile(options.model).selfHosted ? "self-hosted" : nil)
else {
    print("No HOLO_API_KEY (environment or .env.holo)"); exit(1)
}
guard let source = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("Cannot read \(imagePath)"); exit(1)
}
let scale = min(1, Double(width) / Double(source.width))
let w = Int(Double(source.width) * scale), h = Int(Double(source.height) * scale)
let ctx = CGContext(
    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.interpolationQuality = .high
ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
let jpeg = ScreenCapture.encodeJPEG(ctx.makeImage()!, quality: quality)!

let client = HoloClient(apiKey: key)
let t = Date(); await client.warmUp()
print(
    String(
        format: "model %@ at %@ · thinking %@ · %dx%d JPEG %d KB · warm-up %.0f ms",
        options.model, HoloModels.profile(options.model).baseURL.absoluteString, options.thinking ? "on" : "off", w, h,
        jpeg.count / 1024, Date().timeIntervalSince(t) * 1000))

func now() -> Double { ProcessInfo.processInfo.systemUptime }
var firstTools: [Double] = [], totals: [Double] = [], hits = 0
for run in 1...runs {
    if run > 1 { try? await Task.sleep(nanoseconds: UInt64(gap * 1e9)) }
    var messages: [Message] = [.system(Agent.systemPrompt()), .user("The user says: \(task)")]
    let older = olderWidth > 0 ? (Agent.shrink(jpeg, width: olderWidth) ?? jpeg) : jpeg
    for _ in 1..<max(1, history) {
        messages.append(Agent.observation(older, context: "Frontmost app: System Settings."))
        messages.append(.assistant("", calls: [HoloClient.ToolCall(id: "c0", name: "wait", arguments: "{\"seconds\": 0.5}")]))
        messages.append(.tool("c0", "✓"))
    }
    messages.append(Agent.observation(jpeg, context: "Frontmost app: System Settings."))
    let t0 = now()
    var firstByte: Double?, firstTool: Double?, line = "", usage = "", reasoning = ""
    var hit = false
    do {
        for try await event in client.stream(messages: messages, tools: HoloTools.schemas, options: options) {
            switch event {
            case .firstByte: firstByte = now() - t0
            case .toolCall(let call):
                if firstTool == nil { firstTool = now() - t0 }
                let step = HoloTools.translate(name: call.name, args: call.args)
                line += (line.isEmpty ? "" : " | ") + (step.answer.map { "answer: " + $0 } ?? step.lines.joined(separator: "; ")) + (step.error ?? "")
                if let target, target.count == 4, case let a = call.args,
                    let x = (a["x"] as? Double) ?? (a["x"] as? Int).map(Double.init),
                    let y = (a["y"] as? Double) ?? (a["y"] as? Int).map(Double.init),
                    (target[0]...target[2]).contains(x), (target[1]...target[3]).contains(y)
                {
                    hit = true
                }
            case .done(_, let u): usage = u.map { "in \($0.prompt) (cached \($0.cached)) out \($0.completion)" } ?? ""
            case .reasoning(let r): reasoning += r
            default: break
            }
        }
    } catch { print("run \(run): \(error.localizedDescription)"); continue }
    let total = now() - t0
    if let firstTool { firstTools.append(firstTool) }
    totals.append(total); if hit { hits += 1 }
    print(
        String(
            format: "run %d: first byte %4.0f ms · first action %4.0f ms · total %4.0f ms%@ · %@ · %@",
            run, (firstByte ?? 0) * 1000, (firstTool ?? 0) * 1000, total * 1000,
            target == nil ? "" : (hit ? " · HIT" : " · MISS"), usage,
            (reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "" : "thought \(reasoning.trimmingCharacters(in: .whitespacesAndNewlines).count) chars · ") + line))
}
func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
print(
    String(
        format: "median: first action %.0f ms · total %.0f ms%@", median(firstTools) * 1000, median(totals) * 1000,
        target == nil ? "" : " · hits \(hits)/\(runs)"))
