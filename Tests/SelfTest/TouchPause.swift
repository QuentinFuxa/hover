import AppKit
import Carbon.HIToolbox
import Foundation
@testable import DiveKit

/// `touchPauses`: the user's hand stops the task at once, and the task goes on once they let go. The user's events are built,
/// never posted, and Hover's own are caught before they reach the Mac.
@MainActor func touchPauseChecks() async {
    func scroll(_ dy: Double, phase: Int64 = 0, momentum: Int64 = 0) -> NSEvent {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(dy), wheel2: 0, wheel3: 0)!
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return NSEvent(cgEvent: e)!
    }
    func mouse(_ type: CGEventType, _ dx: Int64 = 0, _ dy: Int64 = 0) -> NSEvent {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .left)!
        e.setIntegerValueField(.mouseEventDeltaX, value: dx)
        e.setIntegerValueField(.mouseEventDeltaY, value: dy)
        return NSEvent(cgEvent: e)!
    }
    func key(_ code: CGKeyCode, _ type: CGEventType = .keyDown) -> NSEvent {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
        e.type = type
        return NSEvent(cgEvent: e)!
    }
    func at(_ event: NSEvent, _ t: Double) -> NSEvent {
        let e = event.cgEvent!
        e.timestamp = CGEventTimestamp(t * 1e9)
        return NSEvent(cgEvent: e)!
    }
    func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    func now() -> Double { ProcessInfo.processInfo.systemUptime }

    check(
        ["off", "0", "NO"].allSatisfy { TouchPause.Mode($0) == .off } && [nil, "on", "YES", "1"].allSatisfy { TouchPause.Mode($0) == .movement }
            && TouchPause.Mode("touch") == .contact, "on unless the user turns it off")

    /// An agent at work, its user's pauses short.
    func working(_ mode: TouchPause.Mode = .movement, quiet: Double = 0.3) -> Agent {
        let agent = Agent(executor: Executor())
        agent.running = true; agent.busy = true
        agent.executor.pause.mode = mode
        agent.executor.pause.quiet = quiet
        agent.executor.pause.holdsButton = { false }
        return agent
    }
    /// Whether these events, `gap` seconds apart, pause a task.
    func pauses(_ events: [NSEvent], gap: Double = 0.016, _ agent: Agent? = nil) -> Bool {
        let agent = agent ?? working()
        for (i, e) in events.enumerated() { agent.userInput(at(e, 100 + Double(i) * gap)) }
        return agent.executor.pause.paused
    }

    // What counts, and what does not.
    let swipe = (0..<8).map { _ in mouse(.mouseMoved, 7, 2) }
    check(!pauses((0..<40).map { mouse(.mouseMoved, $0 % 2, 0) }), "a hand that rests and trembles does not pause")
    check(!pauses((0..<30).map { _ in mouse(.mouseMoved, 2, 1) }, gap: 0.1), "nor a finger that drifts slowly")
    check(!pauses([scroll(0, phase: 128), scroll(0, phase: 128)]), "nor two fingers that rest, seen as the start of a scroll")
    check(!pauses((0..<30).map { _ in scroll(40, momentum: 2) }), "nor what is left of an earlier scroll")
    check(!pauses([key(56, .flagsChanged), key(56, .flagsChanged)]), "nor a modifier alone")
    check(pauses(swipe), "a clear movement pauses")
    check(pauses([scroll(12, phase: 1), scroll(14, phase: 2), scroll(16, phase: 2)]), "so does a scroll")
    check(pauses([mouse(.leftMouseDown)]) && pauses([mouse(.rightMouseDown)]), "a click")
    check(pauses([key(0)]), "a key")
    check(!pauses(swipe + [key(0), mouse(.leftMouseDown)], working(.off)), "and nothing while the setting is off")
    let off = working(.off)
    _ = pauses(swipe, off)
    check(!off.executor.userInterrupted && off.executor.pause.count == 0, "off, a movement only delays clicks, as before")

    // Not while the task runs in the background, or while nothing runs.
    let idle = working(); idle.busy = false
    check(!pauses(swipe, idle), "no task, no pause")
    check(
        FingerTap.lands([(.stationary, false), (.began, false)]) && !FingerTap.lands([(.began, true), (.stationary, false), (.moved, false), (.ended, false)]),
        "a finger that lands counts; a palm, or a finger that was there before, does not")

    // The user lets go: the task goes on after the quiet time, not before, and not while a button is down.
    do {
        let agent = working(), touch = agent.executor.pause
        var told: [Bool] = []
        agent.onPause = { told.append($0) }
        let start = now()
        touch.touched()
        await pause(0.2)
        touch.touched()
        await touch.over()
        let waited = now() - start
        check(waited >= 0.5 && waited < 1.5 && told == [true, false], "it goes on 0.3 s after the last touch, told once: \(waited) s, \(told)")
        touch.holdsButton = { true }
        touch.touched()
        await pause(0.6)
        check(touch.paused, "a button that is held is a hand that has not let go")
        touch.holdsButton = { false }
        await touch.over()
        check(!touch.paused, "then it is released")
        touch.typesPassword = { true }
        touch.touched()
        await pause(0.8)
        check(touch.paused, "a password that is being typed is a hand that has not let go, though its keys are hidden")
        touch.typesPassword = { false }
        await touch.over()
        check(!touch.paused, "once its field is closed the task goes on")
        touch.typesPassword = { true }
        touch.passwordTime = 0.5
        touch.touched()
        let asked = now()
        await touch.over()
        check(now() - asked < 2, "a password field left open does not block the task")
        touch.typesPassword = { false }
        touch.touched()
        let waiting = Task { await touch.over() }
        let stopped = now()
        waiting.cancel()
        await waiting.value
        check(now() - stopped < 0.2, "a task that is stopped does not wait for the pause")
        touch.answered()
        let seen = touch.count
        check(!touch.paused && !touch.touched() && !touch.acted(since: 0), "a yes is not a takeover, nor is the click that said it")
        await pause(0.2)
        check(!touch.touched(moving: true) && touch.touched() && touch.acted(since: seen), "after it the pointer may leave; a click is a takeover")
        await touch.over()
    }

    // Hover's own events, as they would leave: nothing goes on, and nothing stays down.
    let before = InputDriver.reached
    defer { InputDriver.reached = before }
    var sent: [UInt32] = []
    InputDriver.reached = { if let type = UInt32($0.dropFirst("event ".count)) { sent.append(type) } }
    /// Runs `act`, lets the user in after `after` seconds, and gives what was sent before and after that.
    func interrupted(after: Double, _ input: InputDriver, _ act: @escaping @MainActor () async throws -> Void) async -> (
        before: [UInt32], after: [UInt32], threw: Bool
    ) {
        sent = []
        let job = Task { @MainActor in
            do { try await act(); return false } catch { return true }
        }
        await pause(after)
        let first = sent
        input.halted = true
        let threw = await job.value
        await pause(0.05)
        let result = (before: first, after: Array(sent.dropFirst(first.count)), threw: threw)
        input.halted = false
        return result
    }
    let left = (down: CGEventType.leftMouseDown.rawValue, up: CGEventType.leftMouseUp.rawValue, drag: CGEventType.leftMouseDragged.rawValue)
    do {
        let input = InputDriver()
        let far = CGPoint(x: input.pointer.x + 900, y: input.pointer.y + 500)
        let drag = await interrupted(after: 0.45, input) { try await input.drag(from: input.pointer, to: far) }
        check(drag.before.contains(left.down) && drag.before.contains(left.drag), "the drag was under way: \(drag.before.count) events")
        check(drag.after == [left.up] && drag.threw && !input.holdsAnything, "a drag stops where it is, its button goes up: \(drag.after)")
        let move = await interrupted(after: 0.05, input) { await input.move(to: far, speed: .deliberate) }
        check(!move.before.isEmpty && move.after.isEmpty, "a movement stops: \(move.after)")
        let wheel = await interrupted(after: 0.1, input) { await input.scroll(pixelsDown: 3000, right: 0) }
        check(!wheel.before.isEmpty && wheel.after.isEmpty, "a scroll stops: \(wheel.after)")
        let keys = await interrupted(after: 0.2, input) { try await input.press(["down"], count: 20) }
        let downs = (keys.before + keys.after).filter { $0 == CGEventType.keyDown.rawValue }.count
        let ups = (keys.before + keys.after).filter { $0 == CGEventType.keyUp.rawValue }.count
        check(
            keys.threw && downs == ups && downs < 5 && !keys.after.contains(CGEventType.keyDown.rawValue), "a repeated key stops, up: \(downs) down, \(ups) up")
        let shifted = await interrupted(after: 0.05, input) {
            try input.hold("shift"); try input.hold("left"); await pause(0.1)
        }
        check(shifted.after.contains(left.up) && shifted.after.count == 2 && !input.holdsAnything, "what was held goes up: \(shifted.after)")
        input.halted = true
        check((try? input.hold("shift")) == nil && !input.holdsAnything, "and nothing goes down again")
        input.halted = false
        if !IsSecureEventInputEnabled() {  // a password field somewhere on this Mac: typing is refused, whatever the test
            let text = String(repeating: "All work and no play. ", count: 60)
            let typed = await interrupted(after: 0.35, input) { try await input.type(text) }
            let events = typed.before.count + typed.after.count
            check(typed.threw && typed.after.isEmpty && !typed.before.isEmpty && events < text.count / 8, "a text stops where it is: \(events) events")
        }
    }

    // A line chosen before the user's hand is dropped. The hand that says yes is no takeover, and a touch is no yes.
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), displayID: 0)
    func confirmed(_ answer: Bool) async -> (lines: [String], report: String) {
        let agent = working()
        var reached: [String] = []
        InputDriver.reached = nil  // the question itself runs; what follows it is caught
        agent.executor.onConfirm = { _, _ in
            InputDriver.reached = { reached.append($0) }
            for e in swipe { agent.userInput(e) }
            await pause(0.1)
            return answer
        }
        let batch = await agent.executor.run(["confirm 2500 500,500 Send", "click 500,500"], on: frame, step: 1)
        return (reached, batch.report)
    }
    let no = await confirmed(false), yes = await confirmed(true)
    check(no.lines.isEmpty, "a touch is not a yes: \(no)")
    check(yes.lines.contains("click 500,500"), "the hand that said yes does not stop the click: \(yes)")
    do {
        let agent = working()
        var reached: [String] = []
        InputDriver.reached = { reached.append($0) }
        for e in swipe { agent.userInput(e) }
        _ = await agent.executor.run(["scroll 200"], on: frame, step: 0)
        check(reached == ["scroll 200"] && !agent.executor.pause.paused, "the user's own command waits for their hand, then goes: \(reached)")
    }

    // The whole loop: Holo answers from the screen before the user's hand. Nothing of it runs, and Holo looks again.
    for words in [nil, "the blue one"] as [String?] {
        let agent = working()
        _ = agent.connect("offline")
        agent.settings.thinking = "off"
        agent.inBrowser = { false }
        var ran: [String] = [], asked: [[Message]] = [], looks = 0
        agent.executor.standIn = { ran.append($0) }
        agent.look = { _ in
            looks += 1; return frame
        }
        let outcome = await agent.workLoop("Open the green folder", gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { history in
            asked.append(history)
            let first = asked.count == 1
            if first {
                for e in swipe { agent.userInput(e) }
                if let words { agent.steer(words) }  // said while they hold the pad
            }
            return AsyncThrowingStream { stream in
                stream.yield(
                    .toolCall(
                        first
                            ? .init(id: "1", name: "hotkey", arguments: #"{"keys": ["cmd", "o"]}"#)
                            : .init(id: "2", name: "answer", arguments: #"{"content": "It is open."}"#)))
                stream.finish()
            }
        }
        let last = asked.last?.last?.closingText ?? ""
        check(ran.isEmpty && looks == 1 && asked.count == 2, "nothing ran, one new look: \(ran), \(looks) looks, \(asked.count) calls")
        check(last.contains(TouchPause.note) && (words.map(last.contains) ?? true), "Holo is told why, and what was said meanwhile: \(last.suffix(160))")
        if case .answered("It is open.") = outcome {} else { check(false, "the task goes on by itself: \(outcome)") }
    }

    // The code of a tool Holo made: a touch between two of its actions stops it there, and it cannot take the second one as done.
    // The hand that allows an address is no takeover: the code goes on.
    for (code, touched) in [
        (#"hover.hotkey({keys: ["cmd", "o"]}); try { hover.hotkey({keys: ["cmd", "n"]}) } catch (e) {} return "both done""#, true),
        (#"try { hover.fetch_url({url: "http://localhost/"}) } catch (e) {} hover.hotkey({keys: ["cmd", "o"]}); return "both done""#, false),
    ] {
        let agent = working()
        _ = agent.connect("offline")
        agent.settings.thinking = "off"
        agent.settings.makesTools = true
        agent.settings.taskEvidence = false  // it asks which app is in front
        agent.inBrowser = { false }
        agent.pictures = { frame }
        var ran: [String] = [], asked: [[Message]] = [], questions = 0
        agent.executor.standIn = {
            ran.append($0)
            if touched { for e in swipe { agent.userInput(e) } }
        }
        agent.reviewSite = { _ in
            questions += 1
            for e in swipe { agent.userInput(e) }
            return true
        }
        agent.look = { _ in frame }
        let make = ToolSandbox.json(["name": "open_both", "description": "Opens both", "code": code])
        _ = await agent.workLoop("Open the green folder", gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { history in
            asked.append(history)
            let first = asked.count == 1
            return AsyncThrowingStream { stream in
                stream.yield(
                    .toolCall(
                        first ? .init(id: "1", name: "create_tool", arguments: make) : .init(id: "2", name: "answer", arguments: #"{"content": "Done."}"#)))
                stream.finish()
            }
        }
        let told = asked.last?.last { $0.role == .tool }?.text ?? ""
        check(ran.count == 1 && questions == (touched ? 0 : 1), "a tool's code, touched \(touched): ran \(ran), \(questions) questions")
        check(
            touched ? told.contains(TouchPause.notDone) && told.contains("Before that, 1 of") && !told.contains("both done") : told.contains("both done"),
            "Holo is told what the code did, touched \(touched): \(told)")
        await agent.executor.pause.over()
    }
}
