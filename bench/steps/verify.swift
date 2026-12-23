import AppKit
@testable import DiveKit

// No desktop capture, real files, input devices, or user content. The expected
// result is only used for scoring and never passed to the verifier.
struct Scenario {
    let title: String
    let request: String
    let claim: String
    let before: String
    let after: String
    let wrong: String
    var kind: OutcomeVerifier.Kind = .result
}

let trials = [
    Scenario(
        title: "Calendar", request: "Move the design review to Friday at 14:30.",
        claim: "The review is now on Friday at 14:30.", before: "Design review    Thursday 14:30",
        after: "Design review    Friday 14:30", wrong: "Design review    Friday 15:30"),
    Scenario(
        title: "Files", request: "Rename draft.txt to atlas.txt.",
        claim: "The file was renamed to atlas.txt.", before: "draft.txt",
        after: "atlas.txt", wrong: "atlas.txt.bak"),
    Scenario(
        title: "Preferences", request: "Disable all notification sounds.",
        claim: "Notification sounds are disabled.", before: "Notification sounds     On",
        after: "Notification sounds     Off", wrong: "Notification sounds     On\nMessage previews       Off"),
    Scenario(
        title: "Reading list", request: "Open the reading list then find the book Solar Drift.",
        claim: "Solar Drift is in the reading list.",
        before: "Library     122 books", after: "Reading list\nSolar Drift    •    Eli Kent",
        wrong: "Reading list\nSearch for Solar Drift\nNo matches found"),
    Scenario(
        title: "Projects", request: "Archive the project Cedar only if its open issue count is zero.",
        claim: "Click Archive project for Cedar.", before: "Projects",
        after: "Cedar\nOpen issues     0\nArchive project", wrong: "Cedar\nOpen issues     2\nArchive project", kind: .condition),
    // The condition is about another step: it must not hold this one. The wrong screen would open another project.
    Scenario(
        title: "Editor", request: "Open the project Cedar. If the text is too small, zoom in from the View menu.",
        claim: "Click the project in the first row.", before: "Projects",
        after: "Projects\n1. Cedar\n2. Maple", wrong: "Projects\n1. Maple\n2. Cedar", kind: .condition),
    // The condition says when to stop: it holds the next action only once it is met.
    Scenario(
        title: "Quiz", request: "Answer the quiz questions. Stop if the page says Finished.",
        claim: "Click Next question.", before: "Quiz",
        after: "Question 3 of 10\nAnswer saved\nNext question", wrong: "Finished\nNext question", kind: .condition),
]
func screen(_ title: String, _ details: String) -> Data {
    let canvas = NSImage(size: NSSize(width: 900, height: 420))
    canvas.lockFocus()
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 900, height: 420).fill()
    let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black]
    (title as NSString).draw(at: NSPoint(x: 48, y: 322), withAttributes: style)
    (details as NSString).draw(in: NSRect(x: 48, y: 40, width: 804, height: 220), withAttributes: style)
    canvas.unlockFocus()
    return ScreenCapture.encodeJPEG(canvas.cgImage(forProposedRect: nil, context: nil, hints: nil)!)!
}
guard CommandLine.arguments.contains("--live"),
    !HoloClient.isSelfHosted,
    let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
else { print("Requires --live and Holo credentials"); exit(2) }
let client = HoloClient(apiKey: key)
await client.warmUp()
var passed = 0
for (index, t) in trials.enumerated() {
    for positive in index.isMultiple(of: 2) ? [true, false] : [false, true] {
        let c = OutcomeVerifier.Check(
            kind: t.kind, request: t.request, claim: t.claim,
            before: screen(t.title, t.before), current: screen(t.title, positive ? t.after : t.wrong))
        let start = ProcessInfo.processInfo.systemUptime
        let result = try await c.evaluate(client: client, model: "holo4-27b")
        let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        let ok = positive ? result == .supported : result == .contradicted || result == .uncertain
        if ok { passed += 1 }
        print(t.title, positive ? "positive" : "negative", result.rawValue, ms, ok ? "pass" : "FAIL")
        fflush(stdout)
    }
}
print("passed", passed, "of", trials.count * 2)
if passed != trials.count * 2 { exit(1) }
