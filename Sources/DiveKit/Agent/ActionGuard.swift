import AppKit
import ApplicationServices

/// Holds an action with an effect (ActionGate) until the user agrees to it. Every way to act passes here just before it runs: clicks,
/// drags, keys, typed text, addresses, instant commands and scripts, on the screen and in background mode.
///
/// One yes covers one action. Three times the question would repeat what the user has just answered, and only then it is not asked:
/// the order after the yes to its total (OrderGate, decided by the caller), the message after the yes to Hover's own "Shall I send
/// it?", and the confirmation that an agreed action itself opens ("Empty the Trash?").
@MainActor public final class ActionGuard {
    public let asks = UserAsk()

    struct Action {
        let tool: String
        let deed: ActionGate.Deed
        var reading: ActionGate.Reading
        /// Holo's verdict on a click, asked for while the pointer travelled.
        var verdict: RiskJudge.Verdict?
        /// Judged or not, this one needs an answer and has none.
        var unjudged = false
        /// Where it lands, on the 0–1000 grid.
        var point: (x: Double, y: Double)?
        /// Where a drag takes what it drops at `point`.
        var from: (x: Double, y: Double)?
        var focus: ActionGate.Focus?
        /// The call clicks that field first.
        var clicksFocus = false
        /// In a dialog, read only when it matters.
        var inDialog: () -> Bool = { false }
    }

    /// The task around the action.
    struct Scene {
        let request: String
        /// The user's yes to Hover's question whether to send.
        var agreedToSend = false
        let app: String?
        let frame: Frame
        var background = false
        /// Nil when there is nobody to judge.
        var judge: ((_ action: String, _ crop: Data) async -> RiskJudge.Verdict?)?
        /// Shows and says that Hover waits.
        var announce: (UserAsk.Question) -> Void = { _ in }
        /// Brings the app back to the front if the answer took it away, then the screen as it is.
        var again: () async -> Frame? = { nil }
        /// Closes the menu the action is in, when it would take the keys of the answer.
        var closes: () async -> Void = {}
        /// Opens it again after a yes, on the same thing, then the screen as it is.
        var reopens: () async -> Frame? = { nil }
        /// What must be the same after the answer: the app and the window.
        var place: () -> String = { "" }
        var log: (_ event: String, _ ms: Int?, _ fields: [String: Any]) -> Void = { _, _, _ in }
    }

    enum Outcome: Equatable {
        case go
        /// The user said yes: what was planned after it is older than their answer.
        case agreed
        case held(String)
        /// Tried again after a no: Holo is looking for another way to do it.
        case insists
        case humanCheck
    }

    private var declined: Set<ActionGate.Effect> = []
    private var sendUsed = false
    private var opened: (effect: ActionGate.Effect, at: TimeInterval)?

    /// Something else was done without a question: a dialog that opens now is not the confirmation of what was agreed.
    func passed() { opened = nil }
    /// A new request.
    func begin() { declined = []; sendUsed = false; opened = nil }
    /// The user spoke: what they refused may be wanted now.
    func heard() { declined = [] }

    /// Where the keys go. A self-test sets it.
    var focus: (pid_t?) -> ActionGate.Focus = { ActionGate.Focus.now(pid: $0) }
    /// What macOS says is at a point. A self-test sets it.
    var labels: (CGPoint) -> [String] = { point in
        guard let element = AXTarget.element(at: point) else { return [] }
        return [AXRead.string(element.ref, kAXSubroleAttribute) == "AXTrashDockItem" ? "Trash" : "", element.name]
    }

    /// What a call other than a checked click does.
    func read(
        _ tool: String, lines: [String], args: [String: Any] = [:], witness: ClickWitness? = nil, frame: Frame, pid: pid_t? = nil, mail: Bool = false,
        app: String? = nil, window: String = ""
    ) async -> Action {
        var action = Action(tool: tool, deed: .press(""), reading: .free)
        let element = args["element"] as? String ?? ""
        for (index, line) in lines.enumerated() {
            guard case .success(let command)? = CommandParser.parse(line) else { continue }
            let before = action
            switch command {
            case .url(let address):
                action = Action(tool: tool, deed: .open(address), reading: ActionGate.address(address))
            case .drag(let x0, let y0, let x, let y):
                let written = await ClickGuard.words { [jpeg = frame.jpeg] in ClickGuard.text(at: x, y, in: jpeg) }
                let trash = (labels(frame.point(x, y)) + [written]).contains(where: ActionGate.isTrash)
                action = Action(tool: tool, deed: .drop, reading: trash ? .asks(.delete) : .free, point: (x, y), from: (x0, y0))
            case .click(let x?, let y?, .left, _, _):
                action = await click(tool, x: x, y: y, element: element, witness: witness, frame: frame, app: app, window: window)
            case .press, .type, .typeReplacing, .typeAppending:
                // The keys left in this call, in the field the click has put the focus in.
                let rest = Array(lines[index...])
                guard ActionGate.matters(rest) else { return action }
                let there = action.focus ?? focus(pid)
                let text =
                    lines.contains { $0.hasPrefix("type ") || $0.hasPrefix("replacetext ") || $0.hasPrefix("appendtext ") } ? args["text"] as? String : nil
                let breaks = LineBreak.kind(app: app, window: window, field: [there.label]) == .full
                let keys = ActionGate.keys(rest, in: there, mail: mail, breaksLines: breaks)
                // Nothing to say of the keys: what the click does is the question.
                if keys == .free, action.reading != .free { return action }
                let reading = action.reading.and(keys)
                let pressed = rest.compactMap { $0.hasPrefix("press ") ? String($0.dropFirst(6)) : nil }.joined(separator: ", ")
                let centre = there.frame.flatMap { frame.grid(CGPoint(x: $0.midX, y: $0.midY)) }.map { (x: Double($0.x), y: Double($0.y)) }
                return Action(
                    tool: tool, deed: text.map { .type($0) } ?? .press(pressed), reading: reading, point: action.point ?? centre, focus: there,
                    clicksFocus: action.focus != nil,
                    inDialog: { there.inDialog })
            default: continue
            }
            if case .asks = action.reading { return action }
            // What was in doubt stays so when the next line is harmless.
            if action.reading == .free, before.reading != .free { action = before }
        }
        return action
    }

    /// A click nobody has checked: the one a write starts with, or a script's.
    private func click(
        _ tool: String, x: Double, y: Double, element: String, witness: ClickWitness?, frame: Frame, app: String?, window: String
    ) async -> Action {
        var action = Action(tool: tool, deed: .click(element), reading: .free, point: (x, y))
        if let witness {
            action.focus = ActionGate.Focus.of(witness.ref, app: NSRunningApplication(processIdentifier: witness.identity.pid))
            action.inDialog = { ActionGate.Focus.surroundings(of: witness.ref).dialog }
            guard !witness.identity.isField, witness.identity.role != "AXComboBox" else { return action }
        } else if tool == "write" {
            action.focus = ActionGate.Focus(
                kind: ActionGate.Focus.field(role: "AXTextField", subrole: "", names: [element], window: window, app: app, page: true, browser: true),
                label: element, oneLine: false)
        }
        let written = await ClickGuard.words { [jpeg = frame.jpeg] in ClickGuard.text(at: x, y, in: jpeg) }
        let name = [witness?.identity.label, written, element].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        // The words in a field are the user's: only a plain button name is worth a look when a write says it is a field.
        if tool == "write" ? (written.map { $0.count < 24 && HoloTools.isRisky($0) } ?? false) : name.isEmpty || ActionGate.mayMatter(name) {
            action = Action(
                tool: tool, deed: .click(name), reading: .unsure(action: "click: " + (name.isEmpty ? "the marked element" : name)), point: (x, y),
                focus: action.focus,
                inDialog: action.inDialog)
        }
        return action
    }

    /// Lets an action go, or asks and waits.
    func weigh(_ action: Action, _ scene: Scene) async -> Outcome {
        let confirms = opened
        if !["wait", "scroll", "move_to", "hover", "zoom", "center", "point_at", ScreenMarks.tool].contains(action.tool) { opened = nil }
        var effect: ActionGate.Effect?, verdict = action.verdict
        switch action.reading {
        case .free: return .go
        case .asks(let known): effect = known
        case .unsure(let what):
            if verdict == nil, !action.unjudged { verdict = await judge(what, action, scene) }
            effect = verdict?.effect
        }
        guard !Task.isCancelled else { return .held(ActionGate.declined) }
        switch effect {
        case .some(.none): return .go
        case .humanCheck: return .humanCheck
        case let known?:
            guard !declined.contains(known) else { return .insists }
            if known == .send, scene.agreedToSend, !sendUsed { sendUsed = true; return .go }
            if let confirms, confirms.effect == known, ProcessInfo.processInfo.systemUptime - confirms.at < 60, action.inDialog() { return .go }
        case nil: break
        }
        // Code knows the effect, Holo knows the names: "Send this email to Camille?"
        if case .asks = action.reading, verdict == nil { verdict = await judge(Self.told(action), action, scene) }
        guard !Task.isCancelled else { return .held(ActionGate.declined) }

        let french = HumanCheck.ask(scene.request).french
        let words = ActionGate.question(effect, asked: verdict?.question, action.deed, app: scene.app, french: french)
        // The user is looking at another app.
        let text = [scene.background ? scene.app : nil, words.text].compactMap(\.self).joined(separator: french ? " : " : ": ")
        let question = UserAsk.Question(
            text: text, detail: words.detail, point: scene.background ? nil : action.point.map { scene.frame.point($0.x, $0.y) }, french: french,
            effect: effect)
        let place = scene.place(), before = await scene.again() ?? scene.frame, started = ProcessInfo.processInfo.systemUptime
        await scene.closes()
        guard !Task.isCancelled else { return .held(ActionGate.declined) }
        scene.announce(question)
        scene.log("guardrailAsked", nil, ["effect": effect?.rawValue ?? "unknown", "tool": action.tool, "text": words.text, "detail": words.detail])
        let answer = await asks.ask(question)
        scene.log("guardrailAnswered", Int((ProcessInfo.processInfo.systemUptime - started) * 1000), ["answer": "\(answer)"])
        switch answer {
        case .no:
            if let effect { declined.insert(effect) }
            return .held(ActionGate.declined)
        case .words: return .held(ActionGate.otherWords)
        case .nobody: return .held(ActionGate.unanswered)
        case .yes: break
        }
        // The answer may have taken a while: only the action they agreed to, on the thing they saw.
        func stands(_ now: Frame?) -> Bool {
            Self.same(place, scene.place()) && same(action, seen: scene.frame, before: before, now: now, background: scene.background)
        }
        var kept = stands(await scene.again())
        if !kept, !Task.isCancelled, let open = await scene.reopens() { kept = stands(open) }
        guard !Task.isCancelled else { return .held(ActionGate.declined) }
        guard kept else { return .held(ActionGate.moved) }
        if let effect { opened = action.inDialog() ? nil : (effect, ProcessInfo.processInfo.systemUptime) }
        return .agreed
    }

    private func judge(_ what: String, _ action: Action, _ scene: Scene) async -> RiskJudge.Verdict? {
        guard let judge = scene.judge, let crop = RiskJudge.crop(scene.frame.jpeg, x: action.point?.x, y: action.point?.y) else { return nil }
        return await judge(what, crop)
    }

    private static func told(_ action: Action) -> String {
        switch action.deed {
        case .click(let label): return "click: " + label
        case .press(let keys): return "press " + keys + (action.focus?.described ?? "")
        case .type: return "press return" + (action.focus?.described ?? "")
        case .drop: return "drop what it drags here"
        case .open(let address): return "open " + String(address.prefix(200))
        }
    }

    /// The target is still there: around a click the picture is the one Holo saw, or the one with the pointer on it, and keys still go
    /// to the same field.
    private func same(_ action: Action, seen: Frame, before: Frame, now: Frame?, background: Bool) -> Bool {
        if let there = action.focus, !action.clicksFocus {
            guard !background else { return true }
            let here = focus(nil)
            return here.kind == there.kind && here.label == there.label && here.defaultButton == there.defaultButton
        }
        guard let point = action.point, asks.standIn == nil || now != nil else { return true }  // a self-test has no screen to look at again
        guard let now, now.displayID == seen.displayID else { return false }
        // What a drag takes must be the same too: a list may have moved by one line meanwhile.
        return [point, action.from].compactMap { $0 }.allSatisfy { at in
            [seen, before].contains { !ClickGuard.moved(seen: $0, now: now, x: at.x, y: at.y) }
        }
    }

    /// The same app and window. Counters in a title change by themselves: "(3) Inbox".
    static func same(_ a: String, _ b: String) -> Bool {
        func plain(_ s: String) -> String { String(s.unicodeScalars.filter { $0.properties.isAlphabetic }) }
        return plain(a) == plain(b)
    }
}
