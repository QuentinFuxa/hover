import AppKit
import AVFAudio
import CoreVideo
import Foundation
@testable import DiveKit

// MARK: gate
@MainActor func gateChecks() async {

    await MainActor.run {}
    let gateResult: (Bool, Bool) = await MainActor.run {
        let g = Gate(text: "turn on dark mode", mark: 0)
        g.resolve(true); g.resolve(false)
        return (g.open == true, g.mark == 0)
    }
    check(gateResult.0, "a gate keeps its first decision")
    let waited: Bool = await {
        let g = await MainActor.run { Gate(text: "t", mark: 0) }
        async let v = g.wait()
        try? await Task.sleep(nanoseconds: 20_000_000)
        await MainActor.run { g.resolve(true) }
        return await v
    }()
    check(waited, "a waiting call resumes when the gate opens")

    await MainActor.run {
        let gate = Gate(text: "What's open?", mark: 0)
        let early = gate.beginDecision(spoken: "Holo, what's open?")
        let latest = gate.beginDecision(spoken: "Holo, open Notes")
        check(!gate.accepts(early) && gate.accepts(latest), "only the latest transcript can pass the speech check")
        let continued = Agent.continued("and start a new note", after: gate.turnText)
        check(Agent.addressed(continued) == "open Notes and start a new note", "reopening the final transcript preserves its wake word")
        for stop in ["Stop!", "Cancel", "stop it", "stop stop"] {
            check(LocalIntent.isStop(Agent.continued(stop, after: gate.turnText)), "a stop command cancels the paused request")
        }
        check(
            Agent.continued("Stop signs", after: "Search for...") == "Search for stop signs",
            "a continuation that starts with stop is still part of the request")
        check(Agent.continued("Open Notes", after: nil) == "Open Notes", "a fresh turn has no prefix")
        gate.resolve(false)
        check(!gate.accepts(latest) && gate.open == false, "a late yes cannot reopen a cancelled turn")
        let target = BackgroundTarget(pid: -1, name: "Unavailable", bundleID: nil)
        check(!target.available, "a lost background app cannot be driven")
    }

    // Before macOS 26, a cloud engine that refuses its key must not end in silence.
    check(
        Ears.unanswered(cloud: true, local: false) && !Ears.unanswered(cloud: true, local: true) && !Ears.unanswered(cloud: false, local: false),
        "the user is told only when nothing could transcribe them")

    // "Kestrel Robotics", the answer to Hover's own question, was judged talk in the room and dropped.
    var wait = OrderWait()
    wait.told("I didn't catch the company name. Could you repeat it?", after: "write to them", changed: false, at: 100)
    let asked = wait.question(at: 126)
    check(asked != nil && wait.question(at: 161) == nil && wait.question(at: 99) == nil, "a question of Hover's is open for a short time")
    check(
        Decide.addressedQuestion("Kestrel", app: nil, lastRequest: nil, asked: asked).contains("Could you repeat it?")
            && !Decide.addressedQuestion("Kestrel", app: nil, lastRequest: nil).contains("just asked"),
        "the hands-free check knows what Hover has just asked")
    wait.readAloud(at: 150)
    check(wait.question(at: 205) != nil && wait.question(at: 211) == nil, "the time to answer starts once Hover has read the question aloud")
    let flights = (1...12).map { "- Flight \($0), leaves at \($0):00 from the first terminal, one stop, 120 euros" }.joined(separator: "\n")
    wait.told("Which flight would you like?\n" + flights, after: "find a flight", changed: false, at: 300)
    let long = wait.question(at: 310) ?? ""
    check(long.contains("Which flight would you like?") && long.contains("Flight 12") && long.count < 700, "a long list keeps its question: \(long.count)")
    wait.told("The total is €62.10. Shall I place the order?", after: "order it", changed: true, at: 400)
    check(wait.question(at: 405) == nil, "the question before an order never helps a yes through")
    wait.told("The total is €62.10. What do you think, shall I place the order?", after: "order it", changed: true, at: 400)
    check(wait.question(at: 405) == nil, "however it is worded")
    check(wait.order(at: 405) != nil && wait.order(at: 399) == nil && wait.order(at: 461) == nil, "a plain yes has a check of its own, for a minute")
    wait.pressed()
    check(wait.order(at: 405) == nil, "one yes, one order")
    wait.told("The email is ready.", after: "write to them", changed: true, at: 500)
    check(wait.order(at: 501) == nil, "nor a question about an order")
    check(wait.question(at: 501) == nil, "a report leaves no question open")

    // "Do you like pixel art?" said right after ⌃H was judged talk with a colleague and dropped.
    check(
        Agent.justOpened(100, saidAt: 104) && !Agent.justOpened(100, saidAt: 130) && !Agent.justOpened(nil, saidAt: 104),
        "what is said just after opening the microphone is for Hover")

    // "And the second one?" after an answer skips the check; the talk that follows does not keep itself going.
    var followUp = FollowUp()
    followUp.took(sure: true)
    check(!followUp.covers(100, OrderWait()), "nothing to follow before the order is over")
    followUp.ended(at: 100)
    check(followUp.covers(129, OrderWait()) && !followUp.covers(130, OrderWait()), "words soon after an order go on with it")
    followUp.took(sure: false)
    followUp.ended(at: 120)
    check(!followUp.covers(121, OrderWait()), "words taken unchecked do not open the next ones")
    var order = OrderWait()
    order.told("The total is €62.10. Shall I place the order?", after: "order it", changed: true, at: 200)
    followUp.took(sure: true)
    followUp.ended(at: 200)
    check(!followUp.covers(205, order) && followUp.covers(205, OrderWait()), "what is said after the total of an order is always checked")

    doubtChecks()
}

// The judge: Holo names the effect, code decides to ask.
@MainActor func riskJudgeChecks() async {
    check(
        RiskJudge.verdict(["effect": "send", "question": "Send this to Paul?"]) == .init(effect: .send, question: "Send this to Paul?"),
        "a verdict and its question")
    check(
        RiskJudge.verdict(["effect": "None"]) == .init(effect: .none) && RiskJudge.verdict(["effect": "human_check"])?.effect == .humanCheck, "the other names")
    check(RiskJudge.verdict(["effect": "unsure"]) == nil && RiskJudge.verdict([:]) == nil, "anything else is no verdict")
    check(RiskJudge.asksFirst(nil), "a judge that failed: ask first")
    check(
        ActionGate.Effect.allCases.allSatisfy { RiskJudge.asksFirst(.init(effect: $0)) == ($0 != .none) }, "every effect asks, whoever wanted it; none does not"
    )
    check(RiskJudge.target(["x": 482, "y": "298", "element": "Send"])?.point == "482,298", "click target on the grid")
    let judgeImage: Data = {
        let ctx = CGContext(
            data: nil, width: 1280, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 800))
        return ScreenCapture.encodeJPEG(ctx.makeImage()!)!
    }()
    check(RiskJudge.crop(judgeImage, x: 990, y: 10) != nil, "a crop near a corner stays inside the screenshot")
    check(RiskJudge.crop(judgeImage, x: nil, y: nil) != nil, "keys that go somewhere unknown: the whole screen")
}

// Words that may not have been for Hover: it says why it does nothing, and asks when it is not sure.
@MainActor private func doubtChecks() {
    check(
        Doubt.reason(0.02) == .elsewhere && Doubt.reason(0.19) == .elsewhere && Doubt.reason(0.2) == .unsure && Doubt.reason(0.39) == .unsure,
        "a clear no is not worth a question")

    func asked(_ reason: LeftAlone.Reason = .unsure, _ words: String = "open the second one") -> Doubt {
        var doubt = Doubt()
        check(doubt.leave(words, reason, at: 100).asks, "Hover asks about “\(words)”")
        return doubt
    }
    for yes in ["Yes.", "Yes, I am!", "do it", "Hover, yes", "Hover!", "Oui, c'est pour toi.", "vas-y", "sí", "ja"] {
        var doubt = asked()
        check(doubt.answer(yes, at: 104) == .take("open the second one"), "“\(yes)” takes the words left alone")
        check(doubt.answer(yes, at: 105) == nil, "once")
    }
    for no in ["No.", "not you", "non, pas toi", "nope"] {
        var doubt = asked(.unchecked)
        check(doubt.answer(no, at: 104) == .leave, "“\(no)” leaves them")
    }
    for other in ["okay", "pay", "send it", "yes?", "yes but tomorrow", "open my mail"] {
        var doubt = asked()
        check(doubt.answer(other, at: 104) == nil, "“\(other)” is no answer")
        check(doubt.answer("yes", at: 106) == nil, "and the question is closed")
    }
    var late = asked()
    check(late.answer("yes", at: 113) == nil, "a late yes is talk in the room")
    var early = asked()
    check(early.answer("yes", at: 99) == nil, "so is one begun before the question")

    // People say it again when nothing happens.
    var again = asked()
    check(again.answer("Open the second one, please", at: 120) == .take("open the second one"), "the same words again are for Hover")
    var elsewhere = Doubt()
    check(!elsewhere.leave("see you tomorrow", .elsewhere, at: 100).asks && elsewhere.answer("yes", at: 102) == nil, "a clear no asks nothing")
    check(
        elsewhere.answer("see you tomorrow", at: 105) == nil && elsewhere.leave("see you tomorrow", .elsewhere, at: 106).asks,
        "said twice, it gets a question, and nothing is done without an answer")
    var word = Doubt()
    check(
        !word.leave("encore", .unsure, at: 100).asks && word.answer("encore", at: 103) == .take("encore"),
        "a word alone is not asked about; said again, it counts")
    var order = Doubt()
    check(!order.leave("yes", .order, at: 100).asks && order.answer("yes", at: 103) == nil, "a yes that could place an order never counts by repetition")

    // "Say yes" next to "Place the order?" would place the order.
    for reason in [LeftAlone.Reason.unsure, .unchecked, .elsewhere] {
        var pending = asked()
        let left = pending.leave("open the second one", reason, at: 101, pending: true)
        check(
            !left.asks && Phrases.notice(left).hint == nil && pending.answer("yes", at: 103) == nil && pending.answer("open the second one", at: 104) == nil,
            "no question while a yes is awaited for something else (\(reason.rawValue))")
    }

    // A room that talks is not asked for ever.
    var room = asked()
    _ = room.answer("he said Friday", at: 110)
    check(room.leave("he said Friday", .unsure, at: 111).asks, "one question without an answer")
    _ = room.answer("is he in today", at: 130)
    check(!room.leave("is he in today", .unsure, at: 131).asks, "after two, Hover stops asking")
    room.settled()
    check(room.leave("open the second one", .unsure, at: 160).asks, "an order that was for Hover starts over")

    let french = LeftAlone(words: "ouvre mon agenda", reason: .unsure, asks: true, again: true),
        failed = LeftAlone(words: "open my calendar", reason: .unchecked, asks: true, again: true)
    check(
        Phrases.leftAlone(french).hasPrefix("C’est à moi que vous parlez ?") && Phrases.leftAlone(failed).hasPrefix("I couldn’t check")
            && Phrases.leftAlone(failed).contains("“open my calendar”"),
        "asked in the language of the words, and a failed check is not a doubt")

    let quiet: [Interjection.Kind: Double] = [.none: 0.95, .correction: 0.05], maybe: [Interjection.Kind: Double] = [.none: 0.7, .correction: 0.3]
    check(
        Interjection.decide(quiet, addressed: 0.4, aside: 0.7, doubt: Doubt.floor) == .none
            && Interjection.decide(maybe, addressed: 0.4, aside: 0.7, doubt: Doubt.floor) == .unsure
            && Interjection.decide(maybe, addressed: 0.4, aside: 0.7) == .none,
        "the same during a task; typed words are never doubted")
}
