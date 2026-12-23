import AppKit
@testable import DiveKit

/// A request that only opens or reads the calendar creates no event.
@MainActor func lookOnlyChecks() async {
    for request in [
        "Go to my Google agenda", "Dis, va sur mon agenda Google", "Open my calendar please", "Ouvre mon Google Agenda.", "What's on my calendar tomorrow?",
        "How is my next week agenda?", "Qu’est-ce que j’ai dans mon agenda vendredi ?", "Show me my calendar for next Monday", "Montre-moi mon calendrier",
    ] { check(LookOnly.asks(request), "\(request) only opens or reads") }
    for request in [
        "Add what's in this email to my calendar", "Put this in my calendar", "Mets ça dans mon agenda", "Ajoute-le à mon agenda", "ce mail dans mon agenda",
        "Open my calendar and create a lunch with Mia tomorrow", "Go to my calendar and move the dentist to Friday", "Va sur mon agenda et note le déjeuner",
        "Book this in my calendar", "Can you save the date in my calendar?", "Check my calendar and add it if I'm free", "Bloque mon agenda demain matin",
        "No, in my Google agenda", "Non, dans mon agenda Google", "my Google calendar please", "Open my email", "Go to Google Docs",
    ] { check(!LookOnly.asks(request), "\(request) may be about an event, or is not about the calendar") }
    let open = "Open my Google calendar"
    func after(_ turns: (String, String)..., correction: String? = nil) -> [Message] {
        turns.enumerated().flatMap { i, turn -> [Message] in
            let answer = HoloClient.ToolCall(id: "a\(i)", name: "answer", arguments: "{\"content\":\"\(turn.1)\"}")
            let context = correction.map { "The user says: \($0) (follow this from now on)" } ?? "Pointer at 500,500."
            return [
                .user("The user says: \(turn.0)\n(Notes: be brief)"), Agent.observation(Data([1]), context: context), .assistant("", calls: [answer]),
                .tool("a\(i)", "ok"),
            ]
        }
    }
    let lunch = "Add this lunch to my calendar", which = "Which calendar should it go in?"
    check(LookOnly.asks(open, after: after((lunch, "The lunch is in your calendar."))), "a request of its own")
    check(!LookOnly.asks(open, after: after((lunch, which))), "an answer to Hover's question goes on with the event")
    check(!LookOnly.asks(open, after: after((lunch, which), ("The Google one", "Shall I open it?"))), "and so does the answer to a second question")
    check(LookOnly.asks(open, after: after((open, "What should I add to your calendar?"))), "the same words again ask for nothing more")
    check(!LookOnly.asks(open, after: after((open, "What should I add?"), correction: "add the lunch")), "unless a correction asked for more")
    check(!LookOnly.asks("Yes, open my calendar", after: after((open, "Shall I add this lunch?"))), "a yes may be to an event")
    check(
        !LookOnly.asks(open + "\n(Before this, the user had asked: \"Add this lunch to my calendar\". Use it only to understand what they refer to.)"),
        "a request that replaced another one may go on with its event")
    check(Agent.hints(for: open).allSatisfy { $0 != LookOnly.hint }, "a correction never brings the note")

    // What it still tries to save is held.
    for (label, saves) in [
        ("Save", true), ("Enregistrer", true), ("\"Enregistrer\" button to save the event", true), ("blue Save button", true),
        ("Enregistrer blue button top right of event form", true), ("Saved items", false), ("Create", false), ("Don't save", false), ("", false),
    ] { check(LookOnly.saves(label) == saves, "keeps an event: “\(label)”") }
    func form(_ button: String) -> Frame {
        let image = NSImage(size: NSSize(width: 1280, height: 800), flipped: false) { all in
            NSColor.white.setFill(); all.fill()
            for (text, y) in [("Team lunch", 600), ("Friday 15 October 12:00 to 13:00", 400), (button, 140)] as [(String, CGFloat)] {
                NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 28, weight: .semibold), .foregroundColor: NSColor.black])
                    .draw(at: NSPoint(x: 580, y: y))
            }
            return true
        }
        return Frame(
            jpeg: ScreenCapture.encodeJPEG(image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, quality: 0.9)!,
            pixelSize: CGSize(width: 1280, height: 800), bounds: CGRect(x: 0, y: 0, width: 1280, height: 800), displayID: 1)
    }
    let event = form("Save"), week = form("Week"), agent = Agent()
    agent.withoutPointer = { _ in nil }
    for (keys, shown, saves) in [("press cmd+s", week, true), ("press return", event, true), ("press return", week, false), ("press cmd+a", event, false)] {
        check(await agent.savesByKeys([keys], on: shown) == saves, "\(keys) \(saves ? "saves" : "saves nothing") here")
    }
    for (request, held) in [(open, true), ("Va sur mon agenda Google", true), ("Add what's in this email to my calendar", false)] {
        let agent = Agent()
        agent.withoutPointer = { _ in nil }
        agent.settings.hybridControls = false  // it reads the real screen under the point
        agent.settings.judgeRisky = false
        agent.settings.taskEvidence = false  // it asks which app is in front
        agent.asks.standIn = { _ in true }  // the user agrees (ActionGuard)
        var clicked = false
        agent.executor.standIn = { clicked = clicked || $0.hasPrefix("click ") }
        let click = HoloClient.ToolCall(id: "1", name: "click", arguments: #"{"element": "Save", "x": 482, "y": 803}"#)
        let told = await agent.result(of: click, request: request, frame: event)
        check(clicked != held && (told == LookOnly.refusal(request)) == held, "Save after “\(request)”: \(held ? "held" : "goes")")
    }
}
