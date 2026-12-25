import AppKit
import AVFAudio
import CoreVideo
import Foundation
@testable import DiveKit

@MainActor func checkScreenWatcher() async {
    func buffer(_ shade: UInt8) -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        precondition(CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, attrs, &pixelBuffer) == kCVReturnSuccess)
        let pixels = pixelBuffer!
        CVPixelBufferLockBaseAddress(pixels, [])
        // Opaque BGRA. An all-zero fill is transparent and can encode as white.
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        let base = CVPixelBufferGetBaseAddress(pixels)!
        for y in 0..<90 {
            let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
            row.initialize(repeating: 0xff000000 | UInt32(shade) * 0x010101, count: 160)
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        return pixels
    }
    let stream = ScreenStream(display: CGMainDisplayID(), maxWidth: 160)
    let dark = buffer(0), light = buffer(255)
    stream.receive(dark, dirty: nil)
    guard let frame = stream.frame() else { check(false, "sample encodes into a JPEG"); return }
    check(await stream.waitForChange(from: frame, timeout: 0.035) == false, "still frame respects the wait timeout")
    stream.receive(light, dirty: nil)
    check(await stream.waitForChange(from: frame, timeout: 0.2), "wait sees a change during inference")
    stream.receive(dark, dirty: nil)
    let change = Task {
        try? await Task.sleep(nanoseconds: 30_000_000); stream.receive(light, dirty: nil)
    }
    check(await stream.waitForChange(from: frame, timeout: 0.5), "wait wakes on later change")
    await change.value
    stream.receive(dark, dirty: nil)
    let now = ProcessInfo.processInfo.systemUptime
    let origin = ScreenStream.settleStart(actionEnded: now - 2, navigated: false, timeout: 1)
    check(origin >= now - 0.121 && origin <= now, "overlap capped at one quiet interval")
    let firstID = stream.revision
    check(stream.frame()?.jpeg == frame.jpeg && stream.revision == firstID, "a second read reuses the same sample")
    stream.receive(light, dirty: [CGRect(x: 0, y: 0, width: 10, height: 10)])
    check(stream.revision != firstID && stream.frame()?.jpeg != frame.jpeg, "a changed sample invalidates the JPEG cache")
}

// MARK: automatic reasoning
@MainActor func reasoningChecks() async {

    do {
        func decide(
            _ stuck: Int, failed: Bool = false, repeated: Bool = false, strategy: Bool = false,
            mode: String = "auto", adaptive: Bool = true
        ) -> ThinkingDecision {
            ThinkingDecision.choose(
                mode: mode, adaptive: adaptive, strategy: strategy, failed: failed,
                repeated: repeated, stuckSteps: stuck)
        }
        check(decide(0) == .routine && !decide(0).enabled, "normal steps stay quick")
        check(decide(1) == .recheck && !decide(1).enabled, "one ambiguous effect gets a quick re-check")
        check(decide(2).enabled && decide(5).enabled, "persistent lack of progress needs reasoning")
        check(decide(1, failed: true).enabled && decide(0, repeated: true).enabled, "errors and loops override the quick path")
        check(decide(0, strategy: true).enabled, "explicit reasoning or strategy stays on")
        check(decide(0, mode: "on").enabled && !decide(3, failed: true, strategy: true, mode: "off").enabled, "force modes win")
        check(decide(1, adaptive: false).enabled, "disabling adaptive thinking restores first-stall reasoning")
        check(
            decide(0, mode: "task").enabled && !ThinkingDecision.choose(mode: "task", adaptive: true, strategy: false, first: true).enabled
                && ThinkingDecision.choose(mode: "task", adaptive: true, strategy: true, first: true).enabled,
            "task mode reasons at every step but the first, so the first action stays fast, unless the user asked to think")
        check(
            ThinkingDecision.choose(mode: "task", adaptive: true, strategy: true, failed: true, movesOn: true) == .live
                && ThinkingDecision.choose(mode: "on", adaptive: true, strategy: false, movesOn: true).enabled,
            "a screen that goes on by itself is answered at once, unless the user wants every step reasoned")
        func first(_ request: String, mode: String = "task") -> ThinkingDecision {
            ThinkingDecision.choose(mode: mode, adaptive: true, strategy: false, request: request, first: true)
        }
        check(
            first("Click 88,500") == .namedClick && first("Click 88,500").enabled && first("Click 88,500", mode: "auto") == .routine
                && first("Click 88,500", mode: "off") == .disabled && first("Click 88,500", mode: "on") == .forced,
            "task mode also reasons at the first step of a click: what is named may not be on screen")
        check(ThinkingDecision.namedClick.options(model: "fast").reasoningEffort == "medium", "as much as at the next steps")
        for request in [
            "Press Q3", "Could you click Save, please?", "Hey Hover, double-click the report", "Click Send\n(Before this, the user had asked: \"open Mail\".)",
            "Clique sur Envoyer", "Peux-tu appuyer sur Envoyer ?", "Est-ce que tu peux cliquer sur Envoyer ?", "Vas-y, clique sur Envoyer",
            "Haz clic en Enviar", "Fai clic su Invia", "Clique em Enviar", "Klicke auf Senden",
            "Klik op Verzenden", "Kliknij Wyślij", "Klicka på Skicka", "Klikk på Send", "Paina Lähetä", "送信をクリックして", "보내기 버튼을 눌러줘", "اضغط على إرسال",
            "भेजें पर क्लिक करो",
        ] { check(first(request) == .namedClick, "“\(request)” is a click") }
        for request in [
            "Open Mail and click on the first unread message, then reply", "Press escape", "press cmd+S", "Appuie sur Entrée, s'il te plaît",
            "Type click here in the title", "Where do I click to save?", "Choose a restaurant for tonight", "Don't click Send", "Tippe Hallo",
            "Open Safari\n(Before this, the user had asked: \"click Save\".)", "Safariを開いて、送信をクリックして", "메일을 열고 보내기를 클릭해줘", "Turn on dark mode",
        ] { check(first(request) == .routine, "“\(request)” keeps its fast first step") }
        var thought = [Message]()
        Agent.appendRound(
            to: &thought, content: "", calls: [HoloClient.ToolCall(id: "t", name: "wait", arguments: "{}")], outputs: ["ok"], reasoning: "The menu is open.")
        check(
            thought[0].json["reasoning_content"] as? String == "The menu is open." && thought[1].json["reasoning_content"] == nil,
            "kept reasoning goes back with its own turn")
        for i in 1...4 { Agent.appendRound(to: &thought, content: "", calls: [], outputs: [], reasoning: "step \(i)") }
        thought.append(.assistant("Halfway."))  // a side answer: no reasoning of its own
        thought.insert(.user("Open the menu"), at: 0)
        thought.append(.user("Close it"))
        for i in 5...9 { Agent.appendRound(to: &thought, content: "", calls: [], outputs: [], reasoning: "step \(i)") }
        func sent(_ task: String?) -> [String] { WorkingMemory.reasoning(thought, of: task).map(\.reasoning).filter { !$0.isEmpty } }
        check(sent("Close it") == (5...9).map { "step \($0)" }, "a request carries all the reasoning of its task, none of an earlier one")
        check(sent(nil).isEmpty && thought[1].reasoning == "The menu is open.", "none between tasks, and the history keeps it all")
        func uncertain(_ request: String, _ element: String = "") -> ThinkingDecision {
            let pointer = PointerAction(name: "click", args: ["x": 400, "y": 120, "element": element])
            return ThinkingDecision.choose(
                mode: "auto", adaptive: true, strategy: false, stuckSteps: 1,
                request: request, pointer: pointer)
        }
        check(
            uncertain("Uncheck notifications") == .verifyState && uncertain("Turn off Bluetooth").enabled,
            "check a setting before a second toggle")
        check(
            uncertain("Finish", "newsletter checkbox").enabled && uncertain("Finish", "Send").enabled,
            "previous selectable or sensitive target needs verification")
        check(
            uncertain("Delete this draft").enabled && uncertain("Open my calendar") == .recheck,
            "protect consequential requests while keeping ordinary navigation fast")
        let fast = decide(1).options(model: "fast"), recovery = decide(2).options(model: "fast")
        check(!fast.thinking && fast.maxTokens == 1024 && fast.reasoningEffort == nil, "small output budget for re-check")
        check(
            recovery.model == fast.model && recovery.thinking && recovery.maxTokens == 4096 && recovery.reasoningEffort == "low",
            "recovery keeps the model and gives it room for short reasoning")
        check(!ThinkingDecision.retry.enabled, "reasoning truncation retries without thinking")
    }

    // Feed synthetic capture samples through the production JPEG cache.
    await checkScreenWatcher()

    // Decide: P(yes) from the top log-probabilities of one token.
    let lp =
        #"{"choices":[{"message":{"content":"Yes"},"logprobs":{"content":[{"token":"Yes","logprob":-0.04,"top_logprobs":[{"token":"Yes","logprob":-0.04},{"token":"No","logprob":-3.79},{"token":"yes","logprob":-5.41}]}]}}]}"#
    let pyes = Decide.probability(fromResponse: Data(lp.utf8)) ?? -1
    check(pyes > 0.97 && pyes < 0.99, "P(yes) from yes/no log-probabilities (\(pyes))")
    check(
        Decide.probability(
            fromResponse: Data(#"{"choices":[{"logprobs":{"content":[{"token":"The","top_logprobs":[{"token":"The","logprob":-0.1}]}]}}]}"#.utf8))
            == nil,
        "no yes or no among the tokens: no probability")
    check(
        Decide.probability(fromResponse: Data(#"{"choices":[{"logprobs":{"content":[{"top_logprobs":[{"token":"Yes","logprob":-2.7}]}]}}]}"#.utf8)) == nil,
        "weak yes/no evidence is not permission")
}

// MARK: a model call that is asked again
@MainActor func retryChecks() async {
    let agent = Agent()
    _ = agent.connect("offline")
    var ran: [String] = []
    agent.executor.standIn = { ran.append($0) }
    agent.settings.thinking = "task"
    agent.settings.maxSteps = 4
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    var asked: [[Message]] = []
    /// One request whose model calls get these events, in order. No event after the last: a rate limit.
    func ask(_ request: String, _ replies: [[HoloClient.Event]?]) async -> Agent.Outcome {
        asked = []
        return await agent.workLoop(request, gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { history in
            asked.append(history)
            let reply = asked.count <= replies.count ? replies[asked.count - 1] : []
            return AsyncThrowingStream { stream in
                for event in reply ?? [.reasoning("cut short"), .content("Done, it is sent.")] { stream.yield(event) }
                stream.finish(throwing: reply == nil ? HoloClient.HoloError.rateLimited(retryAfter: 0, "test") : nil)
            }
        }
    }
    func answer(_ text: String) -> HoloClient.Event {
        .toolCall(HoloClient.ToolCall(id: text, name: "answer", arguments: #"{"content": "\#(text)"}"#))
    }
    for i in 1...4 { _ = await ask("Which folder is \(i)?", [[.reasoning("thought \(i)"), answer("Page \(i).")]]) }
    let outcome = await ask("Which folder is 5?", [nil, nil, [answer("Page 5.")]])
    guard asked.count == 3, case .answered("Page 5.") = outcome else {
        return check(false, "two rate limits, then the answer: \(asked.count) calls, \(outcome)")
    }
    check(
        asked.allSatisfy { $0.count == asked[0].count && $0.map(\.reasoning) == asked[0].map(\.reasoning) },
        "a call asked again carries the same kept reasoning, and nothing of the call that failed")
    let resumed = await ask("Which folder is 6?", [nil, [.content("Page 6.")]])
    if case .answered("Page 6.") = resumed {} else { check(false, "a reply cut by a rate limit is not taken as the report: \(resumed)") }
    check(asked.count == 2 && ran.isEmpty, "each reply is judged once, and nothing touches the screen")

    // From a real run: the second request, on the home page again, was answered with what the first one had found.
    let click = HoloClient.Event.toolCall(HoloClient.ToolCall(id: "c", name: "click", arguments: #"{"element": "Photo", "x": 400, "y": 500}"#))
    _ = await ask("Find a photo of Saturn taken by Cassini, open it, and tell me what it shows.", [[click, answer("Saturn and its rings.")]])
    let again = await ask("Find a photo of Saturn taken by Cassini, open it and describe it.", [[.content("Saturn.")], [.content("Jupiter.")]])
    if case .answered("Jupiter.") = again {} else { check(false, "an answer from memory is not taken: \(again)") }
    check(asked.count == 2 && String(describing: asked[1].last).contains("asks for this again"), "Holo is told to do it again")
    _ = await ask("What is the name of the photo?", [[.content("Rings.")]])
    check(asked.count == 1, "a question about the result is answered at once")
}
