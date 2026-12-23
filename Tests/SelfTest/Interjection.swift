import Foundation
@testable import DiveKit

// Interjection: words that arrive during a task, sorted from one token's log-probabilities.
@MainActor func interjectionChecks() async {
    let letters = ["A", "B", "C", "D"]
    let lp =
        #"{"choices":[{"logprobs":{"content":[{"token":"C","top_logprobs":[{"token":"C","logprob":-0.22},{"token":"B","logprob":-1.7},{"token":" c","logprob":-6.0},{"token":"The","logprob":-7.0}]}]}}]}"#
    let p = Decide.distribution(fromResponse: Data(lp.utf8), letters: letters) ?? [:]
    check(abs((p["C"] ?? 0) + (p["B"] ?? 0) - 1) < 1e-9 && (p["C"] ?? 0) > 0.8 && p["A"] == nil, "letters renormalised over the letters offered")
    check(
        Decide.distribution(
            fromResponse: Data(
                #"{"choices":[{"logprobs":{"content":[{"token":"The","top_logprobs":[{"token":"The","logprob":-0.1},{"token":"C","logprob":-3.0}]}]}}]}"#.utf8),
            letters: letters) == nil,
        "a model that is not answering with a letter gives no verdict")
    check(Decide.distribution(fromResponse: Data(lp.utf8), letters: ["A", "D"]) == nil, "only the letters offered count")
    check(Interjection.decide(Interjection.kinds(p), addressed: 0.5, aside: 0.7) == .question, "a confident question is answered beside the task")
    check(Interjection.decide([.question: 0.6, .correction: 0.4], addressed: 0.5, aside: 0.7) == .correction, "in doubt, words stay a correction")
    check(
        Interjection.decide([.replacement: 0.6, .correction: 0.4], addressed: 0.5, aside: 0.7) == .correction
            && Interjection.decide([.replacement: 0.9, .correction: 0.1], addressed: 0.5, aside: 0.7) == .replacement,
        "only a clear new task replaces the running one")
    check(Interjection.decide([.none: 0.6, .question: 0.4], addressed: 0.5, aside: 0.7) == .none, "probably not for Hover: left alone")
    check(
        Interjection.decide([.none: 0.3, .question: 0.6, .correction: 0.1], addressed: 0.5, aside: 0.7) == .question,
        "the kind is judged among what is for Hover")
    check(
        Interjection.decide([:], addressed: 0, aside: 0.7) == .correction && Interjection.decide([.none: 1], addressed: 0, aside: 0.7) == .none,
        "nothing known is a correction; nothing for Hover is nothing")
    let sure = Interjection.addressed(handsFree: false, threshold: 0.5, aside: 0.7)
    check(
        Interjection.addressed(handsFree: true, threshold: 0.5, aside: 0.7) == 0.5
            && Interjection.decide([.none: 0.6, .correction: 0.4], addressed: sure, aside: 0.7) == .correction
            && Interjection.decide([.none: 0.9, .correction: 0.1], addressed: sure, aside: 0.7) == .none,
        "typed words are dropped only on a confident verdict: \"thanks\" does not restart the step")
    let typed = Interjection.prompt("where are you at", task: "book a table", app: "Safari", handsFree: false)
    let heard = Interjection.prompt("where are you at", task: "book a table", app: nil, handsFree: true)
    check(
        typed.contains("\nA. Nothing to act on") && !typed.contains("open-plan") && typed.contains("book a table") && typed.contains("where are you at")
            && typed.contains("Safari")
            && heard.contains("\nA. Not for the assistant") && !heard.contains("The app in front"), "the judge's question")
    check(
        Interjection.rules("okay, find Marius Diaz on LinkedIn") == .replacement && Interjection.rules("you") == .none
            && Interjection.rules("no, the other window") == .correction && Interjection.rules("where are you at") == .correction,
        "the word rules never find a question")
    // The queue the work loop waits for: order kept, nothing lost, "stop" forgets.
    func verdict(_ kind: Interjection.Kind, after ms: UInt64) -> Task<Interjection.Kind, Never> {
        Task {
            try? await Task.sleep(nanoseconds: ms * 1_000_000); return kind
        }
    }
    let queue = Interjection.Queue()
    var handled: [Interjection.Kind] = []
    queue.add(verdict(.correction, after: 60)) { kind in
        handled.append(kind)
        queue.add(verdict(.replacement, after: 10)) { handled.append($0) }
    }
    queue.add(verdict(.question, after: 0)) { handled.append($0) }
    await queue.settled()
    check(handled == [.correction, .question, .replacement], "words are handled in the order they came, and the loop waits for all of them")
    handled = []
    queue.add(verdict(.replacement, after: 20)) { handled.append($0) }
    queue.drop()
    queue.add(verdict(.correction, after: 0)) { handled.append($0) }
    await queue.settled()
    check(handled == [.correction], "stop forgets the words still being sorted, not the ones that follow")
    // The side call: the acting loop's request untouched, then the question; only an answer comes out of it.
    let base: [Message] = [.system("S"), .user("The user says: book a table")]
    let side = Interjection.messages(after: base, prior: [(question: "how far?", answer: "Halfway.")], question: "what's on screen?", screen: Data([1, 2, 3]))
    check(side.count == 5 && Array(side.prefix(2)) == base, "the acting loop's request is the prefix, untouched")
    check(side[2] == .user("The user says: how far?") && side[3] == .assistant("Halfway."), "earlier side answers come first")
    var task = base
    let look = HoloClient.ToolCall(id: "1", name: "scroll", arguments: "{}")
    Agent.appendRound(to: &task, content: "", calls: [look], outputs: ["✓"], reasoning: "The total is further down.")
    let during = Interjection.messages(after: task, prior: [], question: "what's on screen?", screen: nil)
    check(
        Array(during.prefix(task.count)) == task && during[base.count].json["reasoning_content"] as? String == "The total is further down.",
        "a side question keeps the reasoning of the task")
    let asked = side[4].closingText ?? ""
    check(
        side[4].role == .user && side[4].parts?.contains(.jpeg(Data([1, 2, 3]))) == true
            && asked.contains("what's on screen?") && asked.contains("neither ends the task nor changes it"),
        "the question comes last, with the screen as it is")
    check(Interjection.messages(after: base, prior: [], question: "q", screen: nil).last?.parts?.count == 1, "no picture when the screen is not captured")
    check(
        Interjection.answer(tool: .init(id: "1", name: "answer", arguments: #"{"content":" Halfway. "}"#), content: "") == "Halfway."
            && Interjection.answer(tool: nil, content: " Two steps left. ") == "Two steps left.", "the answer tool's text, else plain text")
    check(
        Interjection.answer(tool: .init(id: "1", name: "click", arguments: #"{"x":1,"y":2}"#), content: "") == nil
            && Interjection.answer(tool: nil, content: "  ") == nil, "another tool is never an answer, and never an action")
    var only = HoloClient.Options(); only.model = "holo4-27b"; only.onlyTool = "answer"
    let forced = HoloClient(apiKey: "k").body(messages: base, tools: HoloTools.schemas, options: only)
    check(
        ((forced["tool_choice"] as? [String: Any])?["function"] as? [String: Any])?["name"] as? String == "answer"
            && (forced["tools"] as? [[String: Any]])?.count == HoloTools.schemas.count, "a side call names its one tool and keeps the same tool list")
    only.onlyTool = nil
    check(
        HoloClient(apiKey: "k").body(messages: base, tools: HoloTools.schemas, options: only)["tool_choice"] is String,
        "other calls keep the server's tool choice")
}
