import XCTest
@testable import DiveKit

final class AgentRetryTests: XCTestCase {
    @MainActor
    func testRecoveryNoteSurvivesRateLimitUntilAccepted() async {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.settings.maxSteps = 3
        let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
        var observations: [String] = []
        _ = await agent.workLoop("Find the green folder", gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { history in
            observations.append(history.last?.closingText ?? "")
            let (events, continuation) = AsyncThrowingStream.makeStream(of: HoloClient.Event.self)
            switch observations.count {
            case 1: continuation.finish()  // Empty reply prompts the agent to ask for a tool call.
            case 2: continuation.finish(throwing: HoloClient.HoloError.rateLimited(retryAfter: 0, "test"))
            case 3:
                continuation.yield(.content("I will click the button."))
                continuation.finish()
            default: continuation.finish()
            }
            return events
        }
        guard observations.count == 4 else { return XCTFail("Expected three turns and one retry") }
        for observation in observations[1...2] {
            XCTAssertEqual(observation.components(separatedBy: "Call a tool:").count, 2)
        }
        XCTAssertFalse(observations[3].contains("Call a tool:"))
        XCTAssertTrue(observations[3].contains("You described an action"))
    }

    @MainActor
    func testRateLimitedTaskLeavesReplacementHistoryIntact() async {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.settings.maxSteps = 2
        let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
        let (backoff, signal) = AsyncStream.makeStream(of: Void.self)
        agent.onPhase = { phase in
            if case .delayed = phase { signal.yield() }
        }
        let original = Task {
            defer { signal.finish() }
            return await agent.workLoop("Find the green folder", gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { _ in
                AsyncThrowingStream { $0.finish(throwing: HoloClient.HoloError.rateLimited(retryAfter: 0, "test")) }
            }
        }
        var events = backoff.makeAsyncIterator()
        guard await events.next() != nil else { return XCTFail("Expected rate-limit backoff") }
        agent.stop(nil)

        // Keep the new observation at the end of history until the old retry wakes.
        var histories: [[Message]] = []
        _ = await agent.workLoop("Find the blue folder", gen: 1, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { history in
            histories.append(history)
            if histories.count == 1 {
                return AsyncThrowingStream { continuation in
                    Task {
                        _ = await original.value
                        continuation.finish()
                    }
                }
            }
            return AsyncThrowingStream { $0.finish() }
        }
        guard histories.count == 2 else { return XCTFail("Expected two replacement turns") }
        XCTAssertTrue(histories[1].starts(with: histories[0]))
        guard case .aborted = await original.value else { return XCTFail("The old task retried") }
    }
}
