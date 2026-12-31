import Foundation

@testable import DiveKit

// One line in -> one decision out. The model side has no scenarios, DOM, assertions,
// demonstration paths, scores, or access to desktop input. Only benchmark captures.
typealias Object = [String: Any]
struct Failure: Error {
    let message: String
    init(_ s: String) { message = s }
}

// Exercise the app's actual translation and tool selection on recorded decisions.
// This branch runs before credentials or an API client can be initialized.
func translateRecording() throws {
    while let line = readLine() {
        guard let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object,
            var request = row["request"] as? String,
            let rounds = row["rounds"] as? [Object]
        else { throw Failure("Invalid recording") }
        if let correction = row["correction"] as? String { request += "\n" + correction }
        let available = Set(
            HoloTools.schemas(for: request).compactMap {
                ($0["function"] as? Object)?["name"] as? String
            })
        var commands = [[String]]()
        for round in rounds {
            guard let actions = round["actions"] as? [Object] else { throw Failure("Missing actions") }
            for action in actions {
                guard let name = action["name"] as? String, let args = action["args"] as? Object,
                    available.contains(name)
                else { throw Failure("Recorded tool unavailable") }
                let step = HoloTools.translate(name: name, args: args)
                guard step.error == action["invalid"] as? String,
                    (step.risky != nil) == (action["sensitive"] as? Bool ?? false),
                    step.answer
                        == (name == "answer"
                            ? (args["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
                else { throw Failure("Recorded tool semantics changed") }
                commands.append(step.lines)
            }
        }
        try send(["id": row["id"] as? String ?? "", "commands": commands])
    }
}

/// Receives the same focused-control observations used by the foreground driver.
/// This request is local, independent of the model and of the task grader.
func checkField(_ probe: Object) throws -> Object {
    guard let text = probe["text"] as? String, let raw = probe["mode"] as? String,
        let mode = WriteEvidence.Mode(rawValue: raw)
    else { throw Failure("Invalid input probe") }
    if let same = probe["same"] as? Bool {
        let selection = (probe["start"] as? Int).flatMap { start in
            (probe["length"] as? Int).map { NSRange(location: start, length: $0) }
        }
        let edit = WriteEvidence(before: probe["before"] as? String, text: text, mode: mode, selection: selection)
        let status = edit.status(after: probe["after"] as? String, sameTarget: same)
        return ["allowed": status == .matched, "note": status.rawValue]
    }
    let issue = WriteEvidence.refusal(
        editable: probe["editable"] as? Bool == true,
        protected: probe["protected"] as? Bool == true, label: probe["label"] as? String ?? "",
        description: probe["description"] as? String ?? "", pointed: probe["pointed"] as? Bool == true)
    return ["allowed": issue == nil, "note": issue ?? ""]
}

@MainActor final class Session {
    let model: String
    let client: HoloClient
    let pool: ModelPool
    var request = "", inFront = ""
    var history = [Message]()
    var previous = [HoloClient.ToolCall]()
    var content = "", reasoning = ""
    var evidence = TaskEvidence()
    var correction = ""
    var step = 0
    var steady = SteadyPrompt()
    /// With `kept`: what the user asked Hover to remember, as the app would hold it (`Memory`). Nil: off.
    var kept: [String]?, listed: [String] = [], said: [String] = []
    var conversation = UUID().uuidString
    /// For `checks`: the last screen, and what a report has to be checked against.
    var lastShot = Data()
    var pending = OutcomeVerifier.PendingResult()
    var acted = false, refused = false

    init() throws {
        let env = ProcessInfo.processInfo.environment
        let path = env["HOLO_CREDENTIALS_DIR"] ?? FileManager.default.currentDirectoryPath
        // A server of one's own has to be asked for: a HOLO_BASE_URL left in a file does not change what a run measures.
        let own = env["HOLO_BENCH_OWN_SERVER"] == "1"
        guard own == HoloClient.isSelfHosted else { throw Failure("HOLO_BASE_URL and HOLO_BENCH_OWN_SERVER go together") }
        let key = own ? "none" : Credentials.holoKey(searchFrom: URL(fileURLWithPath: path, isDirectory: true))
        guard let key else { throw Failure("Expected configured Holo credentials") }
        model = env["HOLO_BENCH_MODEL"] ?? "holo4-27b"
        pool = ModelPool([model], limit: own ? 100_000 : 24)
        client = HoloClient(apiKey: key)
    }

    /// What the last actions did to the screen, as the app sees it.
    private func effect(on now: Data) -> TaskEvidence.Effect {
        func frame(_ jpeg: Data) -> Frame { Frame(jpeg: jpeg, pixelSize: .zero, bounds: .zero, displayID: 0) }
        let last = previous.last
        let aim = (last?.args["x"] as? NSNumber).flatMap { x in (last?.args["y"] as? NSNumber).map { (x: x.doubleValue, y: $0.doubleValue) } }
        let targeted = last.map { RiskJudge.verbs.contains($0.name) || ["scroll", "drag_and_drop"].contains($0.name) } ?? false
        switch FrameDiff.effect(frame(lastShot), frame(now), focus: aim, inspectLocal: targeted || aim == nil) {
        case nil: return .delivered
        case .unchanged: return .unchanged
        default: return .changed
        }
    }

    /// The check of a report before the user hears it, as `Agent.checkReport` makes it. Nil: accepted.
    private func refusal(of claim: String, reasoning: Bool) async -> (note: String, over: Bool)? {
        guard !ReplyPolicy.asksBack(claim) else { return nil }
        let proof = pending.needsProof(gathered: false)
        let wantsText = ReplyPolicy(request).wantsText
        guard OutcomeVerifier.checksReport(needsProof: proof, changed: acted, wantsText: wantsText, reasoning: reasoning) else { return nil }
        let screens = WorkingMemory.screens(in: history, after: 1)
        let check = OutcomeVerifier.Check(
            kind: .result, request: request, correction: correction, claim: claim,
            references: WorkingMemory.ends(screens, limit: 9_000).map { screens[$0] }.joined(separator: "\n"), before: pending.before, current: lastShot,
            reasoning: reasoning)
        pool.noteCall(model)
        let checked = (try? await check.evaluate(client: client, model: model)) ?? .unavailable
        if checked.allowsReport(needsProof: proof) { return nil }
        defer { refused = true }
        return (checked.refusedReport(lookOnly: false), refused || !reasoning)
    }

    func decide(_ input: Object) async throws -> Object {
        guard let b64 = input["image"] as? String, let jpeg = Data(base64Encoded: b64),
            jpeg.starts(with: [0xff, 0xd8])
        else {
            throw Failure("Expected a JPEG observation")
        }
        if let text = input["request"] as? String {
            step = 0
            steady = SteadyPrompt()
            conversation = UUID().uuidString
            evidence = TaskEvidence()
            correction = ""
            pending = .init()
            acted = false
            refused = false
            request = text
            inFront = MapView.words(input["title"] as? String)
            kept = input["kept"] as? [String]
            listed = kept ?? []
            said = [text]
            let hints =
                Agent.hints(for: text + inFront) + (input["named"] as? Bool == true ? [NamedClick.hint] : [])
                + (kept == nil ? [] : [Memory.note(listed, changes: true)].compactMap(\.self))
            let prompt =
                "The user says: " + text + (hints.isEmpty ? "" : "\n(Notes: " + hints.joined(separator: " ") + ")")
            history = [.system(Agent.systemPrompt()), .user(prompt)]
        } else {
            guard !previous.isEmpty, let feedback = input["outputs"] as? [String], feedback.count == previous.count
            else { throw Failure("Missing tool results") }
            Agent.appendRound(to: &history, content: content, calls: previous, outputs: feedback, reasoning: reasoning)
            if feedback.contains(WriteEvidence.Status.matched.rawValue) {
                evidence.record(.edited)
            } else if feedback.contains(where: { !$0.hasPrefix("OK") }) {
                evidence.record(.failed)
            } else {
                evidence.record(input["checks"] as? Bool == true ? effect(on: jpeg) : .delivered)
            }
            for call in previous {
                pending.record(
                    HoloTools.translate(name: call.name, args: call.args), tool: call.name, args: call.args, irreversible: false, touched: true,
                    frame: lastShot)
                acted = acted || OutcomeVerifier.mayChangeState(call.name)
            }
            if let text = input["correction"] as? String {
                correction = text
                evidence = TaskEvidence()
                request += "\n" + text
                history.append(.user("The user says: " + text))
            }
        }
        let address = Agent.isMap(input["title"] as? String ?? "") ? Agent.addressNote((input["address"] as? String).flatMap(URL.init)) : nil
        let screen = [input["context"] as? String ?? "Frontmost app: Browser", address].compactMap { $0 }.joined(separator: "\n")
        // record (Hover's default, `historyRecord`), drop (no record), or full: no rounds dropped, to measure what
        // dropping costs.
        let mode = input["history"] as? String ?? "record", own = HoloClient.isSelfHosted
        if mode != "full" { WorkingMemory.boundHistory(&history, after: 1, whole: own, record: mode == "record") }
        history = Agent.observing(
            jpeg, text: ScreenText(jpeg), context: screen, in: history, after: 1, keep: Agent.Settings().images)
        step += 1
        lastShot = jpeg
        let enabled = input["evidence"] as? Bool == true
        let notice =
            enabled
            ? evidence.notice(
                request: request, correction: correction, step: step,
                limit: input["turns"] as? Int ?? 10) : nil
        // inline: as to H's servers. cache: as to the user's own server. A driver that names neither gets what the app sends to the one in use.
        var context = TaskEvidence.applying(notice, to: history)
        if input["images"] as? String ?? (own ? "cache" : "inline") == "cache" { context = steady.next(context) }
        let schemas = HoloTools.schemas(for: request + inFront)
        // `named`: with click_named, which the app adds outside HoloTools.
        let tools =
            (enabled ? TaskEvidence.tools(schemas) : schemas) + (input["named"] as? Bool == true ? [NamedClick.schema] : [])
            + (kept == nil ? [] : Memory.tools(listed))
        // As the app does by default ("task"): no reasoning on the first step, then at every one, at the server's temperature.
        let reasons = input["thinking"] as? Bool == true
        var options = (reasons && step > 1 ? ThinkingDecision.forced : .routine).options(model: model)
        if !options.thinking { options.temperature = 0 }
        options.tag = "general-bench"
        options.session = conversation  // as the app: one replica per task, so its prefix cache holds
        // Rate limits and infrastructure errors never turn into task failures.
        let queued = ProcessInfo.processInfo.systemUptime
        while pool.pick() == nil { try await Task.sleep(nanoseconds: UInt64((pool.wait() + 0.1) * 1e9)) }
        pool.noteCall(model)
        let start = ProcessInfo.processInfo.systemUptime
        previous = []
        content = ""
        reasoning = ""
        var finish = ""
        var usage: HoloClient.Usage?
        while true {
            for try await e in client.stream(messages: context, tools: tools, options: options) {
                switch e {
                case .toolCall(let c): previous.append(c)
                case .content(let text): content += text
                case .reasoning(let text): if reasons { reasoning += text }
                case .done(let end, let tokens):
                    finish = end ?? ""
                    usage = tokens
                case .fellBack: throw Failure("Model fallback")
                default: break
                }
            }
            guard previous.isEmpty, options.thinking, finish == "length" || content.isEmpty else { break }
            // As the app: the reasoning took the whole reply, ask again without it.
            options.thinking = false
            pool.noteCall(model)
        }
        let ms = Int(((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded())
        var actions = [Object]()
        if finish == "tool_calls" || finish == "stop" {
            if previous.isEmpty && !content.isEmpty && !Agent.describesAction(content) {
                actions.append(["name": "answer", "args": ["content": content]])
            }
            for call in previous {
                let step = HoloTools.translate(name: call.name, args: call.args)
                var action: Object = ["name": call.name, "args": call.args]
                if call.name == NamedClick.name {
                    action["seen"] = NamedClick.needsLook(call.args["name"] as? String ?? "")
                } else if let known = kept, [Memory.remember, Memory.forget].contains(call.name) {
                    switch Memory.call(call.name, call.args, kept: known, listed: listed, said: said) {
                    case .changed(let change): kept = change.after
                    case .refused(let why): action["invalid"] = "✗ " + why
                    }
                } else if let error = step.error {
                    action["invalid"] = error
                }
                if step.risky != nil { action["sensitive"] = true }
                actions.append(action)
            }
        }
        // As the app: a report the screen does not support goes back to Holo once, then the task ends as not verified.
        if input["checks"] as? Bool == true, let i = actions.firstIndex(where: { $0["name"] as? String == "answer" }),
            let claim = (actions[i]["args"] as? Object)?["content"] as? String, let no = await refusal(of: claim, reasoning: reasons)
        {
            actions[i]["invalid"] = no.note
            actions[i]["unverified"] = no.over
        }
        var result: Object = [
            "model": model, "ms": ms, "finish": finish, "actions": actions,
            "queueMs": Int((start - queued) * 1000),
        ]
        if let kept { result["kept"] = kept }
        if let usage {
            result["usage"] = ["prompt": usage.prompt, "cached": usage.cached, "completion": usage.completion]
        }
        return result
    }
}

func send(_ value: Object) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes)
    FileHandle.standardOutput.write(data + Data([10]))
}
do {
    if CommandLine.arguments.dropFirst().first == "--translate" {
        try translateRecording()
        exit(0)
    }
    let session = CommandLine.arguments.contains("--probe-only") ? nil : try Session()
    while let line = readLine() {
        guard let input = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object else {
            throw Failure("Bad input")
        }
        if let probe = input["probe"] as? Object {
            try send(try checkField(probe))
        } else if let session {
            try send(try await session.decide(input))
        } else {
            throw Failure("Model requests disabled")
        }
    }
} catch let e as Failure {
    try? send(["error": e.message])
    exit(2)
} catch HoloClient.HoloError.rateLimited {
    try? send(["error": "Rate limited. Retry later."])
    exit(2)
} catch HoloClient.HoloError.http(let status, let message) {
    try? send(["error": "Holo HTTP \(status): \(message.prefix(200))"])
    exit(2)
} catch {
    try? send(["error": "Holo service or protocol unavailable (\((error as NSError).code))"])
    exit(2)
}
