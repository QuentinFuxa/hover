import AppKit
@testable import DiveKit

// Holo in front of a page that goes on by itself, in a Chrome without a window: nothing on the screen or the keyboard of this Mac
// is touched. Same prompt, same tools and same reflex engine as Hover; the loop around them is a plain one, without its checks.
//   bench/live/run.sh PAGE|all [--without] [--fast] [--seconds 45] [--runs 1]

ToolSandbox.serveIfAsked()

@MainActor final class Tab {
    private let chrome = Process(), folder = FileManager.default.temporaryDirectory.appendingPathComponent("hover-live-" + UUID().uuidString)
    private var socket: URLSessionWebSocketTask!
    private var next = 0, waiting: [Int: CheckedContinuation<[String: Any], Never>] = [:]
    private(set) var image: CGImage?, revision: UInt64 = 0
    /// A laptop's screen, seen at the size of Hover's screenshots.
    static let width = 1500, height = 975

    func open(_ page: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        chrome.executableURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        chrome.arguments = [
            "--headless=new", "--remote-debugging-port=0", "--user-data-dir=" + folder.path, "--window-size=\(Self.width),\(Self.height)", "--no-first-run",
            "--mute-audio", "--hide-scrollbars", page.absoluteString,
        ]
        chrome.standardError = FileHandle.nullDevice
        chrome.standardOutput = FileHandle.nullDevice
        try chrome.run()
        var target: URL?
        for _ in 0..<100 where target == nil {
            try await Task.sleep(for: .milliseconds(100))
            guard let port = try? String(contentsOf: folder.appendingPathComponent("DevToolsActivePort"), encoding: .utf8).split(separator: "\n").first,
                let (data, _) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/json")!),
                let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
            else { continue }
            target = list.first { $0["type"] as? String == "page" }.flatMap { $0["webSocketDebuggerUrl"] as? String }.flatMap(URL.init)
        }
        guard let target else { throw InputError("Chrome did not open.") }
        socket = URLSession.shared.webSocketTask(with: target)
        socket.maximumMessageSize = 32 << 20
        socket.resume()
        Task { await listen() }
        _ = await send("Emulation.setDeviceMetricsOverride", ["width": Tab.width, "height": Tab.height, "deviceScaleFactor": 1, "mobile": false])
        _ = await send("Page.startScreencast", ["format": "png", "everyNthFrame": 1, "maxWidth": 1120, "maxHeight": 728])
        for _ in 0..<100 where image == nil { try await Task.sleep(for: .milliseconds(50)) }
        guard image != nil else { throw InputError("Chrome shows nothing.") }
    }

    private func listen() async {
        while let message = try? await socket.receive() {
            guard case .string(let text) = message, let object = ToolSandbox.object(text) else { continue }
            if let id = object["id"] as? Int { waiting.removeValue(forKey: id)?.resume(returning: object["result"] as? [String: Any] ?? [:]) }
            guard object["method"] as? String == "Page.screencastFrame", let p = object["params"] as? [String: Any] else { continue }
            tell("Page.screencastFrameAck", ["sessionId": p["sessionId"] ?? 0])
            guard let data = (p["data"] as? String).flatMap({ Data(base64Encoded: $0) }), let source = CGImageSourceCreateWithData(data as CFData, nil),
                let frame = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { continue }
            image = frame
            revision += 1
        }
        waiting.values.forEach { $0.resume(returning: [:]) }
        waiting = [:]
    }
    @discardableResult private func tell(_ method: String, _ params: [String: Any]) -> Int {
        next += 1
        socket.send(.string(ToolSandbox.json(["id": next, "method": method, "params": params]))) { _ in }
        return next
    }
    func send(_ method: String, _ params: [String: Any]) async -> [String: Any] {
        await withCheckedContinuation { waiting[tell(method, params)] = $0 }
    }
    func key(_ name: String, down: Bool) {
        let known: [String: (String, Int)] = [
            "up": ("ArrowUp", 38), "down": ("ArrowDown", 40), "left": ("ArrowLeft", 37), "right": ("ArrowRight", 39), "space": (" ", 32),
            "return": ("Enter", 13),
        ]
        let (key, code) = known[name] ?? (name, Int(name.uppercased().utf8.first ?? 0))
        tell("Input.dispatchKeyEvent", ["type": down ? "keyDown" : "keyUp", "key": key, "code": key == " " ? "Space" : key, "windowsVirtualKeyCode": code])
    }
    func click(_ x: Double, _ y: Double) {
        for type in ["mousePressed", "mouseReleased"] {
            let (x, y) = (x / 1000 * Double(Self.width), y / 1000 * Double(Self.height))
            tell("Input.dispatchMouseEvent", ["type": type, "x": x, "y": y, "button": "left", "clickCount": 1])
        }
    }
    func bench() async -> [String: Any] {
        let out = await send("Runtime.evaluate", ["expression": "JSON.stringify(window.bench)"])
        return ((out["result"] as? [String: Any])?["value"] as? String).flatMap(ToolSandbox.object) ?? [:]
    }
    func close() {
        socket?.cancel()
        chrome.terminate()
        chrome.waitUntilExit()
        try? FileManager.default.removeItem(at: folder)
    }
}

let requests = [
    "snake": "Play Snake and eat as much as you can. When a game is over, start another one.",
    "pong": "Play Pong for me, and miss as few returns as you can.",
    "runner": "Play this game and pass as many cactuses as you can. When a game is over, start another one.",
    "gauge": "Keep the needle inside the green zone with the left and right arrow keys, for as long as you can.",
    "export": "Tell me the code of the file as soon as the export is complete.",
]

@MainActor func play(_ page: String, live: Bool, thinking: String, seconds: Double, folder: URL, client: HoloClient, tag: String) async -> String {
    let tab = Tab()
    defer { tab.close() }
    do { try await tab.open(folder.appendingPathComponent("pages/\(page).html")) } catch { return "\(page): \(error)" }
    let request = requests[page]!, started = ProcessInfo.processInfo.systemUptime
    func spent() -> Double { ProcessInfo.processInfo.systemUptime - started }
    var messages: [Message] = [.system(Agent.systemPrompt()), .user("The user says: \(request)")], story: [String] = [], calls = 0, answer = ""
    var deaf = Reflex.Deaf(), movesOn = false, late: String?
    var last: (Reflex, LocalEye, Bool)?, asked: [(at: Double, tokens: Int)] = []
    while spent() < seconds, answer.isEmpty {
        guard let image = tab.image, let jpeg = ScreenCapture.encodeJPEG(image) else { break }
        // The three last screenshots, as Hover keeps them.
        let old = messages.indices.filter { if case .parts = messages[$0].content { true } else { false } }
        for i in old.dropLast(2) { messages[i] = .user("(an older screenshot)") }
        messages.append(.user([.jpeg(jpeg), .text(["The screen now.", late].compactMap { $0 }.joined(separator: "\n"))]))
        var options = ThinkingDecision.choose(mode: thinking, adaptive: true, strategy: false, request: request, first: calls == 0, movesOn: movesOn)
            .options(model: HoloModels.main)
        options.session = tag
        let extra = live ? [Watch.schema, Reflex.schema] + (last == nil ? [] : [Reflex.againSchema]) : []
        var made: [HoloClient.ToolCall] = [], outputs: [String] = []
        calls += 1
        let asking = spent()
        do {
            for try await event in client.stream(messages: messages, tools: HoloTools.schemas(for: request) + extra, options: options) {
                if case .toolCall(let call) = event { made.append(call) }
            }
        } catch {
            story.append("call failed: \(error)".prefix(120) + "")
            try? await Task.sleep(for: .seconds(2))
            messages.removeLast()
            continue
        }
        asked.append((spent() - asking, 0))
        func frame(_ jpeg: Data) -> Frame { Frame(jpeg: jpeg, pixelSize: CGSize(width: image.width, height: image.height), bounds: .zero, displayID: 0) }
        if !made.isEmpty, let now = tab.image.flatMap({ ScreenCapture.encodeJPEG($0) }) { movesOn = Agent.movesOn(frame(jpeg), frame(now)) }
        messages.append(.assistant(made.isEmpty ? "…" : "", calls: made))
        if made.isEmpty { messages.append(.user("Call a tool.")) }
        late = live && movesOn ? Reflex.byHand(made.map(\.name), ran: last != nil) : nil
        for call in made {
            var said = "Done."
            let at = String(format: "%.1f", spent())
            story.append("\(at) s \(call.name) \(call.arguments.replacingOccurrences(of: "\\n", with: " ").prefix(700))")
            switch call.name {
            case "answer": answer = call.args["content"] as? String ?? "done"
            case "wait": try? await Task.sleep(for: .seconds(min(5, (call.args["seconds"] as? NSNumber)?.doubleValue ?? 1)))
            case "press_keys", "hotkey":
                for key in ((call.args["keys"] as? [String]) ?? [(call.args["keys"] as? String) ?? ""]).prefix(12).compactMap(Reflex.key) {
                    tab.key(key, down: true); try? await Task.sleep(for: .milliseconds(25)); tab.key(key, down: false)
                    try? await Task.sleep(for: .milliseconds(90))
                }
            case "click": tab.click((call.args["x"] as? NSNumber)?.doubleValue ?? 0, (call.args["y"] as? NSNumber)?.doubleValue ?? 0)
            case Watch.name:
                do {
                    let watch = try Watch(call.args)
                    var eye = Watch.Eye(watch), met = false
                    while !met, !(eye.ended && watch.text != ""), spent() < seconds {
                        if let image = tab.image, let pixels = Pixels(image, zone: watch.zone) {
                            met = eye.saw(pixels, at: spent())
                            if watch.until == .text || watch.until == .gone, eye.changed, let jpeg = ScreenCapture.encodeJPEG(image) {
                                let zone = watch.zone.insetBy(dx: -5, dy: -5)
                                let lines = await ClickGuard.aside {
                                    (ScreenText.place(jpeg) ?? []).filter { zone.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }.map(\.text)
                                }
                                met = eye.read(lines)
                            }
                        }
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                    said = met ? "It happened. Look at the screen." : eye.ended ? Watch.endedOtherwise("a while") : "It did not happen in that time."
                } catch { said = "✗ " + ((error as? InputError)?.message ?? "\(error)") }
            case Reflex.name, Reflex.again:
                do {
                    var reflex = try Reflex(call.args, last: last?.0)
                    if let why = deaf.refuses(reflex) { throw InputError(why) }
                    guard let now = tab.image.flatMap({ Pixels($0, zone: reflex.zone, side: Pixels.fine) }),
                        let shown = Pixels(jpeg: jpeg, zone: reflex.zone, side: Pixels.fine)
                    else {
                        throw InputError("I could not see the zone.")
                    }
                    let eye: LocalEye
                    if let (old, known, worked) = last, call.name == Reflex.again || worked && reflex.repeats(old) {
                        (reflex.zone, reflex.things) = (old.zone, old.things)
                        known.forget(); eye = known
                    } else {
                        guard let new = LocalEye(shown: shown, now: now, names: reflex.things) else {
                            throw InputError(LocalEye.missed(reflex.things.map(\.name), shown, zone: reflex.zone))
                        }
                        let lost = reflex.things.map(\.name).filter { !new.names.contains($0) }
                        guard lost.isEmpty else {
                            throw InputError(LocalEye.missed(lost, shown, zone: reflex.zone))
                        }
                        eye = new
                    }
                    last = (reflex, eye, last?.1 === eye && last?.2 == true)
                    reflex.seconds = min(reflex.seconds, max(3, seconds - spent()))
                    let run = ReflexRun(
                        reflex, eye: eye,
                        world: .init(
                            revision: { tab.revision }, pixels: { tab.image.flatMap { Pixels($0, zone: reflex.zone) } },
                            tap: {
                                tab.key($0, down: true); try? await Task.sleep(for: .milliseconds(20)); tab.key($0, down: false)
                            },
                            hold: { tab.key($0, down: $1) }, stop: { nil },
                            words: {
                                guard let jpeg = tab.image.flatMap({ ScreenCapture.encodeJPEG($0) }) else { return [] }
                                return await ClickGuard.aside { Reflex.words(ScreenText.place(jpeg) ?? [], near: reflex.zone) }
                            }))
                    said = try await run.run()
                    if run.worked { last?.2 = true }
                    deaf = run.waited ? .init(keys: deaf.keys + [reflex.startKey], words: run.screenWords) : .init()
                    said += " Look at the screen for the result."
                    story.append(String(format: "   look %.1f ms", run.looking / Double(max(1, run.looks)) * 1000))
                } catch { said = "✗ " + ((error as? InputError)?.message ?? "\(error)") }
            default: said = "✗ Not here: stay on this page."
            }
            story.append("   → " + said.replacingOccurrences(of: "\n", with: "\n     "))
            outputs.append(said)
            messages.append(.tool(call.id, said))
        }
    }
    let bench = await tab.bench()
    let mean = asked.isEmpty ? 0 : asked.map(\.at).reduce(0, +) / Double(asked.count)
    let head =
        String(
            format: "%@ %@ %2.0f s, %2d calls of %.1f s", page.padding(toLength: 7, withPad: " ", startingAt: 0), live ? "with   " : "without", spent(), calls,
            mean)
        + "  " + ToolSandbox.json(bench) + (answer.isEmpty ? "" : "  answer: \(answer.prefix(90))")
    return head + "\n" + story.map { "    " + $0 }.joined(separator: "\n")
}

let args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> Double? { args.firstIndex(of: "--" + name).flatMap { args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil } }
guard let page = args.first, page == "all" || requests[page] != nil, let key = Credentials.holoKey() else {
    print("usage: bench/live/run.sh \(requests.keys.sorted().joined(separator: "|"))|all [--without] [--fast] [--seconds 45] [--runs 1]")
    exit(1)
}
let client = HoloClient(apiKey: key), folder = URL(fileURLWithPath: args.last!)
for run in 0..<Int(option("runs") ?? 1) {
    // One at a time: each one draws and reads 30 pictures a second.
    let pages = page == "all" ? requests.keys.sorted() : [page]
    for page in pages {
        print(
            await play(
                page, live: !args.contains("--without"), thinking: args.contains("--fast") ? "off" : Preferences.thinking,
                seconds: option("seconds") ?? 45, folder: folder, client: client, tag: "live-\(UUID().uuidString)"))
    }
    _ = run
}
exit(0)
