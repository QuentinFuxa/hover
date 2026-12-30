import Foundation

/// Words that reach Hover while a task runs.
///
/// One short Holo call (`Decide.choose`, one token) says what they are; code decides what happens to them. A
/// correction goes into the task, a question is answered beside it while the task carries on, a different task
/// replaces it, and talk that is not for Hover is left alone. Only a confident verdict takes words away from the
/// task: in doubt they are a correction, which is what every sentence was before.
public enum Interjection {
    public enum Kind: String, Sendable, CaseIterable {
        case none, correction, question, replacement
        /// Left alone like `none`, but they may have been for Hover, or no model said.
        case unsure, unchecked

        /// Why the words are left alone, if they are.
        var left: LeftAlone.Reason? {
            switch self {
            case .none: .elsewhere
            case .unsure: .unsure
            case .unchecked: .unchecked
            case .correction, .question, .replacement: nil
            }
        }
    }

    public static let letters: [(letter: String, kind: Kind)] = [("A", .none), ("B", .correction), ("C", .question), ("D", .replacement)]

    /// How likely the words must be meant for Hover to count. The microphone hears the whole room; typed words, push
    /// to talk and the wake word are for Hover, so only a confident "nothing to act on" drops them.
    public static func addressed(handsFree: Bool, threshold: Double, aside: Double) -> Double {
        handsFree ? threshold : 1 - aside
    }

    /// `remembers`: they may also ask for something to be kept (`Memory`), which an answer beside the task cannot do.
    public static func prompt(_ text: String, task: String, app: String?, handsFree: Bool, remembers: Bool = false) -> String {
        var q =
            "An assistant operates the user's Mac: it opens apps and sites, clicks, types, reads the screen and answers "
            + "questions. It is in the middle of a task, and the user just " + (handsFree ? "said" : "told it") + " something."
        if handsFree {
            q += " The microphone is always on in an open-plan office, so the words may be meant for a colleague, a call or nobody."
        }
        q += "\nThe task under way: \u{201C}\(task)\u{201D}."
        if let app { q += "\nThe app in front: \(app)." }
        q += "\nThe user's words: \u{201C}\(text)\u{201D}"
        q += "\nWhat are these words?"
        q +=
            "\nA. "
            + (handsFree
                ? "Not for the assistant: talk with another person, thinking aloud, a bare acknowledgement."
                : "Nothing to act on or to answer: a bare acknowledgement, thanks.")
        q +=
            "\nB. A change to the task under way: a correction, a missing detail, another target or way of doing it, "
            + "something more to do or to report at the end, " + (remembers ? "something to remember or to forget, " : "")
            + "\u{201C}wait\u{201D}, \u{201C}go on\u{201D}."
            + "\nC. A question or a remark to answer in words while the task carries on unchanged: how far it has got, what "
            + "it sees on screen, anything that asks for no action."
            + "\nD. A different task that replaces the one under way."
        return q
    }

    /// The judge's letters as kinds.
    public static func kinds(_ p: [String: Double]) -> [Kind: Double] {
        var out: [Kind: Double] = [:]
        for (letter, kind) in letters { if let v = p[letter] { out[kind] = v } }
        return out
    }

    /// `addressed`: how likely the words must be meant for Hover to count at all. `aside`: how much of the rest
    /// a question (or another task) needs before the words leave the task; below it they are a correction.
    /// `doubt`: how likely the words must be meant for Hover to ask, when they do not count.
    public static func decide(_ p: [Kind: Double], addressed: Double, aside: Double, doubt: Double? = nil) -> Kind {
        let rest = 1 - (p[.none] ?? 0)
        guard rest > 0, rest >= addressed else { return doubt.map { rest >= $0 } == true ? .unsure : .none }
        if (p[.question] ?? 0) / rest >= aside { return .question }
        if (p[.replacement] ?? 0) / rest >= aside { return .replacement }
        return .correction
    }

    /// A plain yes is neither a question nor another task: it can be the answer to what Hover is asking.
    static func checked(_ kind: Kind, _ text: String) -> Kind {
        (kind == .question || kind == .replacement) && OrderGate.approves(text) ? .correction : kind
    }

    /// Without a judge (a self-hosted model, `asides` off): word rules. They never find a question.
    public static func rules(_ text: String) -> Kind {
        if Agent.isNewTask(text) { return .replacement }
        // "you", "okay": not worth stopping the task for.
        if Agent.normalize(text).split(separator: " ").count < 2, !Agent.isCorrection(text) { return .none }
        return .correction
    }

    /// Words whose verdict is awaited, handled one after the other in the order they came, however fast each verdict is.
    @MainActor final class Queue {
        private var last: Task<Void, Never>?
        private var epoch = 0

        func add(_ verdict: Task<Kind, Never>, then handle: @escaping @MainActor (Kind) -> Void) {
            let earlier = last, epoch = epoch
            last = Task { @MainActor [weak self] in
                await earlier?.value
                let kind = await verdict.value
                guard let self, self.epoch == epoch else { return }
                handle(kind)
            }
        }

        /// "Stop": what was still being sorted is forgotten.
        func drop() { epoch &+= 1 }

        /// Returns once every word that came so far, or meanwhile, is handled.
        func settled() async {
            while let waited = last {
                await waited.value
                if last == waited { last = nil }
            }
        }
    }

    // MARK: the side answer

    static func instruction(_ question: String) -> String {
        "The user asks, while you keep working on the task: \u{201C}\(question)\u{201D}\n"
            + "Answer this now with the answer tool, in a sentence or two, from the screen and from what you have done so far. "
            + "It is a side question: it neither ends the task nor changes it, and nothing is done on the desktop for it. "
            + "If you cannot tell, say so. " + ReplyPolicy.languageInstruction
    }

    /// A question and its answer, as they stay in the conversation.
    static func exchange(_ question: String, _ answer: String) -> [Message] {
        [.user("The user says: \(question)"), .assistant(answer)]
    }

    /// The acting loop's last request, untouched (the server already holds it as a cached prefix), then the questions
    /// already answered during this task, then this one with the screen as it is now.
    static func messages(after base: [Message], prior: [(question: String, answer: String)], question: String, screen: Data?) -> [Message] {
        var out = base
        for a in prior { out += exchange(a.question, a.answer) }
        var parts = screen.flatMap { Agent.observation($0, context: "The screen right now.").parts } ?? []
        parts.append(.text((parts.isEmpty ? "" : "\n") + instruction(question)))
        out.append(.user(parts))
        return out
    }

    /// The answer of a side call: the `answer` tool's text, else what the model wrote. Any other tool call is dropped.
    static func answer(tool: HoloClient.ToolCall?, content: String) -> String? {
        let said = tool.flatMap { $0.name == "answer" ? ($0.args["content"] as? String ?? $0.args["text"] as? String) : nil }
        let text = (said ?? content).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
