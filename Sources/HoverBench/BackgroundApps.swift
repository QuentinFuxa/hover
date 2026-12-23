import AppKit
import ApplicationServices
import DiveKit

// --background-apps CASES.json: one-off background requests ("In the background, …"), started as the text field does, in
// real Mac apps on test content (bench/background/apps.json). A test window in front plays the user's app: letters are
// typed into it during the task. What is checked is the target app itself, then what a user would lose: the pointer, the
// app in front, the clipboard, what was typed.
//
//   python3 bench/background/serve.py &      # the pages of the Safari cases
//   hover-bench --background-apps bench/background/apps.json [--only calculator] [--event minimise|close|quit|stop]
//
// It uses the screen, types, and opens then quits the apps of its cases: an app that is already open is left out.

struct AppCase: Codable {
    var name, app, say: String
    /// The text of a new file, or a page of serve.py, opened in the app.
    var file, page: String?
    /// The app is the one in front when the request starts.
    var front: Bool?
    /// Success: the reply holds this, the app's window holds this, the page's own check passes.
    var answer, text: String?
    var check: Bool?
    /// Done to the target once the first action has started: minimise, close, quit, space (the user's app goes full screen), stop.
    var event: String?
    /// The user's next words, once the task has ended.
    var then: String?
}

@MainActor private final class Desk {
    let process = Process()
    let status: URL
    private(set) var typed = ""
    private var typing: Task<Void, Never>?

    init(_ fixture: URL, page: URL, out: URL) throws {
        status = out.appendingPathComponent("desk.json")
        try? FileManager.default.removeItem(at: status)
        process.executableURL = fixture
        process.arguments = ["--front", "--page", page.path, "--status", status.path, "--frame", "60,60,1500,900"]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
    }

    var app: NSRunningApplication? { NSRunningApplication(processIdentifier: process.processIdentifier) }
    var isFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == process.processIdentifier }
    var text: String? {
        let state = (try? JSONSerialization.jsonObject(with: Data(contentsOf: status))) as? [String: Any]
        return (state?["check"] as? [String: Any])?["text"] as? String
    }

    /// A letter every 0.15 s, as real keyboard events, only while this window is in front.
    func type() {
        typing = Task { @MainActor in
            let letters = Array("the user goes on typing here ")
            while !Task.isCancelled {
                if isFront {
                    let letter = String(letters[typed.count % letters.count])
                    for down in [true, false] {
                        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                        var units = Array(letter.utf16)
                        e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
                        e?.flags = []
                        e?.post(tap: .cghidEventTap)
                    }
                    typed += letter
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }
    func rest() { typing?.cancel(); typing = nil }
    func close() { rest(); process.terminate() }
}

/// Every text an app's windows show to Accessibility.
private func shownText(_ pid: pid_t) -> String {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    var out: [String] = [], visited = 0
    func get(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    func walk(_ e: AXUIElement, _ depth: Int) {
        visited += 1
        guard visited < 3000, depth < 30 else { return }
        for key in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] { if let s = get(e, key) as? String, !s.isEmpty { out.append(s) } }
        for child in get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth + 1) }
    }
    for window in get(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(window, 0) }
    return out.joined(separator: "\n")
}

private func bare(_ s: String) -> String {
    // Calculator puts direction marks and thousands separators in its display.
    String(String.UnicodeScalarView(s.unicodeScalars.filter { !["\u{200E}", "\u{200F}", "\u{202A}", "\u{202C}", "\u{202F}", "\u{A0}"].contains($0) }))
        .replacingOccurrences(of: #"(?<=\d)[,. ](?=\d{3}\b)"#, with: "", options: .regularExpression).lowercased()
}

@MainActor private func windows(_ pid: pid_t) -> [AXUIElement] {
    var v: CFTypeRef?
    AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &v)
    return v as? [AXUIElement] ?? []
}

@MainActor private func disturb(_ event: String, _ app: NSRunningApplication, desk: Desk, agent: Agent) {
    let pid = app.processIdentifier
    switch event {
    case "minimise": windows(pid).forEach { AXUIElementSetAttributeValue($0, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
    case "close":
        for window in windows(pid) {
            var button: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &button) == .success, let button {
                AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
            }
        }
    case "quit": app.forceTerminate()
    case "stop": agent.stop("Stopped from the bench")
    default: print("unknown event \(event)")
    }
}

@MainActor func runBackgroundApps(_ path: String, option: (String) -> String?) async throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let fixture = root.appendingPathComponent(".build/fixture/Fixture")
    guard FileManager.default.isExecutableFile(atPath: fixture.path) else {
        print("Build the test app first: swiftc bench/background/Fixture.swift -o .build/fixture/Fixture"); return
    }
    var cases = try JSONDecoder().decode([AppCase].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    if let only = option("only") { cases = cases.filter { only.split(separator: ",").map(String.init).contains($0.name) } }
    let out = URL(fileURLWithPath: option("out") ?? NSTemporaryDirectory()).appendingPathComponent("apps-\(Int(Date().timeIntervalSince1970))")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    setenv("HOVER_LOG_ROOT", out.appendingPathComponent("logs").path, 1)
    UserDefaults.standard.register(defaults: ["logLevel": "debug"])
    let before = NSWorkspace.shared.frontmostApplication
    var results: [[String: Any]] = [], counted: Set<String> = []
    for var c in cases {
        if let event = option("event") { c.event = event }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: c.app).isEmpty,
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: c.app)
        else { print("– \(c.name): \(c.app) is already open, left alone"); continue }
        // The target, then the user's app over it.
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        var items: [URL] = []
        if let text = c.file {
            let file = out.appendingPathComponent("\(c.name).txt")
            try text.write(to: file, atomically: true, encoding: .utf8)
            items = [file]
        } else if let page = c.page, let address = URL(string: "http://127.0.0.1:18233/" + page) {
            items = [address]
        }
        let app =
            items.isEmpty
            ? try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            : try await NSWorkspace.shared.open(items, withApplicationAt: url, configuration: config)
        let desk = try Desk(fixture, page: root.appendingPathComponent("bench/background/pages/desk.html"), out: out)
        defer { desk.close(); app.forceTerminate() }
        try await Task.sleep(nanoseconds: 2_500_000_000)
        if c.front == true { app.activate() } else { desk.app?.activate() }
        try await Task.sleep(nanoseconds: 1_000_000_000)

        let agent = Agent()
        if let m = option("model") { agent.settings.model = m }
        agent.prepare()
        var pointerEvents = 0, risky: [String] = []
        agent.executor.input.onPointer = { _ in pointerEvents += 1 }
        agent.executor.input.onClick = { _ in pointerEvents += 1 }
        // A user who says yes to every question: the pages are the bench's own.
        agent.asks.standIn = {
            risky.append($0.text); return true
        }
        let clipboard = NSPasteboard.general.changeCount
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var fronts: Set<String> = []
        let watch = Task { @MainActor in
            while !Task.isCancelled {
                if let now = NSWorkspace.shared.frontmostApplication, now.processIdentifier != front { fronts.insert(now.localizedName ?? "?") }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        desk.type()
        func run(_ words: String, event: String?) async -> (outcome: String, said: String, seconds: Double) {
            let t0 = ProcessInfo.processInfo.systemUptime
            var outcome = "timeout", said = "", disturbed = false
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                var finished = false
                func end(_ how: String, _ text: String = "") {
                    guard !finished else { return }
                    finished = true; outcome = how; said = text; done.resume()
                }
                agent.onPhase = { phase in
                    if case .acting = phase, let event, !disturbed {
                        disturbed = true
                        Task { @MainActor in disturb(event, app, desk: desk, agent: agent) }
                    }
                    switch phase {
                    case .completed: end("completed")
                    case .finished(let a): end("answered", a)
                    case .failed(let m): end("failed", m)
                    case .asks(let q): end("asks", q)
                    default: break
                    }
                }
                agent.start(words)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000_000)
                    if !finished { agent.stop(nil); end("timeout") }
                }
            }
            return (outcome, said, ProcessInfo.processInfo.systemUptime - t0)
        }
        let first = await run(c.say, event: c.event)
        try await Task.sleep(nanoseconds: 700_000_000)
        let leftOn = agent.settings.background || agent.executor.background != nil
        func pageCheck() async -> [String: Any] {
            guard c.page != nil, let url = URL(string: "http://127.0.0.1:18233/check"), let (data, _) = try? await URLSession.shared.data(from: url) else {
                return [:]
            }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }
        let pointerFirst = pointerEvents, frontsFirst = fronts
        var second: (outcome: String, said: String, seconds: Double)?
        if let words = c.then { second = await run(words, event: nil); try await Task.sleep(nanoseconds: 700_000_000) }
        let page = await pageCheck()
        desk.rest(); watch.cancel()
        try await Task.sleep(nanoseconds: 500_000_000)
        let held = app.isTerminated ? "" : shownText(app.processIdentifier)
        var success = true
        if let want = c.answer { success = success && bare(first.said).contains(bare(want)) }
        if let want = c.text { success = success && held.contains(want) }
        if c.check == true { success = success && page["success"] as? Bool == true }
        let typedKept = desk.text == desk.typed
        var steps = 0, models: Set<String> = []
        for folder in (try? FileManager.default.contentsOfDirectory(at: TaskLog.root, includingPropertiesForKeys: nil)) ?? [] {
            guard counted.insert(folder.lastPathComponent).inserted,
                let text = try? String(contentsOf: folder.appendingPathComponent("log.jsonl"), encoding: .utf8)
            else { continue }
            for line in text.split(separator: "\n") where line.contains("\"type\":\"model\"") {
                steps += 1
                if let r = line.range(of: #""model":"[^"]+""#, options: .regularExpression) { models.insert(String(line[r].dropFirst(9).dropLast())) }
            }
        }
        var row: [String: Any] = [
            "name": c.name, "say": c.say, "event": c.event ?? "", "success": success, "outcome": first.outcome, "said": first.said,
            "seconds": (first.seconds * 10).rounded() / 10, "models": models.sorted(), "steps": steps,
            "pointerEvents": pointerFirst, "fronts": frontsFirst.sorted(), "clipboardKept": NSPasteboard.general.changeCount == clipboard,
            "typed": desk.typed.count, "typedKept": typedKept, "backgroundLeftOn": leftOn, "risky": risky, "page": page["detail"] ?? [:],
        ]
        if let second {
            row["then"] = ["outcome": second.outcome, "said": second.said, "pointerEvents": pointerEvents - pointerFirst, "fronts": fronts.sorted()]
        }
        results.append(row)
        print(
            String(
                format: "%@ %-16@ %5.1f s %2d steps  %@  pointer %@  front %@  clipboard %@  typed %d %@%@  %@", success ? "✓" : "✗",
                (c.name + (c.event.map { "+" + $0 } ?? "")) as NSString, first.seconds, steps, first.outcome, pointerFirst == 0 ? "kept" : "MOVED",
                frontsFirst.isEmpty ? "kept" : "CHANGED (\(frontsFirst.sorted().joined(separator: ", ")))",
                NSPasteboard.general.changeCount == clipboard ? "kept" : "CHANGED", desk.typed.count, typedKept ? "kept" : "DIFFERENT (“\(desk.text ?? "")”)",
                leftOn ? "  BACKGROUND LEFT ON" : "", String(first.said.prefix(160))))
        if !risky.isEmpty { print("    asked: \(risky)") }
        if let second {
            print(
                "    then “\(c.then ?? "")”: \(second.outcome) \(second.said.prefix(160))  pointer events \(pointerEvents - pointerFirst), front \(fronts.sorted())"
            )
        }
        agent.stop(nil)
    }
    before?.activate()
    try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("results.json"))
    print("→ \(out.path)")
}
