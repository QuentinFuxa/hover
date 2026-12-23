@testable import DiveKit

/// The line the user reads between two actions.
func captionChecks() {
    var caption = StepCaption()
    check(caption.waiting(reasoning: false, start: "Working on it…") == "Working on it…", "one word until the first action")
    caption.acted("Clicking Search")
    check(caption.waiting(reasoning: false, start: "Working on it…") == "Clicking Search", "then what it did last")
    check(
        caption.waiting(reasoning: true, start: "") == StepCaption.reasoning && caption.waiting(reasoning: false, start: "") == "Clicking Search",
        "harder only while the model reasons")

    var orb = CalmState()
    var seen: [CalmState.Shown] = []
    func play(_ steps: [(at: Double, state: CalmState.Shown)], until end: Double, lasting: Double = 0) {
        seen = [orb.shown]
        var steps = steps[...]
        for tick in stride(from: steps.first!.at, through: end, by: 0.1) {
            while let step = steps.first, step.at <= tick + 0.001 { orb.now(step.state, lasting: lasting, at: tick); steps.removeFirst() }
            _ = orb.change(at: tick)
            if seen.last != orb.shown { seen.append(orb.shown) }
        }
    }
    play([(0, .listening), (5, .working), (5.2, .working), (5.4, .listening)], until: 5.8)
    check(seen == [.off, .listening, .working], "a quick action still shows for a second")
    play([(6, .listening)], until: 8)
    check(seen == [.working, .listening], "then Hover listens")
    play([(9, .working), (9.1, .listening), (9.2, .working), (9.3, .listening), (9.4, .working)], until: 12)
    check(seen == [.listening, .working], "no flicker between two states")
    play([(20, .listening), (20.2, .working)], until: 22, lasting: 0.4)
    check(seen == [.working], "a cough does not interrupt the task's state")
    play([(22.1, .delayed("slow")), (22.2, .working)], until: 24)
    check(seen == [.working, .delayed("slow"), .working], "a slow model is said for a second at least")
    play([(25, .working), (25.1, .asking)], until: 25.1)
    check(seen == [.working, .asking], "a question shows at once")
    play([(25.2, .working), (25.3, .failed)], until: 25.3)
    check(seen == [.asking, .working, .failed], "a failure too")
    play([(25.4, .listening), (25.5, .off)], until: 25.5)
    check(seen == [.failed, .listening, .off], "and turning Hover off")
}
