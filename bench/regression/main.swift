import AppKit
@testable import DiveKit

func note(_ value: String) { fputs(value + "\n", stderr) }
func now() -> Double { ProcessInfo.processInfo.systemUptime }

@MainActor final class Service {
    private let client: HoloClient
    private var pool = ModelPool(["holo4-27b"], limit: 27)
    private var count = 0

    init() throws {
        let path = ProcessInfo.processInfo.environment["HOLO_CREDENTIALS_DIR"] ?? FileManager.default.currentDirectoryPath
        guard !HoloClient.isSelfHosted,
            let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: path, isDirectory: true))
        else { throw Invalid("Live testing requires configured Holo credentials") }
        client = HoloClient(apiKey: key)
    }

    func decision(_ messages: History, request: String) async throws -> Round {
        let model = "holo4-27b"
        var options = ThinkingDecision.routine.options(model: model)
        options.temperature = 0
        options.tag = "regression"
        let tools = HoloTools.schemas(for: request)
        for attempt in 0...1 {
            while pool.pick() == nil { try await Task.sleep(nanoseconds: UInt64((pool.wait() + 0.1) * 1e9)) }
            guard count < 160 else { throw Invalid("160 request budget reached") }
            pool.noteCall(model)
            count += 1
            var actions: [Action] = []
            var plain = "", finish = ""
            let start = now()
            do {
                for try await e in client.stream(messages: messages, tools: tools, options: options) {
                    switch e {
                    case .toolCall(let c): actions.append(Action(name: c.name, arguments: c.arguments))
                    case .content(let s): plain += s
                    case .done(let end, _): finish = end ?? ""
                    case .fellBack: throw Invalid("Model route changed")
                    default: break
                    }
                }
                if actions.isEmpty && !plain.isEmpty && !Agent.describesAction(plain) {
                    let args = try JSONSerialization.data(withJSONObject: ["content": plain])
                    actions = [Action(name: "answer", arguments: String(decoding: args, as: UTF8.self))]
                }
                return Round(actions: actions, ms: Int(((now() - start) * 1000).rounded()), finish: finish)
            } catch HoloClient.HoloError.rateLimited(let retry, let message) where attempt == 0 {
                pool.markLimited(model, retryAfter: retry, message: message)
                note("Throttled. Waiting for the model budget.")
            }
        }
        throw Invalid("Service unavailable")
    }
}

// The classic replay links the DiveKit from before typed messages.
#if CLASSIC
    typealias History = [[String: Any]]
    func opening(_ prompt: String) -> History {
        [["role": "system", "content": Agent.systemPrompt()], ["role": "user", "content": prompt]]
    }
#else
    typealias History = [Message]
    func opening(_ prompt: String) -> History { [.system(Agent.systemPrompt()), .user(prompt)] }
#endif

@MainActor func run(_ task: Scenario, service: Service?, stored: Result?) async throws -> Result {
    var trial = Trial(task)
    var rounds: [Round] = []
    let hints = Agent.hints(for: task.request)
    let prompt = "The user says: " + task.request + (hints.isEmpty ? "" : "\n(Notes: " + hints.joined(separator: " ") + ")")
    var history = opening(prompt)
    for turn in 0..<3 {
        let frame = try trial.scene.render()
        let round: Round
        if let service {
            history.append(Agent.observation(frame.jpeg, context: "Frontmost app: Workspace."))
            round = try await service.decision(history, request: task.request)
        } else {
            guard let stored, stored.rounds.indices.contains(turn) else {
                trial.verdict = "missing-round"; break
            }
            round = stored.rounds[turn]
        }
        rounds.append(round)
        let outputs = trial.score(round, frame: frame)
        if trial.finished { break }
        let calls = round.actions.enumerated().map { $0.element.call("r\(turn)_\($0.offset)") }
        Agent.appendRound(to: &history, content: "", calls: calls, outputs: outputs)
    }
    return trial.report(rounds)
}

do {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let mode = args.first, ["--live", "--replay", "--preview", "--check"].contains(mode), args.count >= 2 else {
        throw Invalid("Expected --live TASKS or --replay TASKS RECORDING")
    }
    let tasks = try Scenario.load(args[1])
    #if !CLASSIC
        if mode == "--check" {
            try contracts(tasks)
            exit(0)
        }
    #else
        guard mode == "--replay" else { throw Invalid("Classic comparison is replay only") }
    #endif
    var stored = [String: Result]()
    if mode == "--replay" || mode == "--preview" {
        guard args.count == (mode == "--preview" ? 4 : 3) else { throw Invalid("Missing recording") }
        for line in try String(contentsOfFile: args[2], encoding: .utf8).split(whereSeparator: \.isNewline) {
            let row = try JSONDecoder().decode(Result.self, from: Data(line.utf8))
            guard stored[row.id] == nil else { throw Invalid("Duplicate result: \(row.id)") }
            stored[row.id] = row
        }
        guard Set(stored.keys) == Set(tasks.map(\.id)) else { throw Invalid("Mismatched recording and task list") }
    }
    if mode == "--preview" {
        for t in tasks {
            var trial = Trial(t)
            for (i, round) in stored[t.id]!.rounds.enumerated() {
                let frame = try trial.scene.render()
                let name = t.id + "-" + String(i + 1) + ".jpg"
                try frame.jpeg.write(to: URL(fileURLWithPath: args[3]).appendingPathComponent(name))
                _ = trial.score(round, frame: frame)
            }
        }
        exit(0)
    }
    let service = mode == "--live" ? try Service() : nil
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    for (i, t) in tasks.enumerated() {
        let result = try await run(t, service: service, stored: stored[t.id])
        print(String(decoding: try encoder.encode(result), as: UTF8.self))
        fflush(stdout)
        if service != nil { note("\(i+1)/\(tasks.count)  \(t.id)  \(result.verdict)  \(result.ms) ms") }
    }
} catch let e as Invalid {
    note(e.description); exit(2)
} catch {
    // API error strings may contain request payloads. Do not copy them into reports.
    note("Incomplete regression run (\(type(of:error)))"); exit(2)
}
