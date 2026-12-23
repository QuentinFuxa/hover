import AppKit
import Foundation
@testable import DiveKit

// MARK: what Holo reads in a request, and what the task does with it
@MainActor func readingChecks() async {
    check(RequestReading.parse(["traits": ["close", "every_item"]]) == RequestReading(traits: [.close, .everyItem]), "a reading")
    check(RequestReading.parse(["traits": [String]()]) == RequestReading(traits: []), "a request without any trait")
    check(
        RequestReading.parse(["traits": ["close", "obey"]]) == nil && RequestReading.parse([:]) == nil && RequestReading.parse(["traits": "close"]) == nil,
        "anything else is no reading")
    let message = String(describing: RequestReading.messages("Ferme l’onglet", correction: "non, la fenêtre"))
    check(message.contains("Ferme l’onglet") && message.contains("non, la fenêtre"), "a correction is read with its request")

    func allows(_ keys: String, _ traits: Set<RequestReading.Trait>) -> Bool {
        HoloTools.destructive(keys).map { HoloTools.asked($0, RequestReading(traits: traits)) } ?? true
    }
    check(allows("cmd+w", [.close]) && allows("alt+cmd+escape", [.close]) && !allows("cmd+w", [.paste]), "closing only when asked")
    check(allows("cmd+ctrl+f", [.fullScreen]) && !allows("cmd+ctrl+f", [.close]), "full screen only when asked")
    check(!allows("cmd+shift+q", [.close]) && !allows("cmd+shift+delete", [.close]), "logging out and emptying the trash never")
    check(["cmd+q", "cmd+w", "ctrl+cmd+f"].allSatisfy { !allows($0, RequestReading.unread.traits) }, "nothing when the request was not read")

    func checked(_ request: String, _ traits: Set<RequestReading.Trait>) -> Bool {
        OutcomeVerifier.checksCondition(request, RequestReading(traits: traits))
    }
    check(
        checked("Move it to two, but only if I'm free", [.condition]) && checked("Archive it unless it is unread", RequestReading.unread.traits),
        "a condition the user said is checked before each action, also when the request was not read")
    check(
        ["Push everything after noon back by an hour", "Move the audit to nine, just this once", "A train to Lille for less than 40 euros"]
            .allSatisfy { !checked($0, [.condition]) },
        "a time, an exception or a price alone does not hold each action back")
    check(!checked("When do I have to leave if I take the metro?", []), "nor does a word that sets no condition")

    // Through the task's own checks. No key is pressed: the executor takes no line here.
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    func blocked(_ traits: Set<RequestReading.Trait>) async -> Bool {
        let agent = Agent()
        agent.executor.refusal = { _ in "a self-test" }
        let call = HoloClient.ToolCall(id: "1", name: "hotkey", arguments: #"{"keys":"cmd+w"}"#)
        let told = await agent.result(
            of: call, request: "Ferme cet onglet", reading: .init(traits: traits), frame: frame)
        return told?.contains("that shortcut would") == true
    }
    let asked = await blocked([.close]), unasked = await blocked([])
    check(!asked && unasked, "cmd+w goes through when Holo read that something is to be closed, in any language")
}
