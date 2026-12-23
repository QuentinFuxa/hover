import AppKit
import ApplicationServices
@testable import DiveKit

// See run.sh. A window in front plays the user's app: letters are typed into it during every task. Each task is checked in
// the target app itself, then on what the user would lose: the pointer, the app in front, the clipboard, what they typed.

let out = URL(fileURLWithPath: CommandLine.arguments[1])
setvbuf(stdout, nil, _IONBF, 0)
setenv("HOVER_LOG_ROOT", out.appendingPathComponent("logs").path, 1)
setenv("HOLO_API_KEY", "none", 1)  // the script asks for none, a window task wants one to be there
var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "✓ \(name)" : "✗ \(name)")
    if !ok { failures += 1 }
}
func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
@MainActor func until(_ seconds: Double, _ done: () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if await done() { return true }
        await pause(0.1)
    }
    return false
}
@discardableResult func sh(_ command: String) -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = ["-c", command]
    p.standardOutput = pipe
    p.standardError = pipe
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// MARK: Accessibility

func windows(_ pid: pid_t) -> [AXUIElement] {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1)
    return AXRead.attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
}
func elements(_ pid: pid_t) -> [AXUIElement] {
    var found: [AXUIElement] = [], next = windows(pid)
    while !next.isEmpty, found.count < 3000 {
        let e = next.removeFirst()
        AXUIElementSetMessagingTimeout(e, 1)
        found.append(e)
        next += AXRead.attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    return found
}
func names(_ e: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute, kAXIdentifierAttribute].map { AXRead.string(e, $0) }
}
func find(_ pid: pid_t, _ name: String, role: String? = nil) -> AXUIElement? {
    elements(pid).first { (role == nil || AXRead.string($0, kAXRoleAttribute) == role) && (name.isEmpty || names($0).contains(name)) }
}
func shown(_ pid: pid_t) -> String { elements(pid).flatMap(names).filter { !$0.isEmpty }.joined(separator: "\n") }
/// Calculator puts direction marks in its display.
func bare(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .format })) }

// MARK: the user's app

@MainActor final class Desk {
    let process = Process()
    private let status = out.appendingPathComponent("desk.json")
    private var typed = "", before = "", typing: Task<Void, Never>?
    var pid: pid_t { process.processIdentifier }
    var isFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }

    init() throws {
        process.executableURL = URL(fileURLWithPath: ".build/background/Desk")
        process.arguments = ["--front", "--page", "bench/background/pages/desk.html", "--status", status.path, "--frame", "0,0,3000,2000"]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
    }
    func toFront() async {
        for _ in 0..<20 where !isFront {
            sh("osascript -e 'tell application \"System Events\" to set frontmost of (first process whose unix id is \(pid)) to true'")
            await pause(0.3)
        }
    }
    private var text: String {
        let state = (try? JSONSerialization.jsonObject(with: Data(contentsOf: status))) as? [String: Any]
        return (state?["check"] as? [String: Any])?["text"] as? String ?? ""
    }
    func type() {
        typed = ""
        before = text
        typing = Task {
            let letters = Array("the user goes on typing ")
            while !Task.isCancelled {
                if isFront {
                    let letter = letters[typed.count % letters.count]
                    for down in [true, false] {
                        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                        e?.type(String(letter))
                        e?.post(tap: .cghidEventTap)
                    }
                    typed.append(letter)
                }
                await pause(0.12)
            }
        }
    }
    /// Stops typing. True when the window holds the letters typed, all of them and nothing else.
    /// `losing`: how many may be missing.
    func rest(losing most: Int = 0) async -> Bool {
        typing?.cancel()
        let kept = await until(3) { text == before + typed || most > 0 && before.count + typed.count - text.count <= most } && !typed.isEmpty
        if !kept { print("  typed \(typed.count) letters, \(text.count - before.count) arrived: “\(text.dropFirst(before.count))”") }
        return kept
    }
}

// MARK: a task

/// What the script does next, seen from the target app.
typealias Step = @MainActor (pid_t, Frame) -> Script.Call?
let script = try Script(port: 18244)

/// A click on the control with this name, where Accessibility says it is.
func click(_ name: String, _ tool: String = "click", role: String? = nil, _ more: [String: Any] = [:]) -> Step {
    { pid, frame in
        guard let e = find(pid, name, role: role), let r = AXRead.rect(e), let g = frame.grid(CGPoint(x: r.midX, y: r.midY)) else {
            print("  no “\(name)” to click")
            return nil
        }
        return (tool, ["element": name.isEmpty ? "the text" : name, "x": g.x, "y": g.y].merging(more) { $1 })
    }
}
func say(_ text: String) -> Step { { _, _ in ("answer", ["content": text]) } }
func call(_ name: String, _ args: [String: Any]) -> Step { { _, _ in (name, args) } }

@MainActor final class Run {
    let agent = Agent()
    let target: String
    var steps: [Step]
    var route: [String: Any]
    var irreversible = false
    private(set) var ended: Agent.Phase?
    private(set) var told: [String] = [], asked: [String] = []
    private var pointerEvents = 0, clipboard = NSPasteboard.general.changeCount
    private var fronts: Set<String> = [], watch: Task<Void, Never>?

    init(_ target: String, route: [String: Any], _ steps: [Step]) {
        self.target = target; self.route = route; self.steps = steps
        agent.settings.model = "script"
        agent.executor.input.onPointer = { [unowned self] _ in pointerEvents += 1 }
        agent.executor.input.onClick = { [unowned self] _ in pointerEvents += 1 }
        agent.asks.standIn = { [unowned self] in
            asked.append($0.text); return true
        }
        agent.onPhase = { [unowned self] phase in
            switch phase {
            case .completed: ended = phase
            case .finished(let t), .failed(let t): ended = phase; told.append(t)
            default: break
            }
        }
    }
    var app: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: target).first }

    /// `then` happens just before the second step.
    func start(_ words: String, then: (@MainActor () async -> Void)? = nil) async {
        await watching {
            listen(then); agent.start(words)
        }
    }
    func watching(_ begin: @MainActor () -> Void) async {
        ended = nil
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        watch?.cancel()
        watch = Task {
            while !Task.isCancelled {
                if let now = NSWorkspace.shared.frontmostApplication, now.processIdentifier != front { fronts.insert(now.localizedName ?? "?") }
                await pause(0.05)
            }
        }
        begin()
    }
    private func listen(_ then: (@MainActor () async -> Void)?) {
        var taken = 0
        script.answer = { [unowned self] tools, result, _ in
            if tools == ["background_target"] { return ("background_target", route) }
            if tools == ["verdict"] { return ("verdict", irreversible ? ["effect": "send", "question": "Send this letter to everyone?"] : ["effect": "none"]) }
            if tools == ["assess"] { return ("assess", ["evidence": "seen on the screen", "verdict": "supported"]) }
            if tools == ["reading"] { return ("reading", ["traits": [String]()]) }
            if taken == 1, let then { await then() }
            taken += 1
            if taken > 1 { print("  \(taken - 1): \(result.prefix(300))") }
            guard let pid = agent.executor.background?.pid, let r = agent.executor.background?.windowsFrame(), !steps.isEmpty else {
                return ("answer", ["content": "No background app, or nothing left to do."])
            }
            let step = steps.removeFirst()
            return step(pid, Frame(jpeg: Data(), pixelSize: .zero, bounds: r, displayID: CGMainDisplayID())) ?? ("answer", ["content": "Control not found."])
        }
    }
    func finish() async { _ = await until(60) { ended != nil }; await pause(0.5); watch?.cancel() }

    /// What the user kept.
    func checkQuiet(_ name: String) {
        check(pointerEvents == 0, "\(name): the pointer stayed (\(pointerEvents) events)")
        check(fronts.isEmpty, "\(name): the app in front stayed \(fronts.sorted())")
        if let app { check(!BackgroundTarget.isAbove(app.processIdentifier, desk.pid), "\(name): the user's window stayed on top") }
        check(NSPasteboard.general.changeCount == clipboard, "\(name): the clipboard stayed")
    }
}

/// A fresh app with one document or page, behind the desk.
@MainActor func open(_ id: String, _ item: String = "") async -> pid_t {
    for old in NSRunningApplication.runningApplications(withBundleIdentifier: id) { old.forceTerminate() }
    _ = await until(5) { NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    sh("open -g -b \(id) \(item) --args -ApplePersistenceIgnoreState YES")
    _ = await until(40) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { return false }
        return BackgroundTarget(app)?.windowsFrame() != nil
    }
    await pause(2)
    return NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier ?? 0
}
func note(_ text: String) -> String {
    let file = out.appendingPathComponent("note.txt")
    try? text.write(to: file, atomically: true, encoding: .utf8)
    return "'\(file.path)'"
}

let textEdit = "com.apple.TextEdit", calculator = "com.apple.calculator", safari = "com.apple.Safari"
let desk = try Desk()
await pause(3)
sh("screencapture -x '\(out.path)/start.png'")
print("Accessibility \(AXIsProcessTrusted()), screen \(CGPreflightScreenCaptureAccess())")

@MainActor func scenario(_ name: String, _ body: () async -> Void) async {
    if let only = CommandLine.arguments.firstIndex(of: "--only").map({ CommandLine.arguments[$0 + 1] }), !name.contains(only) { return }
    print("— \(name)")
    await body()
    sh("screencapture -x '\(out.path)/\(name.replacingOccurrences(of: " ", with: "-")).png'")
}

await scenario("text") {
    let pid = await open(textEdit, note("Bread"))
    if let area = find(pid, "", role: "AXTextArea") {
        var on: CFTypeRef?
        print("  AXEnabled of the text: error \(AXUIElementCopyAttributeValue(area, kAXEnabledAttribute as CFString, &on).rawValue), \(String(describing: on))")
    }
    await desk.toFront()
    desk.type()
    let run = Run(
        textEdit, route: ["target": "app", "app": "TextEdit", "report": false],
        [click("", "write", role: "AXTextArea", ["text": "\nMilk", "mode": "append"]), say("Done")])
    await run.start("In the background, add Milk to the list in TextEdit.")
    await run.finish()
    check(run.ended == .completed, "text: ends silently \(String(describing: run.ended))")
    check(shown(pid).contains("Bread\nMilk"), "text: TextEdit holds both lines")
    run.checkQuiet("text")
    check(await desk.rest(), "text: the user's typing is intact")
    check(run.agent.executor.background == nil && !run.agent.settings.background, "text: background mode is not left on")
}

await scenario("calculator") {
    let pid = await open(calculator)
    await desk.toFront()
    desk.type()
    let run = Run(
        calculator, route: ["target": "app", "app": "Calculator", "report": true],
        [click("3"), click("7"), click("Multiply"), click("4"), click("8"), click("Equals"), say("1776")])
    await run.start("In the background, compute 37 times 48 in Calculator and tell me the result.")
    await run.finish()
    let display = bare(shown(pid))
    check(display.contains("1776") || display.contains("1,776"), "calculator: shows 1776")
    if !display.contains("776") { print(display.prefix(1500)) }
    run.checkQuiet("calculator")
    check(await desk.rest(), "calculator: the user's typing is intact")
}

@MainActor func pageCheck() async -> [String: Any] {
    guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:18233/check")!) else { return [:] }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

await scenario("safari") {
    _ = await open(safari, "http://127.0.0.1:18233/form-replace.html")
    _ = await until(30) { await pageCheck()["success"] != nil }
    await desk.toFront()
    desk.type()
    let run = Run(
        safari, route: ["target": "app", "app": "Safari", "report": false],
        [click("Jon Smith", "write", ["text": "Jonathan Smith", "mode": "replace"]), click("Save", role: "AXButton"), say("Done")])
    await run.start("In the background, in Safari, change my name to Jonathan Smith and save.")
    await run.finish()
    let page = await pageCheck()
    check(page["success"] as? Bool == true, "safari: the form is saved \(page)")
    run.checkQuiet("safari")
    check(await desk.rest(), "safari: the user's typing is intact")
}

// What happens to the target while the task runs, just before its second step.
for (name, change) in [
    ("minimised", { pid in windows(pid).forEach { AXUIElementSetAttributeValue($0, kAXMinimizedAttribute as CFString, kCFBooleanTrue) } }),
    (
        "closed",
        { pid in windows(pid).forEach { w in AXRead.node(w, kAXCloseButtonAttribute).map { _ = AXUIElementPerformAction($0, kAXPressAction as CFString) } } }
    ),
    ("quit", { pid in NSRunningApplication(processIdentifier: pid)?.forceTerminate() }),
    (
        "moved",
        { pid in
            var p = CGPoint(x: 90, y: 160)
            windows(pid).forEach { AXUIElementSetAttributeValue($0, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!) }
        }
    ),
] as [(String, @MainActor (pid_t) -> Void)] {
    await scenario(name) {
        let pid = await open(textEdit, note("Bread"))
        await desk.toFront()
        desk.type()
        let write = click("", "write", role: "AXTextArea", ["text": "\nMilk", "mode": "append"])
        let run = Run(textEdit, route: ["target": "app", "app": "TextEdit", "report": false], [call("wait", ["seconds": 0.2]), write, write, say("Done")])
        await run.start("In the background, add Milk to the list in TextEdit.") {
            change(pid); await pause(1.5)
        }
        await run.finish()
        print("  \(String(describing: run.ended)); TextEdit holds: \(shown(pid).contains("Milk") ? "Milk" : "nothing new")")
        if name == "moved" {
            check(shown(pid).contains("Milk"), "moved: the task goes on")
        } else {
            check(run.told.last?.contains("TextEdit") == true, "\(name): the user is told what happened to TextEdit")
        }
        run.checkQuiet(name)
        check(await desk.rest(), "\(name): the user's typing is intact")
    }
}

await scenario("other space") {
    // The user goes to a full-screen app: TextEdit stays on the desktop they left.
    let pid = await open(textEdit, note("Bread"))
    let page = await open(safari, "http://127.0.0.1:18233/list.html")
    await desk.toFront()
    let write = click("", "write", role: "AXTextArea", ["text": "\nMilk", "mode": "append"])
    let run = Run(textEdit, route: ["target": "app", "app": "TextEdit", "report": false], [call("wait", ["seconds": 0.2]), write, say("Done")])
    await run.start("In the background, add Milk to the list in TextEdit.") {
        sh("open -b \(safari)")
        windows(page).forEach { AXUIElementSetAttributeValue($0, "AXFullScreen" as CFString, kCFBooleanTrue) }
        await pause(4)
        sh("screencapture -x '\(out.path)/other-space-during.png'")
        print("  TextEdit's windows on this Space: \(String(describing: BackgroundTarget(pid: pid, name: "", bundleID: nil).windowsFrame()))")
    }
    await run.finish()
    print("  \(String(describing: run.ended)); TextEdit holds: \(shown(pid).contains("Milk") ? "Milk" : "nothing new")")
    windows(page).forEach { AXUIElementSetAttributeValue($0, "AXFullScreen" as CFString, kCFBooleanFalse) }
    await pause(3)
}

await scenario("already minimised") {
    let pid = await open(textEdit, note("Bread"))
    windows(pid).forEach { AXUIElementSetAttributeValue($0, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
    await pause(1.5)
    await desk.toFront()
    let run = Run(textEdit, route: ["target": "app", "app": "TextEdit", "report": false], [say("Done")])
    await run.start("In the background, add Milk to the list in TextEdit.")
    await run.finish()
    print("  \(String(describing: run.ended))")
}

await scenario("stop") {
    let pid = await open(textEdit, note("Bread"))
    await desk.toFront()
    let write = click("", "write", role: "AXTextArea", ["text": "\nMilk", "mode": "append"])
    let run = Run(textEdit, route: ["target": "app", "app": "TextEdit", "report": false], [call("wait", ["seconds": 0.2]), write, say("Done")])
    await run.start("In the background, add Milk to the list in TextEdit.") {
        run.agent.stop("Stopped"); await pause(0.5)
    }
    await run.finish()
    await pause(1.5)
    check(run.ended == .failed("Stopped") && !shown(pid).contains("Milk"), "stop: nothing is written after it")
    check(run.agent.executor.background == nil, "stop: background mode is not left on")
}

await scenario("menu mode") {
    // Work in the Background: the app in front when the request starts, then the user goes elsewhere.
    let pid = await open(textEdit, note("Bread"))
    sh("open -b \(textEdit)")
    _ = await until(5) { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    let write = click("", "write", role: "AXTextArea", ["text": "\nMilk", "mode": "append"])
    let run = Run(textEdit, route: [:], [call("wait", ["seconds": 0.2]), write, say("Done")])
    run.agent.settings.background = true
    await run.start("Add Milk to the list.") {
        await desk.toFront(); desk.type(); await pause(0.5)
    }
    await run.finish()
    check(shown(pid).contains("Milk"), "menu mode: the task goes on after the user left the app \(String(describing: run.ended))")
    check(await desk.rest(), "menu mode: the user's typing is intact")
}

await scenario("risky click") {
    _ = await open(safari, "http://127.0.0.1:18233/inbox.html")
    _ = await until(30) { await pageCheck()["detail"] != nil }
    await desk.toFront()
    let run = Run(safari, route: ["target": "app", "app": "Safari", "report": false], [click("Send to everyone", role: "AXButton"), say("Done")])
    run.irreversible = true
    await run.start("In the background, in Safari, check the letter.")
    await run.finish()
    print("  asked: \(run.asked); page \(await pageCheck()["detail"] ?? ""); \(String(describing: run.ended))")
    check(run.asked == ["Safari: Send this letter to everyone?"], "risky click: the user is asked first, and told where")
}

await scenario("question then yes") {
    _ = await open(safari, "http://127.0.0.1:18233/order.html")
    _ = await until(30) { await pageCheck()["detail"] != nil }
    await desk.toFront()
    let order = click("Place order", role: "AXButton")
    let run = Run(
        safari, route: ["target": "app", "app": "Safari", "report": false],
        [order, say("2 notebooks from Papeterie, total €10.98 with delivery tomorrow. Shall I place the order?"), order, say("Ordered")])
    await run.start("In the background, in Safari, place the order on the open page.")
    await run.finish()
    print("  \(String(describing: run.ended)); page \(await pageCheck()["detail"] ?? "")")
    check(run.told.last?.contains("?") == true, "question then yes: Hover asks for the order")
    await run.start("yes")
    await run.finish()
    print("  then \(String(describing: run.ended)); page \(await pageCheck()["detail"] ?? "")")
    check(await pageCheck()["success"] as? Bool == true, "question then yes: the order is placed once, in Safari")
    check(run.agent.executor.background == nil, "question then yes: background mode is not left on")
    run.checkQuiet("question then yes")
}

await scenario("list") {
    // A page's list opens as a system menu.
    _ = await open(safari, "http://127.0.0.1:18233/list.html")
    _ = await until(30) { await pageCheck()["detail"] != nil }
    await desk.toFront()
    desk.type()
    let run = Run(
        safari, route: ["target": "app", "app": "Safari", "report": false],
        [click("Size", role: "AXPopUpButton"), click("Size", "write", role: "AXPopUpButton", ["text": "Medium"]), say("Done")])
    await run.start("In the background, in Safari, set the size to medium.") {
        await pause(1)
        sh("screencapture -x '\(out.path)/list-read.png'")
    }
    await run.finish()
    let page = await pageCheck()
    check(page["success"] as? Bool == true, "list: Medium is chosen \(page)")
    run.checkQuiet("list")
    // A letter comes every 0.12 s. An open list takes the keys: about half a second in all.
    check(await desk.rest(losing: 6), "list: the user loses a few letters at most")
}

await scenario("page menu") {
    // A button with a menu of the page's own: Accessibility calls it a pop-up button too.
    _ = await open(safari, "http://127.0.0.1:18233/popup.html")
    _ = await until(30) { await pageCheck()["detail"] != nil }
    await desk.toFront()
    desk.type()
    let run = Run(
        safari, route: ["target": "app", "app": "Safari", "report": false],
        [
            click("Colour", "write", role: "AXPopUpButton", ["text": "White"]), click("Colour", role: "AXPopUpButton"),
            click("Colour", role: "AXPopUpButton"), click("White"), say("Done"),
        ])
    await run.start("In the background, in Safari, set the colour to white.")
    await run.finish()
    let page = await pageCheck()
    check(page["success"] as? Bool == true, "page menu: White is chosen, and nothing typed elsewhere \(page)")
    run.checkQuiet("page menu")
    check(await desk.rest(), "page menu: the user's typing is intact")
}

await scenario("words") {
    // A menu the page draws: its items are plain words for Accessibility.
    _ = await open(safari, "http://127.0.0.1:18233/toggle-menu.html")
    _ = await until(30) { await pageCheck()["detail"] != nil }
    await desk.toFront()
    desk.type()
    let run = Run(
        safari, route: ["target": "app", "app": "Safari", "report": false],
        [click("🔇 Alex", "right_click", role: "AXStaticText"), click("Mute", role: "AXStaticText"), say("Done")])
    await run.start("In the background, in Safari, unmute Alex.")
    await run.finish()
    let page = await pageCheck()
    check(page["success"] as? Bool == true, "words: Alex is unmuted \(page)")
    run.checkQuiet("words")
    check(await desk.rest(), "words: the user's typing is intact")
}

await scenario("scroll") {
    let pid = await open(safari, "http://127.0.0.1:18233/long-list.html")
    _ = await until(30) { await pageCheck()["detail"] != nil }
    await desk.toFront()
    desk.type()
    /// Every name of the list, in order, with its place.
    func people() -> [CGRect] {
        elements(pid).filter { e in
            AXRead.string(e, kAXRoleAttribute) == "AXStaticText"
                && names(e).contains { $0.range(of: #"^\p{Lu}\p{Ll}+ \p{Lu}\p{Ll}+$"#, options: .regularExpression) != nil }
        }.map { AXRead.rect($0) ?? .zero }
    }
    let first = people().first ?? .zero
    /// The first and last names in view: the list is 520 points tall.
    func view() -> ClosedRange<Int>? {
        let all = people(), inside = all.indices.filter { all[$0].midY > first.minY - 12 && all[$0].midY < first.minY + 508 }
        return inside.isEmpty ? nil : inside.first!...inside.last!
    }
    var views = [view()]
    let scroll: Step = { _, frame in
        views.append(view())
        guard let g = frame.grid(CGPoint(x: first.midX, y: first.minY + 200)) else { return nil }
        return ("scroll", ["element": "the list", "x": g.x, "y": g.y, "direction": "down", "amount": 10])
    }
    let run = Run(safari, route: ["target": "app", "app": "Safari", "report": false], Array(repeating: scroll, count: 6) + [say("Done")])
    await run.start("In the background, in Safari, go to the end of the list.")
    await run.finish()
    views.append(view())
    let seen = views.compactMap { $0 }
    print("  in view: \(seen)")
    check(zip(seen, seen.dropFirst()).allSatisfy { $1.lowerBound <= $0.upperBound + 1 }, "scroll: no name is skipped")
    check(seen.last.map { $0.upperBound > 60 } == true, "scroll: the list moves")
    run.checkQuiet("scroll")
    check(await desk.rest(), "scroll: the user's typing is intact")
}

await scenario("chrome") {
    let chrome = "com.google.Chrome"
    guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: chrome) != nil else { print("  not installed"); return }
    let one = Run(chrome, route: ["target": "app", "app": "Google Chrome", "report": false], [say("Done")])
    await one.start("In the background, in Google Chrome, open the first link.")
    await one.finish()
    print("  one request: \(String(describing: one.ended))")
    check(one.told.last?.contains("Safari") == true, "chrome: a request for it says to use Safari")
    let binary = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    sh(
        "nohup '\(binary)' --no-first-run --no-default-browser-check --user-data-dir=/tmp/background-chrome 'http://127.0.0.1:18233/list.html' >/dev/null 2>&1 &"
    )
    _ = await until(30) { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == chrome }
    await pause(3)
    let menu = Run(chrome, route: [:], [say("Done")])
    menu.agent.settings.background = true
    await menu.start("Set the size to medium.")
    await menu.finish()
    print("  menu mode: \(String(describing: menu.ended))")
    check(menu.told.last?.contains("Chrome works only in front") == true, "chrome: menu mode says why it does not work there")
    NSRunningApplication.runningApplications(withBundleIdentifier: chrome).forEach { $0.forceTerminate() }
}

// Background Task…: one window by Accessibility, a review of every change.
@MainActor func windowTask(_ name: String, _ id: String, _ request: String, _ steps: [(tool: String, control: String, text: String?)], approve: Bool = true)
    async -> (
        ended: Agent.Phase?, reviews: [String], run: Run
    )
{
    await desk.toFront()
    desk.type()
    let run = Run(id, route: [:], [])
    var reviews: [String] = [], left = steps
    guard let app = run.app, let window = await BackgroundWindow.choices(for: app).first else {
        check(false, "\(name): no window to choose")
        return (nil, [], run)
    }
    run.agent.reviewBackground = {
        reviews.append($0); return approve
    }
    await run.watching {
        run.agent.runInWindow(window, request: request)
        script.answer = { tools, _, asked in
            if !tools.contains("press_control") { return ("verdict", [:]) }
            let controls = ((try? JSONSerialization.jsonObject(with: Data(asked.utf8))) as? [String: Any])?["controls"] as? [String] ?? []
            guard !left.isEmpty else { return ("answer", ["content": "Done"]) }
            let step = left.removeFirst()
            // "3. AXCheckBox Weekly summary [off]"
            func label(_ line: String) -> String { line.split(separator: " ").dropFirst(2).joined(separator: " ").components(separatedBy: " [")[0] }
            guard let i = controls.firstIndex(where: { label($0) == step.control }) else {
                print("  no “\(step.control)” among \(controls.prefix(40))")
                return ("answer", ["content": "Control not found."])
            }
            return (step.tool, ["id": i + 1].merging(step.text.map { ["text": $0] } ?? [:]) { $1 })
        }
    }
    await run.finish()
    print("  \(String(describing: run.ended)); asked \(reviews.map { $0.replacingOccurrences(of: "\n", with: " / ") })")
    run.checkQuiet(name)
    check(await desk.rest(), "\(name): the user's typing is intact")
    return (run.ended, reviews, run)
}

await scenario("window task calculator") {
    let pid = await open(calculator)
    let task = await windowTask(
        "window task calculator", calculator, "Compute 5 times 3.",
        [("press_control", "5", nil), ("press_control", "Multiply", nil), ("press_control", "3", nil), ("press_control", "Equals", nil)])
    check(bare(shown(pid)).contains("15"), "window task calculator: shows 15")
    check(task.reviews.count == 4, "window task calculator: each press was reviewed")
}

await scenario("window task page") {
    _ = await open(safari, "http://127.0.0.1:18233/form.html")
    _ = await until(30) { await pageCheck()["success"] != nil }
    let steps: [(tool: String, control: String, text: String?)] = [
        ("set_field", "Name", "Jonathan Smith"), ("press_control", "Weekly summary", nil), ("press_control", "Save", nil),
    ]
    _ = await windowTask("window task page", safari, "Set Name to Jonathan Smith, turn on Weekly summary and press Save.", steps)
    let page = await pageCheck()
    check(page["success"] as? Bool == true, "window task page: the form is saved \(page)")
}

await scenario("window task refused") {
    let pid = await open(calculator)
    let before = bare(shown(pid))
    let task = await windowTask("window task refused", calculator, "Press 5.", [("press_control", "5", nil)], approve: false)
    check(task.reviews.count == 1 && bare(shown(pid)) == before, "window task refused: nothing is pressed without a yes")
}

await scenario("window task text") {
    let pid = await open(textEdit, note("Bread"))
    _ = await windowTask("window task text", textEdit, "Replace the text with Milk.", [("set_field", "", "Milk")])
    // Its text has no name to choose it by.
    check(!shown(pid).contains("Milk"), "window task text: TextEdit's text is out of its reach")
}

// The tasks ran with a full record: each request is there, and so is every picture it names.
let recordings = FileManager.default.enumerator(at: TaskLog.root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
let requests = recordings.filter { $0.lastPathComponent.hasPrefix("request-") }
let whole = requests.filter { file in
    guard let text = try? String(contentsOf: file, encoding: .utf8), text.contains("\"messages\""), !text.contains("base64") else { return false }
    let pictures = text.matches(of: #/"((?:step|picture)-\d+\.jpg)"/#).map { String($0.1) }
    return !pictures.isEmpty
        && pictures.allSatisfy { FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent($0).path) }
}
check(!requests.isEmpty && whole.count == requests.count, "recorded requests: \(whole.count) of \(requests.count) are whole")

print(failures == 0 ? "✓ all passed" : "✗ \(failures) failed")
desk.process.terminate()
for id in [textEdit, calculator, safari] { NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.forceTerminate() } }
exit(failures == 0 ? 0 : 1)
