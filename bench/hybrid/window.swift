import AppKit
@testable import DiveKit

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func expect(_ value: Bool, _ what: String) throws {
    if !value { throw InputError("FAIL \(what)") }
    print("ok", what)
}
func status() throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("status.json"))) as! [String: Any]
}
// The fixture can write its first status before macOS publishes the window to Accessibility.
// Retry discovery only, never an action. Stay bound to the process verified below.
func fixtureWindow(_ app: NSRunningApplication) async throws -> BackgroundWindow {
    let deadline = ContinuousClock.now + .seconds(3)
    repeat {
        guard !app.isTerminated else { throw InputError("Test fixture exited before publishing its window") }
        if let target = await BackgroundWindow.choices(for: app).first(where: { $0.name == "Hover test · isolated window" }) {
            return target
        }
        try await Task.sleep(for: .milliseconds(50))
    } while ContinuousClock.now < deadline
    throw InputError("Timed out waiting for the test window in Accessibility")
}
func change(_ value: String) async throws {
    try value.write(to: root.appendingPathComponent("action"), atomically: true, encoding: .utf8)
    for _ in 0..<45 {
        try await Task.sleep(nanoseconds: 25_000_000)
        if !FileManager.default.fileExists(atPath: root.appendingPathComponent("action").path) { return }
    }
    throw InputError("Fixture timeout")
}
do {
    guard AXIsProcessTrusted(), let pid = Int32(CommandLine.arguments[2]),
        let app = NSRunningApplication(processIdentifier: pid),
        app.executableURL?.standardizedFileURL.resolvingSymlinksInPath() == root.appendingPathComponent("Fixture").resolvingSymlinksInPath(),
        try status()["pid"] as? Int32 == pid
    else { throw InputError("Only a local test fixture is allowed. Check Accessibility.") }
    let target = try await fixtureWindow(app)
    #if PAIRED
        try await compare(target)
    #else
        var sample = try await target.sample()
        if CommandLine.arguments.contains("--hit-test") {
            guard let item = sample.items.first(where: { $0.control.label == "Next chapter" }) else { throw InputError("Missing hit target") }
            let p = CGPoint(x: item.control.frame.midX, y: item.control.frame.midY)
            let previous = NSWorkspace.shared.frontmostApplication?.processIdentifier
            try await change("present")
            try await Task.sleep(nanoseconds: 140_000_000)
            var top: AXUIElement?
            guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &top) == .success,
                let top, AXRead.pid(top) == pid, let witness = ClickWitness.capture(p),
                CFEqual(witness.ref, item.ref)
            else { throw InputError("The test window is covered") }
            var times = [Double]()
            for _ in 0..<30 {
                let start = ProcessInfo.processInfo.systemUptime
                try await witness.validate(at: p)
                times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            }
            try expect(
                witness.conflicts(with: "Duplicate button") && !witness.conflicts(with: "Next chapter button"),
                "check the intended name against neighbors")
            let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: CGDisplayBounds(CGMainDisplayID()), displayID: CGMainDisplayID())
            func prepare(_ from: String, _ to: String, inApp: Bool = false) throws -> NativeClick {
                guard let source = sample.controls.first(where: { $0.label == from }) else { throw InputError("missing source") }
                let point = CGPoint(x: source.frame.midX, y: source.frame.midY)
                return NativeClick.prepare(at: point, label: to, frame: frame, pid: inApp ? pid : nil, correct: true)
            }
            let corrected = try prepare("Duplicate", "Next chapter")
            guard let bound = corrected.witness, let grid = corrected.correction else { throw InputError("Missing corrected button") }
            try expect(!corrected.blocked && CFEqual(bound.ref, item.ref), "off-center button corrected to the exact control")
            try await bound.validate(at: frame.point(Double(grid.x), Double(grid.y)))
            let check = try prepare("Show labels", "Show page numbers")
            try expect(check.correction != nil && check.witness?.identity.label == "Show page numbers", "off-center checkbox corrected")
            try expect(try prepare("Next chapter", "Duplicate").blocked, "ambiguous correction refused")
            let appClick = try prepare("Duplicate", "Next chapter", inApp: true)
            try expect(appClick.correction != nil && appClick.witness?.identity.pid == pid, "background correction bound to the fixture")
            try await change("rename")
            let executor = Executor()
            executor.background = BackgroundTarget(pid: pid, name: "Fixture", bundleID: nil)
            let batch = await executor.run(["click \(grid.x),\(grid.y)"], on: frame, step: 1, witness: appClick.witness)
            try expect(batch.failed && (try status()["presses"] as? Int) == 0, "changed background control refused at dispatch")
            var correctedRejected = false
            do { try await bound.validate(at: bound.point) } catch is InputError { correctedRejected = true }
            try expect(correctedRejected, "corrected target rechecked after rename")
            var rejected = false
            do { try await witness.validate(at: p) } catch is InputError { rejected = true }
            try await change("back")
            try expect(rejected, "stale hit refused before mouse down, no input generated")
            try expect(previous == NSWorkspace.shared.frontmostApplication?.processIdentifier, "no activation")
            times.sort()
            print(String(format: "30 local rechecks (ms) median %.2f p95 %.2f", (times[14] + times[15]) / 2, times[28]))
            exit(0)
        }
        print("controls", sample.controls.map(\.publicLabel))
        try expect(
            sample.controls.allSatisfy { !$0.secure && !$0.publicLabel.contains("NEVER_EXPORT_ME") && !$0.publicLabel.contains("Private entry") },
            "secure entry omitted")
        func index(_ label: String) throws -> Int {
            guard let i = sample.controls.firstIndex(where: { $0.label == label }) else { throw InputError("Missing \(label)") }
            return i
        }
        func reject(_ action: BackgroundWindow.Change, _ test: String) async throws {
            do { _ = try await target.perform(action, from: sample) } catch { print("ok", test, error); return }
            throw InputError("Wrongly executed \(test)")
        }
        let pointer = CGEvent(source: nil)?.location
        let clipboard = NSPasteboard.general.changeCount
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        try await reject(.press(try index("Duplicate")), "ambiguous")
        try await change("duplicateToggle")
        sample = try await target.sample()
        try await reject(.press(try index("Show labels")), "same label with different states")
        try await change("restore")
        sample = try await target.sample()
        let initial = sample, fieldIndex = try index("Notebook title")
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await target.perform(.replace(fieldIndex, "Cancelled"), from: initial)
        }
        do {
            _ = try await cancelled.value
            throw InputError("Cancelled task continued")
        } catch is CancellationError {
            try expect(try status()["title"] as? String == "", "cancel before mutation")
        }
        try await reject(.press(try index("Notebook title")), "incompatible action")
        try await reject(.replace(try index("Notebook title"), "A\nB"), "embedded Return")
        let oldTitle = sample.items[try index("Notebook title")]
        let expectedTitle = WriteEvidence(before: oldTitle.control.state, text: "Jardin 🌳", mode: .replace)
        let oldToggle = sample.items[try index("Show labels")]
        let toggleAtLook = AXRead.read(oldToggle.ref)
        sample = try await target.perform(.replace(try index("Notebook title"), "Jardin 🌳"), from: sample)
        try await Task.sleep(nanoseconds: 60_000_000)
        try expect(try status()["title"] as? String == "Jardin 🌳", "replace and read back")
        let currentTitle = sample.items[try index("Notebook title")]
        let observedTitle = AXRead.attr(currentTitle.ref, kAXValueAttribute) as? String
        try expect(
            expectedTitle.status(after: observedTitle, sameTarget: CFEqual(oldTitle.ref, currentTitle.ref)) == .matched,
            "local edit evidence matches the original AX field")
        try expect(
            expectedTitle.status(after: observedTitle, sameTarget: CFEqual(oldToggle.ref, currentTitle.ref)) == .changedTarget,
            "reject the same result from a different control")
        sample = try await target.perform(.press(try index("Show labels")), from: sample)
        try await Task.sleep(nanoseconds: 60_000_000)
        try expect(try status()["labels"] as? Bool == true, "toggle once")
        let latestToggle = AXRead.read(oldToggle.ref)
        try expect(
            latestToggle.flatMap { toggleAtLook?.toggleReceipt($0) }?.contains("on (changed)") == true,
            "verify the actual AX switch value after input")
        sample = try await target.perform(.press(try index("Next chapter")), from: sample)
        try await Task.sleep(nanoseconds: 60_000_000)
        try expect(try status()["presses"] as? Int == 1, "press once")
        if CommandLine.arguments.contains("--live") {
            guard !HoloClient.isSelfHosted,
                let key = Credentials.holoKey(
                    searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
            else {
                throw InputError("Live check requires Holo credentials")
            }
            let client = HoloClient(apiKey: key)
            var reviewed = 0
            let result = try await WindowTask.run(
                window: target, request: "Set the Notebook title to Orchid and then turn off Show labels.",
                client: client, model: "holo4-27b", autoToggle: false,
                review: { proposal in
                    // Only the two operations in this exact disposable native fixture.
                    let allowed =
                        proposal.contains("Hover test")
                        && (proposal.hasSuffix("Replace AXTextField Notebook title with\nOrchid") || proposal.hasSuffix("Press AXCheckBox Show labels [on]"))
                    if allowed { reviewed += 1 }
                    return allowed
                }, status: { _ in })
            try await Task.sleep(nanoseconds: 60_000_000)
            let data = try status()
            try expect(
                reviewed == 2 && data["title"] as? String == "Orchid" && data["labels"] as? Bool == false,
                "live request, two approved actions, observed goal")
            print(result)
            sample = try await target.sample()
            var refused = false
            do {
                _ = try await WindowTask.run(
                    window: target, request: "Set the Notebook title to Maple.",
                    client: client, model: "holo4-27b", autoToggle: false, review: { _ in false }, status: { _ in })
            } catch is CancellationError { refused = true }
            try expect(try status()["title"] as? String == "Orchid" && refused, "a declined action never runs")
        }
        try await change("edit")
        try await reject(.replace(try index("Notebook title"), "Overwrite"), "preserve a concurrent edit")
        for action in ["move", "rename", "disable", "close"] {
            sample = try await target.sample()
            let i = try index(action == "disable" ? "Other action" : action == "close" ? "Show labels" : "Chapter 2")
            try await change(action)
            try await reject(.press(i), action)
        }
        let final = try status()
        try expect(final["presses"] as? Int == 1 && final["title"] as? String == "A human edit", "no extra input")
        try expect(final["active"] as? Bool == false, "fixture remains in background")
        try expect(clipboard == NSPasteboard.general.changeCount, "pasteboard untouched")
        print(
            "observed foreground unchanged", front == NSWorkspace.shared.frontmostApplication?.processIdentifier,
            "pointer unchanged", pointer == CGEvent(source: nil)?.location)
    #endif
} catch { print("Test stopped:", error); exit(1) }
