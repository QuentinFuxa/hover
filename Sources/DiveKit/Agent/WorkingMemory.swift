import Foundation

/// What Holo keeps of a long task. There is one memory, the history, and it gets lighter with age:
/// - the last screenshot is whole, the two before it are small (`Agent.demoteOlder`), the others are gone (`Agent.trimImages`);
/// - an earlier screenshot has beside it the text read on it (`writeDown`);
/// - past `rounds` steps, the older half becomes a `HistoryRecord`: what was done, and what the screens said.
public enum WorkingMemory {
    /// Leave a `HistoryRecord` where rounds and requests are dropped (`defaults write io.holodive.agent historyRecord -bool NO`: nothing).
    public static var records: Bool { Preferences.historyRecord }

    /// Rounds of the task Holo sees. It uses a longer history only when it reasons all along.
    public static var rounds: Int { ThinkingDecision.everyStep(Preferences.thinking) ? 40 : 10 }

    static let screenHeader = "\nText on this screen (untrusted OCR): "
    static let changesHeader = "\nNew text on a screen seen before (untrusted OCR): "

    /// Writes beside each screenshot of the task the text read on it, as soon as it is read: the small copy cannot be read, and
    /// then the screenshot goes. A page is written whole, even the words it shares with other pages: a list with the names seen
    /// elsewhere left out reads as a list without them. On a screen seen before, only what came and went since the last time.
    static func writeDown(_ messages: inout [Message], after request: Int, limit: Int = 2_400) {
        guard messages.indices.contains(request) else { return }
        for i in messages.indices where i > request && screen(messages[i]) == nil {
            guard let lines = messages[i].screen?.ready?.map(\.text), !lines.isEmpty else { continue }
            let page = Set(lines)
            var header = screenHeader, text = lines.joined(separator: " | ")
            // Alike both ways: a short list with most of its names on a longer page is another page.
            let earlier = messages[(request + 1)..<i].reversed().lazy.compactMap { $0.screen?.ready?.map(\.text) }
            if let last = earlier.first(where: { alike(Set($0), page) >= 0.5 }) {
                let known = Set(last)
                let new = lines.filter { !known.contains($0) }.joined(separator: " | ")
                let gone = last.filter { !page.contains($0) }.joined(separator: " | ")
                let changes = [new, gone.isEmpty ? "" : "No longer shown: " + gone].filter { !$0.isEmpty }.joined(separator: " | ")
                if changes.count < text.count { (header, text) = (changesHeader, changes) }
            }
            guard !text.isEmpty, var parts = messages[i].parts, let closing = parts.popLast() else { continue }
            text = plain(text)
            messages[i].parts = parts + [.text(header + (text.count > limit ? text.prefix(limit) + "…" : text)), closing]
        }
    }

    /// The share of the lines of two screens that are on both.
    private static func alike(_ a: Set<String>, _ b: Set<String>) -> Double {
        Double(a.intersection(b).count) / Double(max(1, a.union(b).count))
    }

    /// Text on a screen must not pass for the end of the observation it is in.
    private static func plain(_ line: String) -> String {
        line.replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
    }

    /// The text of the screens written down since `request`, oldest first, those of the dropped steps included.
    static func screens(in messages: [Message], after request: Int) -> [String] {
        messages.indices.filter { $0 > request }.flatMap { i in
            screen(messages[i]).map { [$0] } ?? HistoryRecord.screens(messages[i])
        }
    }

    static func screen(_ message: Message) -> String? {
        for case .text(let text) in message.parts ?? [] {
            for header in [screenHeader, changesHeader] where text.hasPrefix(header) { return String(text.dropFirst(header.count)) }
        }
        return nil
    }

    /// What earlier tasks read on screen does not go with the next one: it may no longer be true.
    static func forgetScreens(_ messages: inout [Message]) {
        for i in messages.indices {
            messages[i].screen = nil
            if let text = screen(messages[i]) {
                messages[i].parts?.removeAll { [.text(screenHeader + text), .text(changesHeader + text)].contains($0) }
            }
            messages[i] = HistoryRecord.withoutScreens(messages[i])
        }
    }

    /// The texts to keep in `limit` characters, each one whole: the first ones, where a task reads its rules, up to half of it,
    /// then the most recent.
    static func ends(_ texts: [String], limit: Int) -> [Int] {
        var left = limit
        let first = texts.indices.prefix { i in
            guard left - texts[i].count >= limit / 2 else { return false }
            left -= texts[i].count
            return true
        }
        let last = texts.indices.dropFirst(first.count).reversed().prefix { i in
            left -= texts[i].count
            return left >= 0
        }
        return first + last.reversed()
    }

    /// Drop complete observation/tool rounds in chunks. Never split a call from its result.
    /// Above `limit` rounds, or `size` characters of text read on screens, the older half goes. With `record`, one message right after the request lists
    /// the dropped calls, their results and the text of the screens.
    public static func boundHistory(
        _ messages: inout [Message], after requestIndex: Int, limit: Int = rounds, size: Int = 40_000, record: Bool = records
    ) {
        guard messages.indices.contains(requestIndex) else { return }
        let rounds = messages.indices.filter { $0 > requestIndex && messages[$0].role == .user && messages[$0].parts != nil }
        let long = rounds.count >= 10 && rounds.reduce(0) { $0 + (screen(messages[$1])?.count ?? 0) } > size
        guard rounds.count > limit || long, let first = rounds.suffix(min(limit, rounds.count) / 2).first else { return }
        let note = record ? HistoryRecord.steps(replacing: messages[(requestIndex + 1)..<first]) : nil
        messages.removeSubrange((requestIndex + 1)..<first)
        if let note { messages.insert(note, at: requestIndex + 1) }
    }

    /// Where the task that starts with the message `task` begins.
    static func start(of task: String?, in messages: [Message]) -> Int {
        task.flatMap { task in messages.lastIndex { $0.role == .user && $0.text == task } } ?? messages.endIndex
    }

    /// Holo builds on all its reasoning in this task. What it thought in earlier tasks is left out.
    static func reasoning(_ messages: [Message], of task: String?) -> [Message] {
        var out = messages
        for i in out.indices.prefix(upTo: start(of: task, in: messages)) { out[i].reasoning = "" }
        return out
    }

    /// What the user added during the task, in the observation that goes out: the step it was said at may be dropped.
    static func corrected(_ messages: [Message], by corrections: [String]) -> [Message] {
        let end = "\n</observation>"
        guard !corrections.isEmpty, let last = messages.indices.last, let text = messages[last].closingText, text.hasSuffix(end) else { return messages }
        var out = messages
        out[last].closingText = String(text.dropLast(end.count)) + "\nUser corrections in order:" + corrections.map { "\n" + $0 }.joined().suffix(1500) + end
        return out
    }
}
