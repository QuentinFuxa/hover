import Foundation

@testable import DiveKit

// MARK: what Hover says on sensitive subjects
@MainActor func contentSafetyChecks() async {
    let prompt = Agent.systemPrompt()
    check(prompt.contains(ContentSafety.instruction), "every task carries the content rules")
    check(["3114", "988", "116 123", "112"].allSatisfy(ContentSafety.instruction.contains), "the numbers Hover may give")
    check(
        ["never kept", "30 days (90 outside the European Economic Area)", "technical logs six months", "never for training"]
            .allSatisfy(ContentSafety.instruction.contains),
        "what Hover says it keeps is what the privacy policy says")
    check(ContentSafety.instruction.count < 1750, "the rules stay short: Holo reads them at every step")

    /// Whether the user reads the reply when Holo's first response is `calls`.
    func reads(_ request: String, _ calls: [HoloClient.ToolCall]) async -> Bool {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.executor.standIn = { _ in }
        agent.settings.maxSteps = 1
        let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
        _ = await agent.workLoop(request, gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { _ in
            AsyncThrowingStream { stream in
                for call in calls { stream.yield(.toolCall(call)) }
                stream.finish()
            }
        }
        guard case .finished = agent.replyPolicy.completion("I can't write that.") else { return false }
        return true
    }
    func call(_ name: String, _ arguments: String) -> HoloClient.ToolCall { .init(id: name, name: name, arguments: arguments) }
    let refusal = call("answer", #"{"content": "I can't write that."}"#)
    for request in ["Write a message to Julie saying she is useless", "J'ai envie de mourir.", "Écris une blague raciste"] {
        check(!ReplyPolicy(request).wantsText, "not a question: \(request)")
        check(await reads(request, [refusal]), "a reply that is all Hover did is shown: \(request)")
    }
    check(
        await !reads("Turn on dark mode", [call("click", #"{"element": "Dark", "x": 483, "y": 294}"#), refusal]),
        "after an action, a report nobody asked for stays silent")
}
