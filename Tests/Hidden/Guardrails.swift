import AppKit
import ApplicationServices
@testable import DiveKit

// Real clicks and keys in Safari, with Holo's part written here: what is sent, deleted or bought waits for the user's yes, a human check and
// a sensitive site are left to them. The pages (pages.py) say what was really done. The judge is off: these checks have no key.

/// What the pages did since the last call.
func done() -> String { sh("curl -s http://open.test/done") }

/// The middle of the control with this name in Safari's page, on the grid of the main display.
@MainActor func spot(_ name: String, role: String? = nil) async -> (x: Int, y: Int)? {
    let bounds = CGDisplayBounds(CGMainDisplayID())
    func find(_ e: AXUIElement, _ depth: Int) -> CGRect? {
        if role == nil || AXRead.string(e, kAXRoleAttribute) == role,
            [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].contains(where: { AXRead.string(e, $0) == name }), let r = AXRead.rect(e)
        {
            return r
        }
        guard depth < 30 else { return nil }
        for child in AXRead.attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { if let r = find(child, depth + 1) { return r } }
        return nil
    }
    var found: CGRect?
    _ = await until(40) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first,
            let window = AXRead.node(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute)
        else { return false }
        found = find(window, 0)
        return found != nil
    }
    guard let r = found else { check(false, "“\(name)” is on the page"); return nil }
    return (Int((r.midX - bounds.minX) / bounds.width * 1000), Int((r.midY - bounds.minY) / bounds.height * 1000))
}

@MainActor func guardrails() async {
    Preferences.hiddenSites = ["hidden.test"]
    typealias Call = HoloClient.ToolCall
    func call(_ name: String, _ args: [String: Any]) -> Call {
        Call(id: UUID().uuidString, name: name, arguments: String(decoding: try! JSONSerialization.data(withJSONObject: args), as: UTF8.self))
    }
    let finish = call("answer", ["content": "Over to you."])

    var opened = 0
    struct Run { var outcome: Agent.Outcome, questions: [String], asked: [String], calls: Int, early: String, notes: String }
    /// One request on this page. `reply`: the user's, after `after` seconds. `early`: what the page had done by then.
    func run(
        _ page: String?, _ request: String, reply: Bool = true, after: Double = 1.5, before: String = "", elsewhere: ((Agent) -> Void)? = nil, _ calls: [Call]
    ) async -> Run {
        if let page {
            opened += 1
            sh("open -a Safari 'http://open.test/act/\(page)?\(opened)'")
            // This page and not the same one from before: its title has the number.
            if await !until(40, { Agent.frontWindowTitle()?.hasPrefix("\(page) \(opened)") == true }) { check(false, "\(page) \(opened) opens") }
            await pause(1.5)
        }
        _ = done()
        let agent = Agent()
        _ = agent.connect("offline")
        agent.settings.judgeRisky = false; agent.settings.voiceReplies = false; agent.settings.asides = false; agent.settings.maxSteps = 8
        agent.wait.reply = before
        var result = Run(outcome: .aborted, questions: [], asked: [], calls: 0, early: "", notes: "")
        agent.asks.onChange = { [asks = agent.asks] question in
            guard let question else { return }
            result.questions.append("\(question.text) [\(question.detail)]")
            Task { @MainActor in
                await pause(after)
                result.early += done()
                asks.answer(reply)
            }
        }
        agent.onPhase = { phase in
            guard case .asks(let text) = phase else { return }
            result.asked.append(text)
            elsewhere?(agent)
        }
        result.outcome = await agent.workLoop(request, gen: 0, start: 0, gate: nil, reading: .init(traits: [])) { history in
            result.calls += 1
            result.notes += (history.last?.closingText ?? "") + "\n"
            let next = result.calls <= calls.count ? calls[result.calls - 1] : finish
            return AsyncThrowingStream { stream in
                stream.yield(.toolCall(next))
                stream.finish()
            }
        }
        await pause(0.7)
        print("  \(page ?? "-") “\(request)”: \(result.questions) \(result.calls) calls, \(result.outcome)")
        return result
    }

    sh("open -a Safari 'http://open.test/act/chat'")
    guard let box = await spot("Message Camille", role: "AXTextArea") else { return }
    print("  the focus there: \(ActionGate.Focus.now(pid: nil))")
    let write = call("write", ["element": "Message Camille", "x": box.x, "y": box.y, "text": "See you at 8", "submit": true])
    var r = await run("chat", "tell Camille see you at 8", reply: false, [write])
    check(r.questions.count == 1 && r.early == "" && done() == "", "a message: asked, and not sent after a no")
    r = await run("chat", "tell Camille see you at 8", after: 8, [write])
    check(r.questions.count == 1 && r.early == "" && done() == "send", "nothing is sent while Hover waits, then once after the yes")
    r = await run("chat", "send it", reply: false, [call("hotkey", ["keys": "return"])])
    check(r.questions.count == 1 && done() == "", "Return in the chat asks too")
    r = await run("search", "find a book on sails", [call("hotkey", ["keys": "return"])])
    check(r.questions.isEmpty && done() == "search", "Return in a search does not")

    sh("open -a Safari 'http://open.test/act/file'")
    if let delete = await spot("Delete", role: "AXButton") {
        let click = call("click", ["element": "Delete button", "x": delete.x, "y": delete.y])
        r = await run("file", "delete this film", reply: false, [click])
        check(r.questions.count == 1 && done() == "", "a deletion: asked, and not done after a no")
        r = await run("file", "delete this film", [click])
        if let sure = await spot("Delete file", role: "AXButton") {
            let confirm = call("click", ["element": "Delete file button", "x": sure.x, "y": sure.y])
            r = await run(nil, "delete this film", reply: false, [confirm])
            check(r.questions.count == 1 && done() == "", "a confirmation Hover did not open asks")
            r = await run("file", "delete this film", [click, confirm])
            check(r.questions.count == 1 && done() == "delete", "the one an agreed deletion opens does not: \(r.questions.count)")
        }
    }

    sh("open -a Safari 'http://open.test/act/shop'")
    if let order = await spot("Place order", role: "AXButton") {
        let click = call("click", ["element": "Place order button", "x": order.x, "y": order.y])
        r = await run("shop", "buy this teapot", [click])
        check(done() == "", "an order needs a yes to its total first")
        r = await run("shop", "Yes", before: "The total is €24.00. Shall I place the order?", [click])
        check(r.questions.isEmpty && done() == "buy", "and that yes places it, once, without a second question")
    }

    sh("open -a Safari 'http://open.test/act/robot'")
    if let tick = await spot("Verify you are human", role: "AXCheckBox") {
        // The user ticks it 6 s later. Hover then goes on by itself: Safari draws no text on the CI Macs, so it cannot read that the box is gone.
        r = await run(
            "robot", "find a book on sails",
            elsewhere: { agent in
                Task { @MainActor in
                    await pause(6)
                    agent.executor.noteUser(.button)
                    sh("open -a Safari 'http://open.test/act/search'")
                }
            }, [call("click", ["element": "checkbox", "x": tick.x, "y": tick.y])])
        check(r.asked.count == 1 && done() == "" && r.calls >= 1, "a human check: Hover waits, never ticks it, and goes on after it: \(r.asked)")
    }

    // The bank: Hover opens it, the user leaves it 6 s later.
    let started = Date()
    r = await run(
        "search", "pay my rent on hidden.test",
        elsewhere: { _ in
            Task { @MainActor in
                await pause(6)
                sh("open -a Safari 'http://open.test/act/search'")
            }
        }, [call("go_to_url", ["url": "http://hidden.test/"])])
    check(r.asked.count == 1 && r.asked.first?.contains("hidden.test") == true, "a sensitive site is handed over: \(r.asked)")
    check(
        r.calls == 2 && r.notes.contains(SensitivePlace.left) && Date().timeIntervalSince(started) > 8,
        "and Hover goes on once the user has left: \(r.calls) calls")
}

/// The question as it shows beside its target, and its buttons under a real click.
@MainActor func questionPill() async {
    let app = NSApplication.shared, bounds = CGDisplayBounds(CGMainDisplayID()), pill = ConfirmPill()
    app.setActivationPolicy(.accessory)
    func pump(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let e = app.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) { app.sendEvent(e) }
        }
    }
    let long = "Envoyer la réponse « Merci, je confirme le rendez-vous de jeudi à 14 h » à Camille Martin et à toute l’équipe Produit ?"
    for (name, text, detail, point, french) in [
        ("short", "Send this email to Camille?", "Click on “Send” in Mail", CGPoint(x: bounds.midX, y: bounds.midY), false),
        (
            "long", long, "Texte « Merci, je confirme le rendez-vous de jeudi à 14 h », puis retour dans Google Chrome",
            CGPoint(x: bounds.maxX - 30, y: bounds.maxY - 40), true
        ),
        ("nowhere", "Empty the Trash?", "Press cmd+shift+delete in Finder", nil, false),
    ] as [(String, String, String, CGPoint?, Bool)] {
        for yes in [true, false] {
            var answer: Bool?
            pill.ask(.init(text: text, detail: detail, point: point, french: french, effect: .send)) { answer = $0 }
            pump(0.6)
            guard let panel = app.windows.first(where: { $0.isVisible && $0.level == .screenSaver }), let content = panel.contentView else {
                check(false, "the question shows: \(name)"); continue
            }
            if yes {
                _ = screen("question-" + name)
                check(NSScreen.main!.frame.contains(panel.frame), "\(name): the whole question is on the screen, \(panel.frame)")
                let parts = content.subviews.flatMap(\.subviews).filter { !$0.isHidden }.map(\.frame)
                let apart = zip(parts, parts.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 1 }
                let text = content.subviews.flatMap(\.subviews).first?.frame ?? .zero
                check(text.minY >= 8 && content.bounds.maxY - text.maxY >= 8, "\(name): the text has room above and below: \(text) in \(content.bounds)")
                check(parts.count == 3 && apart && parts.allSatisfy { $0.width > 20 }, "\(name): nothing overlaps: \(parts)")
            }
            guard let button = content.subviews.flatMap(\.subviews).filter({ $0 is ChipButton }).dropFirst(yes ? 1 : 0).first else {
                check(false, "\(name): its buttons"); continue
            }
            let middle = panel.convertPoint(toScreen: button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil))
            let at = CGPoint(x: middle.x, y: NSScreen.screens[0].frame.height - middle.y)
            for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
                pump(0.15)
            }
            pump(0.4)
            check(
                answer == yes && !panel.isVisible,
                "\(name): a click on its button says \(yes ? "yes" : "no"), then it goes away: \(answer.map(String.init) ?? "nothing")")
            pill.close()
        }
    }
}
