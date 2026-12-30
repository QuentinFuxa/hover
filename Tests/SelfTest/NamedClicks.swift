import AppKit
import Foundation
@testable import DiveKit
#if !os(macOS)
    import MacCompat
#endif

private func control(
    _ name: String, _ x: CGFloat, _ y: CGFloat, w: CGFloat = 100, h: CGFloat = 30, role: String = "AXButton", subrole: String = "", enabled: Bool = true
) -> AXElement {
    AXElement(
        ref: AXUIElementCreateSystemWide(), role: role, subrole: subrole, name: name, frame: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h),
        pid: 1, enabled: enabled, actions: ["AXPress"])
}

/// `click_named` clicks one control of that exact name, or none.
func namedClickChoice() {
    let window = CGRect(x: 0, y: 0, width: 1000, height: 800)
    func pick(_ name: String, _ controls: [AXElement]) -> AXElement? {
        guard case .one(let found) = NamedClick.pick(name, among: controls, shown: window) else { return nil }
        return found
    }
    func why(_ name: String, _ controls: [AXElement]) -> (String, Bool)? {
        guard case .not(let reason, let waits) = NamedClick.pick(name, among: controls, shown: window) else { return nil }
        return (reason, waits)
    }
    let go = control("Directions", 200, 100), other = control("Nearby", 200, 200)
    check(pick("Directions", [other, go])?.center == go.center, "the control with this name")
    check(pick("directions button", [other, go])?.center == go.center, "whatever its case, and with its kind")
    check(pick("Export", [control("Export…", 100, 100)]) != nil && pick("Export…", [control("Export", 100, 100)]) != nil, "with or without its dots")
    check(pick("Direction", [go]) == nil && pick("Get directions", [go]) == nil, "a name that is only close is not it")
    check(why("Directions", [other])?.1 == true, "one that is missing may still come")
    check(why("Directions", [go, control("Directions", 700, 500)])?.0.contains("2 controls") == true, "two of them: not a guess")
    check(why("Directions", [go, control("Directions", 200, 3000)]) != nil, "nor when the second is out of view")
    check(why("Directions", [control("Directions", 200, 3000)])?.0.contains("out of view") == true, "nor one that nobody can see")
    check(why("Directions", [control("Directions", 200, 100, enabled: false)])?.1 == true, "a disabled one may wake up")
    for box in [control("Wi-Fi", 100, 100, role: "AXCheckBox"), control("Wi-Fi", 100, 100, subrole: "AXSwitch")] {
        check(why("Wi-Fi", [box])?.1 == false, "a box or a switch: its state must be seen first")
    }
    let link = control("Invoices", 200, 100, w: 60, h: 20, role: "AXLink"), row = control("Invoices", 200, 100, w: 400, h: 40, role: "AXRow")
    check(pick("Invoices", [row, link])?.role == "AXLink" && pick("Invoices", [link, row])?.role == "AXLink", "a row and its link are one target: the link")
    check(pick("Invoices", [link, link])?.role == "AXLink", "the same place listed twice is one target")
    let item = control("Scientific", 200, 100, w: 300, h: 24, role: "AXMenuItem")
    check(NamedClick.aim(item) == CGPoint(x: 98, y: 100), "a line of a menu is clicked on its words, not in its middle")
    check(NamedClick.aim(control("Scientific", 200, 100, w: 300, h: 24)) == CGPoint(x: 200, y: 100), "a button in its middle")
    for name in ["Send", "Delete", "Place order", "OK", "Supprimer"] { check(NamedClick.needsLook(name), "“\(name)” is seen before it is clicked") }
    for name in ["Directions", "Notifications", "New Folder", "Réglages"] { check(!NamedClick.needsLook(name), "“\(name)” can be clicked by its name") }
}

/// The whole step: Holo opens something and names what it will click there.
@MainActor func namedClickTasks() async {
    func screen(_ words: String?, x: CGFloat = 200, y: CGFloat = 100) -> Frame {
        let w = 1000, h = 800
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        if let words {
            NSColor.black.setFill()
            NSRect(x: x - 90, y: CGFloat(h) - y - 24, width: 180, height: 48).fill()
            (words as NSString).draw(
                at: NSPoint(x: x - 70, y: CGFloat(h) - y - 14), withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.white])
        }
        NSGraphicsContext.restoreGraphicsState()
        return Frame(
            jpeg: ScreenCapture.encodeJPEG(rep.cgImage!)!, pixelSize: CGSize(width: w, height: h), bounds: CGRect(x: 0, y: 0, width: w, height: h),
            displayID: 1)
    }
    let empty = screen(nil), ready = screen("Directions")
    let place = control("Directions", 200, 100)

    struct Run { var lines: [String] = [], told: [String] = [], looks = 0 }
    /// One reply of Holo's with these calls, then its answer. `shown`: the screen and what is on it at each look after the first.
    func run(
        _ calls: [(String, String)], from first: Frame, shown: @escaping (Int) -> (Frame, NamedClick.Found), request: String = "Get directions",
        patience: Double = 0.5, set: @escaping (Agent) -> Void = { _ in }
    ) async -> Run {
        let agent = Agent(executor: Executor())
        agent.running = true; agent.busy = true
        _ = agent.connect("offline")
        agent.settings.thinking = "off"
        agent.settings.judgeRisky = false
        agent.settings.taskEvidence = false  // it asks which app is in front
        agent.inBrowser = { false }
        agent.sensitivePlace = { _ in nil }
        agent.control = { _, _, _, _, _ in NativeClick(resolution: nil, witness: nil, correction: nil, blocked: false) }
        agent.executor.pause.typesPassword = { false }
        agent.namedPatience = { _ in patience }
        agent.namedIn = { 1 }
        final class Now: @unchecked Sendable { var looks = 0; var found: NamedClick.Found = .not("nothing yet.", waits: true) }
        let now = Now()
        var out = Run()
        let next: @MainActor () -> Frame = {
            let (frame, found) = shown(now.looks)
            now.looks += 1
            now.found = found
            return frame
        }
        agent.pictures = { next() }
        agent.look = { _ in next() }
        agent.named = { _, _, _ in now.found }
        agent.namedStays = { control in
            _ = DispatchQueue.main.sync { next() }  // what moves has moved
            if case .one(let there) = now.found { return there.frame == control.frame }
            return false
        }
        agent.executor.standIn = { out.lines.append($0) }
        set(agent)
        var asked = 0
        _ = await agent.workLoop(request, gen: 0, start: 0, gate: nil, initialFrame: first, reading: .init(traits: [])) { history in
            asked += 1
            if asked == 2 { out.told = history.filter { $0.role == .tool }.compactMap(\.text) }
            return AsyncThrowingStream { stream in
                if asked == 1 {
                    for (i, call) in calls.enumerated() { stream.yield(.toolCall(.init(id: "\(i)", name: call.0, arguments: call.1))) }
                } else {
                    stream.yield(.toolCall(.init(id: "end", name: "answer", arguments: #"{"content": "It is open."}"#)))
                }
                stream.finish()
            }
        }
        out.looks = now.looks
        return out
    }
    let menu = ("click", #"{"element": "Options menu", "x": 500, "y": 500}"#), named = (NamedClick.name, #"{"name": "Directions"}"#)
    let shortcut = ("hotkey", #"{"keys": "cmd+t"}"#)
    func click(_ r: Run) -> String? { r.lines.last { $0.hasPrefix("click ") } }

    let soon = await run([shortcut, named], from: empty, shown: { $0 < 3 ? (empty, .not("nothing yet.", waits: true)) : (ready, .one(place)) }, patience: 20)
    check(click(soon) == "click 200,125" && soon.lines.first == "press cmd+t", "it waits for the control, then clicks its middle: \(soon)")
    check(soon.told.count == 2 && !soon.told[1].hasPrefix("✗"), "one result for each call: \(soon.told)")

    let never = await run([shortcut, named], from: empty) { _ in (empty, .not("no control named “Directions” showed up.", waits: true)) }
    check(click(never) == nil && never.told.last?.contains("no control named") == true, "nothing by that name: no click, and Holo knows why: \(never)")

    let after = await run([shortcut, named, menu], from: empty) { _ in (empty, .not("2 controls are named “Directions”.", waits: true)) }
    check(click(after) == nil && after.told.count == 3, "the calls after it do not run on a screen Holo has not seen: \(after)")

    let slack = await run([shortcut, named], from: empty, shown: { _ in (empty, .blind) }, patience: 30)
    check(click(slack) == nil && slack.told.last?.contains("cannot be read") == true, "an app that names nothing is not waited for: \(slack)")

    let moving = await run(
        [shortcut, named], from: empty, shown: { i in (ready, .one(control("Directions", 200, i < 4 ? 300 - CGFloat(i) * 40 : 100))) }, patience: 20)
    check(click(moving) == "click 200,125", "a control that still slides is clicked where it stops: \(moving)")

    let old = await run([("go_to_url", #"{"url": "https://example.com"}"#), named], from: ready) { _ in (ready, .one(place)) }
    check(click(old) == nil && old.told.last?.contains("already there") == true, "the same name on the page before is not the new one: \(old)")

    let stayed = await run([shortcut, named], from: ready, shown: { _ in (ready, .one(place)) }, patience: 20)
    check(click(stayed) == "click 200,125", "in the same page, one that stays is clicked: \(stayed)")

    let leaves = await run(
        [shortcut, named], from: ready, shown: { $0 < 4 ? (ready, .one(place)) : (empty, .not("gone.", waits: true)) }, patience: 1)
    check(click(leaves) == nil, "one that the last action takes away is not: \(leaves)")

    let risky = await run([shortcut, (NamedClick.name, #"{"name": "Delete"}"#)], from: empty) { _ in (ready, .one(control("Delete", 200, 100))) }
    check(click(risky) == nil && risky.told.last?.contains("may have an effect") == true, "what cannot be undone is seen first: \(risky)")

    let bank = await run(
        [shortcut, named], from: empty, shown: { _ in (ready, .one(place)) },
        set: { agent in
            agent.sensitivePlace = { _ in SensitivePlace(name: "Bank", isSite: true, pid: 1) }
            agent.checkPause = 0.01
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 800_000_000)
                agent.sensitivePlace = { _ in nil }
            }
        })
    check(click(bank) == nil, "nothing is clicked in a place that is the user's alone: \(bank)")

    let spoken = await run(
        [shortcut, named], from: empty, shown: { _ in (empty, .not("nothing yet.", waits: true)) },
        set: { agent in
            let running = agent.executor.standIn
            agent.executor.standIn = {
                running?($0)
                agent.says("no, wait")
            }
        })
    check(click(spoken) == nil && spoken.told.last?.contains("user just spoke") == true, "words said meanwhile come first: \(spoken)")
}
