import Foundation

/// What context compaction leaves behind. `WorkingMemory.boundHistory` drops whole rounds of a task and
/// `Agent.compact` whole requests of a session; with `historyRecord` on, one line per dropped tool call,
/// screen or request takes their place, so Holo still knows what it did, what it read and what it answered. Built from the
/// dropped messages only, with no model call. A record changes only when something is dropped, which already
/// invalidates the server's prompt cache from that point.
enum HistoryRecord {
    static let stepsHeader = "Steps already taken in this task, no longer shown (oldest first). Do not redo a step marked ok:"
    static let requestsHeader = "Earlier requests in this session, no longer shown (oldest first):"
    static let omitted = "- (older entries omitted)"
    private static let screenEntry = "- screen (untrusted OCR): "

    /// The text of the screens in a steps record, oldest first.
    static func screens(_ m: Message) -> [String] {
        (entries(m, header: stepsHeader) ?? []).filter { $0.hasPrefix(screenEntry) }.map { String($0.dropFirst(screenEntry.count)) }
    }

    static func withoutScreens(_ m: Message) -> Message {
        guard !screens(m).isEmpty, let text = m.text else { return m }
        return .user(text.split(separator: "\n").filter { !$0.hasPrefix(screenEntry) }.joined(separator: "\n"))
    }

    /// One message for the steps in `dropped`, merged with a steps record among them. The calls take up to `limit` characters,
    /// the text of the screens up to `screens`.
    static func steps(replacing dropped: ArraySlice<Message>, limit: Int = 3_000, screens: Int = 12_000) -> Message? {
        var outputs = [String: String]()
        for m in dropped where m.role == .tool {
            if let id = m.toolCallID { outputs[id] = m.text ?? "" }
        }
        var lines = [String]()
        for m in dropped {
            if let earlier = entries(m, header: stepsHeader) { lines += earlier; continue }
            if let text = WorkingMemory.screen(m) { lines.append(screenEntry + text) }
            guard m.role == .assistant else { continue }
            for call in m.toolCalls {
                lines.append("- " + describe(call.name, arguments: call.arguments) + " · " + (outputs[call.id].map(outcome) ?? "no result"))
            }
        }
        let read = lines.indices.filter { lines[$0].hasPrefix(screenEntry) }
        let kept = Set(WorkingMemory.ends(read.map { lines[$0] }, limit: screens).map { read[$0] })
        lines = lines.indices.filter { kept.contains($0) || !lines[$0].hasPrefix(screenEntry) }.map { lines[$0] }
        return message(stepsHeader, lines, limit: limit)
    }

    /// One message for the requests in `dropped`, merged with a requests record among them.
    static func requests(replacing dropped: ArraySlice<Message>, limit: Int = 2_000) -> Message? {
        var lines = [String]()
        var request: String?
        var result: String?
        func close() {
            if let request { lines.append("- “\(request)” → " + (result ?? "no answer")) }
            request = nil; result = nil
        }
        for m in dropped {
            if let earlier = entries(m, header: requestsHeader) { close(); lines += earlier; continue }
            if m.role == .user, let text = m.text, text.hasPrefix("The user says: ") {
                close()
                let words = text.dropFirst("The user says: ".count).split(separator: "\n").first.map(String.init) ?? ""
                request = brief(words, 140)
            } else if m.role == .assistant, request != nil {
                if let text = m.text, !text.isEmpty { result = brief(text, 160) }
                for call in m.toolCalls where call.name == "answer" {
                    guard let content = arguments(call.arguments)?["content"] as? String else { continue }
                    result = brief(content, 160)
                }
            }
        }
        close()
        return message(requestsHeader, lines, limit: limit)
    }

    private static func entries(_ m: Message, header: String) -> [String]? {
        guard m.role == .user, let text = m.text, text.hasPrefix(header) else { return nil }
        return text.split(separator: "\n").dropFirst().map(String.init).filter { $0 != omitted }
    }

    /// Over `limit` the oldest entries go first, and the record says so. The text of the screens has its own limit.
    private static func message(_ header: String, _ lines: [String], limit: Int) -> Message? {
        guard !lines.isEmpty else { return nil }
        let counted = lines.indices.filter { !lines[$0].hasPrefix(screenEntry) }
        var gone = 0
        var size = counted.reduce(header.count) { $0 + lines[$1].count + 1 }
        while gone < counted.count - 1, size + (gone > 0 ? omitted.count + 1 : 0) > limit { size -= lines[counted[gone]].count + 1; gone += 1 }
        let dropped = Set(counted.prefix(gone))
        let body = (gone > 0 ? [omitted] : []) + lines.indices.filter { !dropped.contains($0) }.map { lines[$0] }
        return .user(([header] + body).joined(separator: "\n"))
    }

    /// A call in a few words: the tool, its target as Holo named it, the one value that matters
    /// (text, keys, URL…) and the flags it set: `write “Search” “Dune” submit`.
    static func describe(_ name: String, arguments text: String) -> String {
        guard let args = arguments(text) else { return name }
        var parts = [name]
        if let element = args["element"] as? String, !element.isEmpty { parts.append("“" + brief(element, 70) + "”") }
        for key in ["text", "keys", "url", "app", "query", "direction", "content", "blocked"] {
            switch args[key] {
            case let s as String where !s.isEmpty: parts.append("“" + brief(s, 60) + "”")
            case let a as [Any] where !a.isEmpty: parts.append(brief(a.map { "\($0)" }.joined(separator: ", "), 60))
            default: continue
            }
            break
        }
        for (key, value) in args.sorted(by: { $0.key < $1.key }) {
            if let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue { parts.append(key) }
        }
        return parts.joined(separator: " ")
    }

    /// `ok` for a call that worked (Hover's `✓`, the bench's `OK`), else what was reported, briefly.
    static func outcome(_ output: String) -> String {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if (text.hasPrefix("OK") || text.hasPrefix("✓")) && !text.contains("✗") { return "ok" }
        return text.isEmpty ? "ok" : brief(text, 80)
    }

    private static func arguments(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func brief(_ text: String, _ limit: Int) -> String {
        let flat = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }
}
