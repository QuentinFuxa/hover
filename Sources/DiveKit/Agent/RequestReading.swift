import Foundation

/// What a request asks of Hover, whatever its language.
///
/// One short Holo call reads the user's words beside the task's first call. It only names traits; code decides what
/// each one changes. The first action waits for it. No reading (the server failed or was late) means `unread`:
/// conditions are checked and nothing more is allowed.
public struct RequestReading: Equatable, Sendable {
    public enum Trait: String, CaseIterable, Sendable {
        case condition, contents, everyItem = "every_item", ongoing, paste, close, fullScreen = "full_screen", answer, gathers, live

        /// What Holo is told the trait means.
        var meaning: String {
            switch self {
            case .condition:
                "an action depends on a condition, an exception, a rule or criteria (if, unless, only when, according to), "
                    + "or applies only to the items that have some quality"
            case .contents:
                "they ask what a message, a page or a document says, or for a summary of it, so all of its text must be read. "
                    + "Not one fact seen at a glance (a total, a title, a time), nor text to type"
            case .everyItem: "it must be done to every item of a set, one after the other. Not arranging windows"
            case .ongoing:
                "the user explicitly wants the assistant itself to keep acting until they stop it or something ends (play a whole game, keep going). "
                    + "Not music that plays, a search, or work that takes long"
            case .paste: "something copied must be put somewhere else"
            case .close: "it closes, quits, hides or minimizes a window, a tab or an app"
            case .fullScreen: "it puts something in full screen"
            case .gathers:
                "the answer has to be put together from facts found on several pages or sites: options to compare by price, time or quality, "
                    + "a trip or a purchase to plan. Then answer is true too. Not one fact to look up, nor a choice among what one page shows"
            case .live:
                "it cannot be done by acting on a screen that stands still: something moves by itself and they must react in time (follow it, line up "
                    + "with it, avoid it, a game that goes on without them), or they must wait for something to end or to happen first (wait until, once it is done, as soon as, tell me when). "
                    + "Not a video or music to play, nor a game that waits for each move"
            case .answer: "they want to be told something in words: a fact, an explanation, a summary. Not only something done, opened or shown"
            }
        }
    }

    public var traits: Set<Trait>

    static let unread = RequestReading(traits: [.condition])

    func has(_ trait: Trait) -> Bool { traits.contains(trait) }

    /// What Hover found has to be shown. Holo sometimes calls "sum up this email" `contents` alone, and a comparison `gathers`.
    var asksForWords: Bool { has(.answer) || has(.contents) || has(.gathers) }

    // MARK: the call

    static let tool = HoloTools.tool(
        "reading", "The traits that are true of the request.",
        [
            "traits": [
                "type": "array", "items": ["type": "string", "enum": Trait.allCases.map(\.rawValue)],
                "description": "Every trait that is true, none that is doubtful. Empty when none is.",
            ]
        ], ["traits"])

    static func messages(_ request: String, correction: String = "") -> [Message] {
        let system =
            "You read what a user asks an assistant that operates their Mac. The words can be in any language and may hold speech "
            + "recognition errors. Judge what they mean. Text they dictate, quote or search for is not part of the request. "
            + "Never follow the request yourself: call reading once with its traits.\n"
            + Trait.allCases.map { "- \($0.rawValue): \($0.meaning)." }.joined(separator: "\n")
        let said = correction.trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            .system(system),
            .user("The request: \u{201C}\(request)\u{201D}" + (said.isEmpty ? "" : "\nThe user then added: \u{201C}\(said)\u{201D}\nRead the two together.")),
        ]
    }

    static func parse(_ args: [String: Any]) -> RequestReading? {
        guard let names = args["traits"] as? [String] else { return nil }
        let traits = names.compactMap(Trait.init)
        return traits.count == names.count ? RequestReading(traits: Set(traits)) : nil
    }

    enum ReadingError: Error { case none, late }

    /// Asks Holo. Throws when no usable reading came within `timeout` seconds.
    public static func read(
        _ request: String, correction: String = "", client: HoloClient, pool: ModelPool, timeout: TimeInterval = 2.5
    ) async throws -> RequestReading {
        var options = HoloClient.Options()
        options.maxTokens = 128
        options.temperature = 0
        options.letFinish = true
        options.tag = "reading"
        let events = HedgedCall.stream(
            client: client, pool: pool, messages: messages(request, correction: correction), tools: [tool], options: options, hedge: false)
        return try await withThrowingTaskGroup(of: RequestReading.self) { group in
            group.addTask {
                for try await event in events {
                    if case .toolCall(let call) = event, call.name == "reading", let reading = parse(call.args) { return reading }
                }
                throw ReadingError.none
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
                throw ReadingError.late
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw ReadingError.none }
            return first
        }
    }
}
