import Foundation

/// What Holo writes down in a task that gathers facts from several places: the options, the facts read for each one, what is
/// still missing. A screen from thirty steps ago may be gone from the history (`WorkingMemory`), its price is still needed for the
/// total. The notes go out with every screenshot, and are given to the user if the task stops before its answer.
struct Notebook: Sendable {
    struct Note: Equatable, Sendable {
        var title: String
        var text: String
        /// The figures of the text that no screen of the task showed.
        var unseen: [String] = []
    }

    private(set) var notes: [Note] = []
    /// Every text noted so far: only a new one is a step forward.
    private var written: Set<String> = []
    private(set) var advanced = false

    static let name = "note", limit = 40, longest = 300

    static let tool = HoloTools.tool(
        name,
        "Write down facts you will need later in this task. Your notes stay in front of you to the end, after the screens they come from are gone.",
        [
            "notes": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "title": [
                            "type": "string",
                            "description": "What the note is about, e.g. an option and one of its facts. The same title again replaces the note",
                        ],
                        "text": [
                            "type": "string",
                            "description": "The fact, with what it holds for (date, place, quantity, conditions) and the site. Empty removes the note",
                        ],
                    ], "required": ["title", "text"],
                ],
            ]
        ], ["notes"])

    static let guide =
        "This task needs facts from several places. Write with note the options to compare, each with all its parts in the order they "
        + "happen, and the facts each part needs (the time and length of a drive between places too), then each fact as soon as you read it. A figure "
        + "counts only for the date, place and conditions the user gave: check them on the screen that shows it. A "
        + "figure for others is an estimate, and must be called one. A site can apply conditions nobody gave: a discount card, an age, a "
        + "membership or a number of people kept in an account or left from an earlier search, often said in a banner. Set what the user "
        + "asked for before you read prices, or say in the note what they include. Note a price with the row it is on: the lowest price of a "
        + "day or a \u{201C}from\u{201D} price belongs to no offer until you see its row. If a site refuses or fails twice, get the same fact from another one. Once "
        + "every fact is noted or known to be missing, call answer: each option with its total, what is estimated or missing, then the one you "
        + "recommend and why."

    /// `screens`: the text read on the screens of the task. Returns the result of the call.
    mutating func write(_ args: [String: Any], screens: [String]) -> (text: String, failed: Bool) {
        // Holo sometimes sends the list as text, or one note without the list.
        var list = args["notes"] as? [[String: Any]] ?? []
        if list.isEmpty, let text = args["notes"] as? String {
            list = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [[String: Any]] ?? []
        }
        if list.isEmpty, args["title"] != nil { list = [args] }
        let written = list.compactMap { item -> Note? in
            guard let title = (item["title"] as? String).map(Self.line), !title.isEmpty else { return nil }
            let text = Self.line(item["text"] as? String ?? (item["text"] as? NSNumber)?.stringValue ?? "")
            return Note(title: String(title.prefix(100)), text: String(text.prefix(Self.longest)))
        }
        guard !written.isEmpty else { return ("✗ note needs notes: a list of {title, text}.", true) }
        let seen = Set(screens.flatMap { Self.figures($0) })
        var full = false
        advanced = false
        for note in written where !note.text.isEmpty && self.written.insert(note.text.lowercased()).inserted { advanced = true }
        for var note in written {
            let at = notes.firstIndex { $0.title.caseInsensitiveCompare(note.title) == .orderedSame }
            guard !note.text.isEmpty else {
                if let at { notes.remove(at: at) }
                continue
            }
            // “C3 347 €” is a name then a price, “12 347 €” one price: either reading will do.
            let apart = Self.figures(note.text, joined: false)
            note.unseen = apart.allSatisfy(seen.contains) ? [] : Self.figures(note.text).filter { !seen.contains($0) }
            if let at { notes[at] = note } else if notes.count < Self.limit { notes.append(note) } else { full = true }
        }
        let unseen = written.compactMap { note in notes.first { $0.title == note.title }?.unseen }.flatMap { $0 }
        return (
            "Noted."
                + (unseen.isEmpty
                    ? ""
                    : " No screen of this task showed \(unseen.joined(separator: ", ")): if you worked it out, say from what in the note; otherwise find it on a page.")
                + (full ? " The notebook is full: group notes under one title." : ""), full
        )
    }

    /// The notes, for Holo.
    var shown: String {
        Self.guide
            + (notes.isEmpty
                ? "\nYour notes: none yet."
                : "\nYour notes:"
                    + notes.map { "\n- \($0.title): \($0.text)" + ($0.unseen.isEmpty ? "" : " [not read on a screen: \($0.unseen.joined(separator: ", "))]") }
                    .joined())
    }

    /// The notes whose figures were all on a screen: evidence for the check of the answer.
    var evidence: [String] {
        let read = notes.filter { $0.unseen.isEmpty }
        guard !read.isEmpty else { return [] }
        return ["Figures noted during the task, each found in the text of a screen: " + read.map { "\($0.title): \($0.text)" }.joined(separator: " / ")]
    }

    /// Amounts, durations and distances of `claim` that are in no note. Sums are among them.
    func loose(_ claim: String) -> [String] {
        let known = Set(notes.flatMap { Self.quantities($0.text) }.map(\.key))
        var said = Set<String>()
        return Self.quantities(claim).filter { !known.contains($0.key) && said.insert($0.key).inserted }.map(\.text)
    }

    /// Before the answer goes to the user.
    func review(_ claim: String, guesses: [Guesses.Fact] = []) -> String {
        let loose = loose(claim)
        return "Not sent yet. " + (Guesses.note(guesses).map { $0 + " " } ?? "")
            + "Read your answer over once against your notes: each price is that of the very offer you name (same row, same "
            + "time), not the lowest of the day; every option is on the basis the user gave (dates, people, discount cards, class), or the "
            + "answer says which one is not; the sums are right; what you did not read is called an estimate, or left out; "
            + "what a page said about its prices (a card, an account or an age it applies) is in the answer."
            + (loose.isEmpty ? "" : " In no note, so either a sum or to be checked: \(loose.prefix(20).joined(separator: ", ")).")
            + " If a fact is wrong or missing and a page has it, get it first. Then call answer again with the whole answer, in the "
            + "language of the user's request, whatever that of the pages."
    }

    /// “1 h 30”, “1h30” and “1:30 h” are one duration, “1 234,50 €” and “€1,234.50” one amount.
    static func quantities(_ text: String) -> [(text: String, key: String)] {
        let joined = text.replacingOccurrences(of: #"(?<=\d)[\x{00A0}\x{202F} .,'](?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
        let pattern =
            #"(\d+)[\s\x{00A0}\x{202F}]*(?:heures?|hours?|hrs?|h)(?![a-z])[\s\x{00A0}\x{202F}]*(\d{2})?(?!\d)|(\d+(?:[.,]\d{1,2})?)[\s\x{00A0}\x{202F}]*(€|EUR|euros?|\$|£|km|min)|([€$£])[\s\x{00A0}\x{202F}]*(\d+(?:[.,]\d{1,2})?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let whole = joined as NSString
        return regex.matches(in: joined, range: NSRange(location: 0, length: whole.length)).map { match in
            func group(_ i: Int) -> String? { match.range(at: i).location == NSNotFound ? nil : whole.substring(with: match.range(at: i)) }
            func number(_ s: String) -> String { String(format: "%.2f", Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0) }
            let said = whole.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
            if let hours = group(1) { return (said, "t\((Int(hours) ?? 0) * 60 + (group(2).flatMap(Int.init) ?? 0))") }
            if let amount = group(6) { return (said, "m" + number(amount)) }
            let unit = group(4)?.lowercased() ?? "", value = group(3) ?? ""
            return (said, unit == "min" ? "t\(Int(value) ?? 0)" : (unit == "km" ? "d" : "m") + number(value))
        }
    }

    static let partial = " Here is what I had found:\n"

    /// The notes, for a user whose task stopped before its answer.
    var found: String? {
        notes.isEmpty ? nil : notes.map { "- \($0.title): \($0.text)" + ($0.unseen.isEmpty ? "" : " (?)") }.joined(separator: "\n")
    }

    /// Numbers of two digits or more, without what groups thousands: “1 234,50 €” gives 1234 and 50. One digit is on any screen.
    static func figures(_ text: String, joined: Bool = true) -> [String] {
        let whole = !joined ? text : text.replacingOccurrences(of: #"(?<=\d)[\x{00A0}\x{202F} .,'](?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
        var seen = Set<String>()
        return whole.split { !("0"..."9").contains($0) }.map(String.init).filter { $0.count >= 2 && seen.insert($0).inserted }
    }

    /// A note must not pass for the end of the observation it is in.
    private static func line(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
    }
}
