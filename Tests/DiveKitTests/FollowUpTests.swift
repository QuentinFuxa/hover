import XCTest
@testable import DiveKit

final class FollowUpTests: XCTestCase {
    func testARequestSoonAfterAReplyFollowsUp() {
        XCTAssertTrue(Agent.followsUp(endedAt: 1_000, now: 1_010))
        XCTAssertFalse(Agent.followsUp(endedAt: 1_000, now: 1_000 + Agent.followUpWindow))
        XCTAssertFalse(Agent.followsUp(endedAt: nil, now: 1_010), "nothing before it, or a task stopped partway")
    }

    /// A question, then an action on its answer: a week of meetings is on screen, and only the answer says which one "it" is.
    @MainActor
    func testMoveItReachesHoloWithTheAnswerThatSaysWhatItIs() async {
        let first = "When is my next meeting with Camille?", reply = "Budget review, Thursday at 3 pm."
        for continuing in [true, false] {
            let agent = Agent()
            _ = agent.connect("offline")
            agent.openConversation("system", continuing: false)
            _ = await ask(agent, first, reply: reply)
            agent.openConversation("system", continuing: continuing)
            let sent = await ask(agent, "Move it to Friday", reply: "Budget review is now on Friday at 3 pm.")

            let words = sent.compactMap(\.text)
            let answers = sent.flatMap(\.toolCalls).map(\.arguments)
            XCTAssertEqual(words.contains { $0.contains(first) }, continuing)
            XCTAssertEqual(answers.contains { $0.contains(reply) } || words.contains { $0.contains(reply) }, continuing)
            XCTAssertTrue(words.contains { $0.contains("Move it to Friday") })
        }
    }

    @MainActor
    func testNothingFollowsAForgottenConversation() async {
        let first = "When is my next meeting with Camille?", reply = "Budget review, Thursday at 3 pm. Shall I move it?"
        let agent = Agent()
        _ = agent.connect("offline")
        agent.openConversation("system", continuing: false)
        _ = await ask(agent, first, reply: reply)
        agent.start("Forget everything")
        XCTAssertNil(agent.lastTask)
        XCTAssertTrue(agent.wait.reply.isEmpty && agent.openRequests.isEmpty)
        agent.openConversation("system", continuing: true)
        let sent = await ask(agent, "Find a flat in Lyon", reply: "Here are three.")
        XCTAssertFalse(sent.contains { $0.text?.contains(first) == true || $0.toolCalls.contains { $0.arguments.contains(reply) } })
        XCTAssertTrue(sent.contains { $0.text?.contains("Find a flat in Lyon") == true })
    }

    /// The messages Holo gets for `request`, which it answers with `reply`.
    @MainActor
    private func ask(_ agent: Agent, _ request: String, reply: String) async -> [Message] {
        let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
        var sent: [Message] = []
        _ = await agent.workLoop(request, gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { history in
            if sent.isEmpty { sent = history }
            return AsyncThrowingStream {
                $0.yield(.toolCall(.init(id: "a", name: "answer", arguments: "{\"content\":\"\(reply)\"}")))
                $0.finish()
            }
        }
        return sent
    }
}
