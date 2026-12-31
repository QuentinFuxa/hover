import AppKit
@testable import DiveKit

/// A page of 1000 × 1000 points: lines of text, moved down by `scrolled`, with a dot where the pointer is and a dark patch.
private func page(_ scrolled: Int = 0, pointer: CGPoint? = nil, patch: CGRect? = nil, display: CGDirectDisplayID = 1) -> Frame {
    let side = 1000
    let c = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: side, height: side))
    c.setFillColor(CGColor(gray: 0.1, alpha: 1))
    func fill(_ r: CGRect) { c.fill(CGRect(x: r.minX, y: CGFloat(side) - r.maxY, width: r.width, height: r.height)) }
    // Words of uneven lengths, so that no scroll puts a line over another that looks the same.
    for line in 0..<80 {
        var x = 40 + line * 37 % 50
        for word in 0..<14 {
            let width = 14 + (line * 31 + word * 17) % 60
            fill(CGRect(x: x, y: line * 28 - 400 - scrolled, width: width, height: 9))
            x += width + 9
        }
    }
    if let patch { fill(patch) }
    if let pointer { fill(CGRect(x: pointer.x, y: pointer.y, width: 12, height: 18)) }
    return Frame(
        jpeg: ScreenCapture.encodeJPEG(c.makeImage()!)!, pixelSize: CGSize(width: side, height: side),
        bounds: CGRect(x: 0, y: 0, width: side, height: side), displayID: display)
}

@MainActor func markChecks() async {
    let still = page()
    func box(_ more: [String: Any] = [:]) -> [String: Any] {
        ["kind": "box", "x1": 300, "y1": 400, "x2": 420, "y2": 440].merging(more) { $1 }
    }
    func drawn(_ args: [String: Any], on marks: ScreenMarks? = nil) -> [ScreenMark] {
        let marks = marks ?? ScreenMarks()
        _ = try? marks.draw(args, on: still)
        return marks.marks
    }

    // MARK: reading what Holo sends
    let one = drawn(["marks": [box(["text": "Click here", "color": "red"])]]).first
    check(
        one?.kind == .box && one?.box == CGRect(x: 300, y: 400, width: 120, height: 40) && one?.text == "Click here" && one?.color == "red",
        "a box where Holo put it: \(String(describing: one))")
    check(drawn(["marks": #"[{"kind": "box", "x1": 300, "y1": 400, "x2": 420, "y2": 440}]"#]).count == 1, "a list written as text")
    check(drawn(["marks": #"[{"kind": "box", "x1": 300, "y1": 400, "x2": 420, "y2": 440}],"#]).count == 1, "with a comma too many")
    check(drawn(["marks": [#"{"kind": "text", "x1": "10", "y1": "20", "text": "Hi"}"#]]).first?.text == "Hi", "so is one of its items")
    check(drawn(["marks": [["kind": "box", "x1": 420, "y1": 440, "x2": 300, "y2": 400]]]).first?.box == one?.box, "corners the other way round")
    let thin = drawn(["marks": [["kind": "circle", "x1": 500, "y1": 500, "x2": 502, "y2": 500]]]).first?.box
    check(thin.map { $0.width >= 20 && $0.height >= 20 && abs($0.midX - 501) < 1 } == true, "never too thin to be seen")
    let arrow = drawn(["marks": [["kind": "arrow", "x1": 900, "y1": 100]]]).first
    check(arrow?.to == CGPoint(x: 900, y: 100) && (arrow?.from.x ?? 1000) < 900, "an arrow with one end points at it, from where there is room")
    check(drawn(["marks": [["kind": "text", "x1": 5, "y1": 5]]]).isEmpty, "a text without words is refused")
    let blank: [String: Any] = ["kind": "text", "text": "", "x1": 0, "y1": 0, "x2": 0, "y2": 0]
    check(drawn(["marks": [box(), blank]]).count == 1 && drawn(["marks": [blank]]).isEmpty, "an empty one does not hold back the others")
    check(drawn(["marks": [["kind": "box"]]]).isEmpty && drawn([:]).isEmpty, "nor is a mark without a place, or a call without marks")
    check(drawn(["marks": [["kind": "star", "x1": 1, "y1": 1]]]).isEmpty, "an unknown kind")
    check(drawn(["marks": [box(["color": "mauve"])]]).first?.color == nil, "a colour that is not one is Hover's own")
    check(drawn(["marks": Array(repeating: box(), count: 30)]).count == ScreenMarks.most, "not too many at once")

    let ringed = drawn([
        "marks": [
            ["kind": "circle", "text": "", "x1": 325, "y1": 365, "x2": 350, "y2": 385],
            ["kind": "text", "text": "Revenue", "x1": 360, "y1": 360, "x2": 640, "y2": 385],
            ["kind": "circle", "text": "", "x1": 325, "y1": 408, "x2": 355, "y2": 428],
            ["kind": "text", "text": "Tickets", "x1": 370, "y1": 410, "x2": 640, "y2": 430],
            ["kind": "text", "text": "Far", "x1": 700, "y1": 800, "x2": 800, "y2": 830],
            ["kind": "text", "text": "Score", "x1": 360, "y1": 400, "x2": 400, "y2": 405, "stays": true],
        ]
    ])
    check(
        ringed.map(\.text) == ["Revenue", "Tickets", "Far", "Score"] && ringed.map(\.kind) == [.circle, .circle, .text, .text],
        "a text beside a ring without words is its words: \(ringed.map { ($0.kind, $0.text) })")

    // MARK: one call after another
    let marks = ScreenMarks()
    _ = drawn(["marks": [["kind": "text", "x1": 700, "y1": 100, "text": "Thicker hands", "name": "Idea1", "stays": true], box()]], on: marks)
    _ = drawn(["marks": [box(["text": "Step 2"])]], on: marks)
    check(marks.marks.map(\.text) == ["Thicker hands", "Step 2"], "a call replaces the marks before, not those that stay: \(marks.marks.map(\.text))")
    let again = try? marks.draw(["marks": [Any](), "check": ["idea1", "idea9"], "wait": false], on: still)
    check(marks.marks.count == 2 && again?.contains("No mark is called idea9") == true, "checking one off leaves the others: \(again ?? "refused")")
    check(
        marks.marks.first.map { $0.done && $0.stays && $0.text == "Thicker hands" && $0.from == CGPoint(x: 700, y: 100) } == true,
        "checked off by its name: \(marks.marks)")
    let note = marks.note(still) ?? ""
    check(note.contains("text “Thicker hands” at 700,100 (name idea1, checked off, stays)"), "Holo is told what is there: \(note)")
    _ = drawn(["marks": [Any](), "erase": ["Idea1"]], on: marks)
    check(marks.marks.map(\.text) == ["Step 2"], "erased by its name: \(marks.marks)")
    _ = drawn(["marks": [box(), box(["name": "a", "stays": true]), ["kind": "text", "x1": 1, "y1": 1, "text": "b", "stays": true]]], on: marks)
    check(marks.marks.map(\.stays) == [false, false, true], "only a text can stay: a box points at something")
    _ = drawn(["erase": "all"], on: marks)
    check(marks.marks.isEmpty, "all of them")
    _ = drawn(["marks": [box()]], on: marks)
    check(marks.note(page(display: 2)) != nil, "a mark is told whatever the display")

    // Holo checks an idea off in its own ways: these were all seen.
    func idea(_ text: String, _ y: Int, _ more: [String: Any] = [:]) -> [String: Any] {
        ["kind": "text", "text": text, "x1": 50, "y1": y, "x2": 450, "y2": y + 40].merging(more) { $1 }
    }
    for (how, second) in [
        ("by its words", ["marks": [Any](), "check": ["1. Add a README"]]),
        ("with a check of its own beside it", ["marks": [["kind": "text", "text": "✓", "x1": 30, "y1": 855, "x2": 45, "y2": 875]]]),
        ("by writing all of them again", ["marks": [idea("✅ 1. Add a README", 850), idea("2. Add a changelog", 900), idea("3. Add templates", 950)]]),
        (
            "with a check beside the words, all moved",
            [
                "marks": [
                    idea("☑", 850, ["x1": 35, "x2": 45]), idea("1. Add a README", 860, ["color": "green"]), idea("2. Add a changelog", 910),
                    idea("3. Add templates", 960),
                ]
            ]
        ),
        ("with another sign", ["marks": [idea("☑️ 1. Add a README", 850), idea("2. Add a changelog", 900), idea("3. Add templates", 950)]]),
    ] as [(String, [String: Any])] {
        for stays in [true, false] {
            let marks = ScreenMarks()
            _ = drawn(
                [
                    "marks": [
                        idea("1. Add a README", 850, ["stays": stays]), idea("2. Add a changelog", 900, ["stays": stays]),
                        idea("3. Add templates", 950, ["stays": stays]),
                    ]
                ], on: marks)
            _ = drawn(second, on: marks)
            check(
                marks.marks.map(\.text) == ["1. Add a README", "2. Add a changelog", "3. Add templates"] && marks.marks.map(\.done) == [true, false, false],
                "an idea is checked off \(how), the others stay: \(marks.marks.map { ($0.text, $0.done) })")
        }
    }
    check(drawn(["marks": [idea("✓", 100)]]).first?.text == "✓", "a check with nothing to check is drawn")

    // MARK: when they go
    func stays(_ after: Frame, _ mark: [String: Any]) -> Bool {
        let marks = ScreenMarks()
        _ = drawn(["marks": [mark]], on: marks)
        marks.look(after)
        return !marks.marks.isEmpty
    }
    check(stays(page(), box()), "nothing moved")
    check(stays(page(pointer: CGPoint(x: 350, y: 415)), box()), "the pointer over it is not a change")
    for distance in [12, 28, 90, 400] {
        check(!stays(page(distance), box()), "the page scrolled by \(distance)")
        check(!stays(page(distance), ["kind": "arrow", "x1": 100, "y1": 100, "x2": 360, "y2": 420]), "under an arrow too, by \(distance)")
        check(stays(page(distance), ["kind": "text", "x1": 600, "y1": 100, "text": "Score 0", "stays": true]), "a score stays")
    }
    check(!stays(page(patch: CGRect(x: 280, y: 380, width: 200, height: 160)), box()), "a menu opened over it")
    check(stays(page(patch: CGRect(x: 700, y: 700, width: 250, height: 250)), box()), "what changes elsewhere does not matter")
    check(stays(page(400, display: 2), box()), "nor does another display")
    _ = drawn(["marks": [box(["text": "Export"])]], on: marks)
    marks.look(page(90))
    check(marks.note(still)?.contains("Erased, as what was under them changed: box “Export”") == true, "Holo is told that it went")
    check(marks.note(still) == nil, "once")

    // Between two screenshots of a task: the display is looked at when a hand has done something.
    let live = ScreenMarks()
    var now = still
    live.see = { _ in now }
    defer { live.see = nil; live.erase(nil) }
    _ = drawn(["marks": [box()]], on: live)
    live.disturbed()
    try? await Task.sleep(nanoseconds: 700_000_000)
    check(live.marks.count == 1, "a click that changes nothing leaves it")
    now = page(90)
    live.disturbed()
    try? await Task.sleep(nanoseconds: 300_000_000)
    check(live.marks.isEmpty, "a scroll takes it away")
    live.life = 0.1
    var working = true
    live.busy = { working }
    _ = drawn(["marks": [["kind": "text", "x1": 1, "y1": 1, "text": "Score", "stays": true]]], on: live)
    try? await Task.sleep(nanoseconds: 350_000_000)
    check(live.marks.count == 1, "kept as long as a task may need it")
    working = false
    try? await Task.sleep(nanoseconds: 350_000_000)
    check(live.marks.isEmpty, "then nothing is left on the screen for good")

    // MARK: where the words go
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800), size = CGSize(width: 160, height: 34)
    func words(_ kind: ScreenMark.Kind, _ a: CGPoint, _ b: CGPoint, taken: [CGRect] = []) -> CGRect {
        MarkPlace.words(size, of: ScreenMark(kind, from: a, to: b, text: "x"), in: screen, taken: taken)
    }
    let mid = words(.box, CGPoint(x: 400, y: 300), CGPoint(x: 500, y: 340))
    check(mid.minX > 500 && abs(mid.midY - 320) < 1, "beside a box: \(mid)")
    let edge = words(.box, CGPoint(x: 850, y: 740), CGPoint(x: 990, y: 790))
    check(edge.maxX < 850 && screen.contains(edge), "on its left when it is at the right of the screen: \(edge)")
    // A column of lines on the left, nothing on the right: the words go where they hide nothing.
    func side(_ busy: [CGRect]) -> ScreenMark.Side? {
        let c = CGContext(
            data: nil, width: 1000, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1000, height: 800))
        c.setFillColor(CGColor(gray: 0.2, alpha: 1))
        for area in busy {
            for y in stride(from: area.minY, to: area.maxY, by: 16) { c.fill(CGRect(x: area.minX, y: 800 - y - 8, width: area.width, height: 8)) }
        }
        let frame = Frame(
            jpeg: ScreenCapture.encodeJPEG(c.makeImage()!)!, pixelSize: screen.size, bounds: screen, displayID: 1)
        return MarkPlace.sides(of: ScreenMark(.box, from: CGPoint(x: 400, y: 300), to: CGPoint(x: 500, y: 330), text: "Click Export"), on: frame).first
    }
    check(side([]) == .right, "on the right of an item")
    check(side([CGRect(x: 530, y: 200, width: 300, height: 300)]) == .below, "under it when the right is full")
    check(side([CGRect(x: 530, y: 200, width: 300, height: 300), CGRect(x: 380, y: 340, width: 300, height: 200)]) == .above, "over it when both are")
    let ring = ScreenMark(.circle, from: CGPoint(x: 400, y: 300), to: CGPoint(x: 500, y: 320)).outline
    // An oval through the corners of the words would cross them.
    check(pow(50 / (ring.width / 2), 2) + pow(6 / (ring.height / 2), 2) < 1.02, "a ring goes around the words: \(ring)")
    let corner = words(.box, CGPoint(x: 940, y: 740), CGPoint(x: 995, y: 795))
    check(screen.contains(corner) && !corner.intersects(CGRect(x: 940, y: 740, width: 55, height: 55)), "whole in a corner: \(corner)")
    let full = words(.box, CGPoint(x: 5, y: 5), CGPoint(x: 995, y: 795))
    check(screen.contains(full), "inside when the box takes the screen: \(full)")
    let second = words(.box, CGPoint(x: 410, y: 300), CGPoint(x: 510, y: 340), taken: [mid])
    check(!second.intersects(mid), "not over other words")
    let tail = words(.arrow, CGPoint(x: 600, y: 200), CGPoint(x: 700, y: 210))
    check(tail.maxX < 600, "at the tail of an arrow: \(tail)")
    let notes = (0..<3).reduce(into: [CGRect]()) { all, _ in all.append(words(.text, CGPoint(x: 700, y: 100), .zero, taken: all)) }
    check(!notes[0].intersects(notes[1]) && !notes[1].intersects(notes[2]), "three texts at one place are read one under the other")

    // MARK: who gets the tool
    func offered(_ request: String, marked: Bool = false) -> Bool {
        HoloTools.schemas(for: request, marked: marked).contains { ($0["function"] as? [String: Any])?["name"] as? String == ScreenMarks.tool }
    }
    for request in [
        "Show me how to export this as a PDF", "Teach me layer masks", "How do I add a filter?", "What's wrong with this page?", "Compare these two offers",
        "Circle the errors", "Montre-moi comment exporter en PDF", "Comment je fais pour ajouter un filtre ?", "Qu'est-ce qui cloche dans cette page ?",
        "Compare ces deux offres", "Entoure les erreurs", "Zeig mir, wie man das exportiert",
    ] { check(offered(request), "drawing is offered for “\(request)”") }
    for request in ["Open Safari", "Send this to Camille", "Find me a flight to Lisbon", "Mets le son à 30 %", "Ajoute du lait à la liste"] {
        check(!offered(request), "not for “\(request)”")
    }
    check(offered("Make it bigger", marked: true), "nor taken away while something is drawn")
    check(!OutcomeVerifier.mayChangeState(ScreenMarks.tool), "it changes nothing in an app")
    check(Agent.hints(for: "Montre-moi comment exporter en PDF").contains { $0.contains("mark_screen") }, "a user who wants to learn does it themselves")
    check(!Agent.hints(for: "Export this as a PDF").contains { $0.contains("mark_screen") }, "one who asks for it does not")

    // point_at is a ring with its words: the words used to take the place of the ring.
    let executor = Agent().executor
    for line in HoloTools.translate(name: "point_at", args: ["x": 300, "y": 500, "note": "Export: here"]).lines {
        guard case .success(.ink(let ink))? = CommandParser.parse(line) else { check(false, line); continue }
        executor.marks.add(executor.mark(ink, still), on: still)
        check(ink.note == "Export: here", "its words, a colon included: \(ink)")
    }
    let pointed = executor.marks.marks
    check(pointed.count == 1 && pointed.first?.kind == .circle && pointed.first?.text == "Export: here", "a ring and its words: \(pointed)")
}

/// "Show me how": Holo marks a step, the user does it, Holo sees the new screen and marks the next one.
@MainActor func shownStepChecks() async {
    let start = page(), menu = page(patch: CGRect(x: 280, y: 380, width: 220, height: 200)), done = page(90)
    func call(_ name: String, _ arguments: String) -> HoloClient.ToolCall { .init(id: name, name: name, arguments: arguments) }
    func step(_ text: String, _ y: Int) -> HoloClient.ToolCall {
        call("mark_screen", #"{"marks": [{"text": "\#(text)", "x1": 300, "y1": \#(y), "x2": 420, "y2": \#(y + 40), "kind": "box"}], "wait": true}"#)
    }
    let end = call("answer", #"{"content": "That is how."}"#)

    /// `user`: what they do at each wait. Nil: the screen after it, without a key or a click.
    func run(_ replies: [HoloClient.ToolCall], user: @escaping (Agent, Int) -> Frame?) async -> (
        outcome: Agent.Outcome, told: [String], waits: Int, shown: [[String]], left: Int
    ) {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.settings.voiceReplies = false; agent.settings.judgeRisky = false; agent.settings.hybridControls = false
        agent.settings.maxSteps = 8
        agent.inBrowser = { false }
        agent.sensitivePlace = { _ in nil }
        agent.userPointer = { CGPoint(x: 900, y: 900) }
        var now = start, told: [String] = [], waits = 0, shown: [[String]] = []
        agent.pictures = { now }
        agent.onMarks = { shown.append($0.map(\.text)) }
        defer { agent.onMarks = nil }
        agent.onPhase = { [unowned agent] in
            guard case .asks(let words) = $0 else { return }
            check(words.isEmpty, "the words are where the step is: \(words)")
            waits += 1
            let turn = waits
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                if let next = user(agent, turn) { now = next }
            }
        }
        let outcome = await agent.workLoop("show me how to export", gen: 0, start: 0, gate: nil, initialFrame: start, reading: .init(traits: [])) { history in
            told.append(history.suffix(2).map { ($0.text ?? "") + ($0.closingText ?? "") }.joined(separator: " | "))
            let reply = told.count <= replies.count ? replies[told.count - 1] : end
            return AsyncThrowingStream { stream in
                stream.yield(.toolCall(reply))
                stream.finish()
            }
        }
        return (outcome, told, waits, shown, agent.executor.marks.marks.count)
    }

    let whole = await run([step("Open File", 400), step("Choose Export", 520), end]) { agent, turn in
        agent.executor.noteUser(.button)
        return turn == 1 ? menu : done
    }
    guard case .answered("That is how.") = whole.outcome else { return check(false, "the steps end: \(whole.outcome), told \(whole.told)") }
    check(whole.waits == 2 && whole.told.count == 3, "one wait and one look for each step: \(whole.waits) waits, \(whole.told.count) calls")
    check(whole.shown.contains(["Open File"]) && whole.shown.contains(["Choose Export"]), "one step at a time: \(whole.shown)")
    check(whole.told.dropFirst().allSatisfy { $0.contains("The user did something there") }, "Holo is told that it was done: \(whole.told)")
    check(whole.left == 0, "nothing is left where the page has changed")

    // A click that changes nothing is not the step: Holo is not asked again for it.
    let idle = await run([step("Open File", 400), end]) { agent, _ in
        agent.executor.noteUser(.button)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            agent.pictures = { menu }
            agent.executor.noteUser(.button)
        }
        return nil
    }
    check(idle.waits == 1 && idle.told.count == 2, "a click beside it: \(idle.waits) waits, \(idle.told.count) calls")

    // A box that is ticked is a few points of the screen: the click was on it, that is enough.
    let ticked = await run([step("Choose PDF", 400), end]) { agent, _ in
        agent.userPointer = { CGPoint(x: 350, y: 420) }
        agent.executor.noteUser(.button)
        return nil
    }
    check(ticked.waits == 1 && ticked.told.count == 2 && ticked.told[1].contains("The user did something there"), "a click on it: \(ticked.told)")

    // A password: neither its keys nor its Return are seen.
    let unseen = await run([step("Type your password", 400), end]) { _, _ in done }
    check(unseen.told.count == 2 && unseen.told[1].contains("The place you showed has changed"), "a page that changes by itself: \(unseen.told)")

    // The user would rather talk.
    let talks = await run([step("Open File", 400), end]) { agent, _ in
        agent.says("do it for me")
        return nil
    }
    check(talks.told.count == 2 && talks.told[1].contains("do it for me"), "their words reach Holo: \(talks.told)")
}
