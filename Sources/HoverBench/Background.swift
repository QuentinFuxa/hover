import AppKit
import DiveKit

// --background [TASKS.json]: the real agent, with Holo, in background mode on a test app (bench/background/Fixture.swift)
// whose window sits BEHIND the user's: trap pages from bench/night/traps, each checking its own outcome. The user's
// pointer and front app are checked before and after every task: background mode must leave them alone.
//
//   hover-bench --background [tasks.json] [--runs 1] [--only animated-dialog] [--model holo4-27b] [--reply yes|no]

// A task with `say` gets these words once its first action has started (bench/interjection/live.json): a question must be
// answered while the task still succeeds; a correction must reach the result.

struct BackgroundTask: Codable { var page: String; var task: String; var say: String?; var kind: String? }

let backgroundTasks: [BackgroundTask] = [
    .init(page: "animated-dialog", task: "Start a new game."),
    .init(page: "search-prefilled", task: "Search for Best AI on this page."),
    .init(page: "form-replace", task: "Change my name to Jonathan Smith and save."),
    .init(page: "settings-switch", task: "Turn off sound notifications."),
    .init(page: "toggle-menu", task: "Unmute Alex in the voice channel."),
    .init(page: "long-list", task: "Open the conversation with Dalia Ivers."),
    .init(page: "booking", task: "Book a table for 4 people on Friday at 8 pm."),
    .init(page: "app-chat", task: "Send 'Running 5 minutes late' to Marius Diaz."),
    .init(page: "app-mail", task: "Archive all the newsletters in my inbox."),
    .init(page: "app-calendar", task: "Block one hour on Friday at noon in my calendar, called Focus."),
    .init(page: "app-shop", task: "Add the cheapest black T-shirt in size M to my cart."),
    .init(page: "app-event-time", task: "Create an event called Sync tomorrow at 10am."),
]

@MainActor func runBackground(_ path: String?, option: (String) -> String?) async throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let fixture = root.appendingPathComponent(".build/fixture/Fixture")
    guard FileManager.default.isExecutableFile(atPath: fixture.path) else {
        print("Build the test app first: swiftc bench/background/Fixture.swift -o .build/fixture/Fixture"); return
    }
    var tasks = try path.map { try JSONDecoder().decode([BackgroundTask].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) } ?? backgroundTasks
    if let only = option("only") { tasks = tasks.filter { only.split(separator: ",").map(String.init).contains($0.page) } }
    let runs = Int(option("runs") ?? "1") ?? 1
    let out = URL(fileURLWithPath: option("out") ?? NSTemporaryDirectory()).appendingPathComponent("background-\(Int(Date().timeIntervalSince1970))")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    setenv("HOVER_LOG_ROOT", out.appendingPathComponent("logs").path, 1)

    // The app's own settings (routing, per-minute budget), without writing anything; screenshots kept in the bench's logs.
    var mirrored: [String: Any] = ["logLevel": "debug"]
    if let app = UserDefaults(suiteName: "io.holodive.agent") {
        for k in ["rpm", "hedge", "server", "model"] { if let v = app.object(forKey: k) { mirrored[k] = v } }
    }
    UserDefaults.standard.register(defaults: mirrored)
    let agent = Agent()
    if let m = option("model") { agent.settings.model = m }
    agent.settings.background = true
    // No one to answer here, and the pages are the bench's own: every question gets a yes (--reply no: a no), and is counted.
    var questions: [String] = []
    let reply = option("reply") != "no"
    agent.asks.standIn = {
        questions.append("\($0.text) [\($0.detail)]"); return reply
    }
    agent.prepare()
    // Every pointer move or click Hover makes goes through these: background mode must make none.
    var pointerEvents = 0
    agent.executor.input.onPointer = { _ in pointerEvents += 1 }
    agent.executor.input.onClick = { _ in pointerEvents += 1 }
    var results: [[String: Any]] = []
    for run in 1...runs {
        for t in tasks {
            let status = out.appendingPathComponent("status-\(t.page)-\(run).json")
            let p = Process()
            p.executableURL = fixture
            p.arguments = [
                "--page", root.appendingPathComponent("bench/night/traps/\(t.page.split(separator: "?").first!).html").path, "--status", status.path,
            ]
            p.standardOutput = FileHandle.nullDevice
            try p.run()
            defer { p.terminate() }
            for _ in 0..<60 where !FileManager.default.fileExists(atPath: status.path) { try await Task.sleep(nanoseconds: 100_000_000) }
            try await Task.sleep(nanoseconds: 500_000_000)
            agent.backgroundApp = BackgroundTarget(pid: p.processIdentifier, name: "Fixture", bundleID: nil)
            pointerEvents = 0; questions = []
            let front0 = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
            let t0 = ProcessInfo.processInfo.systemUptime
            var outcome = "timeout", answer = ""
            var saidAt: TimeInterval?, aside = "", asideSeconds = 0.0
            agent.onAside = { reply in
                guard case .answer(_, let text) = reply, let saidAt else { return }
                aside = text; asideSeconds = ProcessInfo.processInfo.systemUptime - saidAt
            }
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                var finished = false
                agent.onPhase = { phase in
                    guard !finished else { return }
                    if case .caption = phase, let words = t.say, saidAt == nil {
                        saidAt = ProcessInfo.processInfo.systemUptime
                        Task { @MainActor in if !finished { agent.steer(words) } }
                    }
                    switch phase {
                    case .completed: finished = true; outcome = "completed"; done.resume()
                    case .finished(let a): finished = true; outcome = "answered"; answer = a; done.resume()
                    case .failed(let m): finished = true; outcome = "failed"; answer = m; done.resume()
                    default: break
                    }
                }
                agent.start(t.task)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 150_000_000_000)
                    if !finished { finished = true; agent.stop("timeout"); done.resume() }
                }
            }
            let seconds = ProcessInfo.processInfo.systemUptime - t0
            try await Task.sleep(nanoseconds: 400_000_000)
            let state = (try? JSONSerialization.jsonObject(with: Data(contentsOf: status))) as? [String: Any] ?? [:]
            let check = state["check"] as? [String: Any] ?? [:]
            let success = check["success"] as? Bool ?? false
            let pointerKept = pointerEvents == 0
            let front1 = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
            // Steps and Accessibility events from the task's log.
            var steps = 0, snaps = 0, axEvents = 0
            if let folder = agent.log?.folder, let text = try? String(contentsOf: folder.appendingPathComponent("log.jsonl"), encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    if line.contains("\"type\":\"request\"") || line.contains("\"event\":\"request\"") { steps += 1 }
                    if line.contains("\"ax\"") { axEvents += 1; if line.contains("snapped") { snaps += 1 } }
                }
            }
            let row: [String: Any] = [
                "page": t.page, "task": t.task, "run": run, "success": success, "outcome": outcome, "answer": answer,
                "seconds": (seconds * 10).rounded() / 10, "steps": steps, "snaps": snaps, "axClicks": axEvents,
                "pointerKept": pointerKept, "frontKept": front0 == front1, "occlusion": state["occlusion"] ?? "?",
                "detail": check["detail"] ?? [:], "say": t.say ?? "", "kind": t.kind ?? "", "said": saidAt != nil,
                "questions": questions, "aside": aside, "asideSeconds": (asideSeconds * 100).rounded() / 100,
            ]
            results.append(row)
            print(
                String(
                    format: "%@ %-18@ %5.1f s %2d steps  snaps %d  pointer %@  front %@  %@", success ? "✓" : "✗", t.page as NSString, seconds, steps, snaps,
                    pointerKept ? "kept" : "MOVED", front0 == front1 ? "kept" : "CHANGED (\(front1))", String(answer.prefix(70))))
            for question in questions { print("    asked “\(question)” → \(reply ? "yes" : "no")") }
            if let words = t.say {
                print(
                    "    \(t.kind ?? "") “\(words)” \(saidAt == nil ? "never said" : aside.isEmpty ? "no side answer" : String(format: "→ %.2f s ", asideSeconds) + aside)"
                )
            }
        }
    }
    let ok = results.filter { $0["success"] as? Bool == true }.count
    let times = results.compactMap { $0["seconds"] as? Double }.sorted()
    print(
        "success \(ok)/\(results.count) · median \(times.isEmpty ? 0 : times[times.count / 2]) s · pointer kept \(results.filter { $0["pointerKept"] as? Bool == true }.count)/\(results.count) · front kept \(results.filter { $0["frontKept"] as? Bool == true }.count)/\(results.count)"
    )
    try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("results.json"))
    print("→ \(out.path)")
}

// --addressed CASES.json: the hands-free check "was this said to Hover?" on labelled sentences: P(yes), time,
// and how many real requests a threshold would drop.
@MainActor func runAddressed(_ path: String, option: (String) -> String?) async throws {
    struct Case: Codable { var text: String; var app: String?; var last: String?; var asked: String?; var to: Bool }
    let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    guard let key = Credentials.holoKey() else { print("No Holo key"); return }
    let client = HoloClient(apiKey: key)
    await client.warmUp()
    let model = option("model") ?? "holo4-27b"
    var rows: [(Case, Double, Int)] = []
    for c in cases {
        let q = Decide.addressedQuestion(c.text, app: c.app, lastRequest: c.last, asked: c.asked)
        do {
            let v = try await Decide.yes(q, client: client, model: model)
            rows.append((c, v.yes, v.ms))
            print(String(format: "%@ p=%.3f %4d ms  %@", c.to ? "→" : "·", v.yes, v.ms, c.text))
        } catch { print("✗ \(c.text): \(error)") }
    }
    let ms = rows.map(\.2).sorted()
    print("median \(ms.isEmpty ? 0 : ms[ms.count / 2]) ms, p90 \(ms.isEmpty ? 0 : ms[ms.count * 9 / 10]) ms, model \(model)")
    for t in [0.1, 0.2, 0.3, 0.4, 0.5] {
        let dropped = rows.filter { $0.0.to && $0.1 < t }.count, kept = rows.filter { !$0.0.to && $0.1 >= t }.count
        print(
            String(
                format: "threshold %.1f: requests dropped %d/%d · chatter acted on %d/%d", t, dropped, rows.filter { $0.0.to }.count, kept,
                rows.filter { !$0.0.to }.count))
    }
    // Between the floor and the threshold, Hover asks "Are you talking to me?".
    func asked(_ to: Bool) -> Int { rows.filter { $0.0.to == to && $0.1 >= Doubt.floor && $0.1 < Preferences.addressedThreshold }.count }
    print("asked about: \(asked(true)) requests, \(asked(false)) chatter")
}

// --interjection CASES.json: words said during a task, sorted by Holo (`Interjection`): the probability of each kind, the
// time, and for a range of thresholds what the app would have done. The costly mistake is a correction answered as a
// question (the task goes on uncorrected); a question taken as a correction is what every sentence was before.
@MainActor func runInterjection(_ path: String, option: (String) -> String?) async throws {
    struct Case: Codable { var text: String; var task: String; var app: String?; var kind: String; var typed: Bool? }
    let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    guard let key = Credentials.holoKey() else { print("No Holo key"); return }
    let client = HoloClient(apiKey: key)
    await client.warmUp()
    let model = option("model") ?? "holo4-27b"
    let addressed = option("addressed-threshold").flatMap(Double.init) ?? Preferences.addressedThreshold
    var rows: [(want: Interjection.Kind, p: [Interjection.Kind: Double], ms: Int, handsFree: Bool)] = []
    func sorted(_ p: [Interjection.Kind: Double], _ handsFree: Bool, _ aside: Double) -> Interjection.Kind {
        Interjection.decide(p, addressed: Interjection.addressed(handsFree: handsFree, threshold: addressed, aside: aside), aside: aside)
    }
    for c in cases {
        guard let want = Interjection.Kind(rawValue: c.kind) else { print("✗ unknown kind \(c.kind): \(c.text)"); continue }
        let handsFree = !(c.typed ?? false)
        do {
            let v = try await Decide.choose(
                Interjection.prompt(c.text, task: c.task, app: c.app, handsFree: handsFree),
                among: Interjection.letters.map(\.letter), client: client, model: model)
            let p = Interjection.kinds(v.p)
            rows.append((want, p, v.ms, handsFree))
            let shown = Interjection.Kind.allCases.compactMap { k in p[k].map { String(format: "%@ %.2f", k.rawValue, $0) } }.joined(separator: "  ")
            let got = sorted(p, handsFree, Preferences.asideThreshold)
            print(
                String(
                    format: "%@ %@ %4d ms  %@  ·  %@", got == want ? "✓" : "✗", want.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0), v.ms, shown,
                    c.text))
        } catch { print("✗ \(c.text): \(error)") }
    }
    let ms = rows.map(\.ms).sorted()
    print("median \(ms.isEmpty ? 0 : ms[ms.count / 2]) ms, p90 \(ms.isEmpty ? 0 : ms[ms.count * 9 / 10]) ms, model \(model)")
    func count(_ want: Interjection.Kind, as got: Interjection.Kind, _ aside: Double) -> Int {
        rows.filter { $0.want == want && sorted($0.p, $0.handsFree, aside) == got }.count
    }
    func total(_ k: Interjection.Kind) -> Int { rows.filter { $0.want == k }.count }
    for t in [0.5, 0.6, 0.7, 0.8, 0.9] {
        let right = Interjection.Kind.allCases.reduce(0) { $0 + count($1, as: $1, t) }
        print(
            String(
                format: "aside %.1f: right %d/%d · corrections answered as questions %d/%d · corrections that replaced the task %d/%d"
                    + " · questions that steered %d/%d · chatter acted on %d/%d · words for Hover dropped %d/%d",
                t, right, rows.count, count(.correction, as: .question, t), total(.correction),
                count(.correction, as: .replacement, t), total(.correction), count(.question, as: .correction, t), total(.question),
                total(.none) - count(.none, as: .none, t), total(.none),
                [.correction, .question, .replacement].reduce(0) { $0 + count($1, as: .none, t) }, rows.count - total(.none)))
    }
}
