import Foundation

/// Per-run facts only. Never copy a tool argument, field value or OCR string into
/// this state. A screen change is an observation, not proof of the user's goal.
struct TaskEvidence: Sendable {
    enum Effect: String, Sendable {
        case delivered = "Input delivered. Inspect its effect."
        case edited = "Field value verified. Submission and later effects still need evidence."
        case changed = "UI changed. Check the target and requested result."
        case unchanged = "No visible effect. Inspect the target before retrying."
        case failed = "Action failed or was withheld. Recheck the target."
        case unconfirmed = "Result unconfirmed. Inspect before continuing. Do not repeat a possible side effect."
    }

    private(set) var last: Effect?
    private(set) var consecutiveFailures = 0

    mutating func record(_ effect: Effect) {
        last = effect
        switch effect {
        case .failed, .unchanged, .unconfirmed: consecutiveFailures = min(consecutiveFailures + 1, 99)
        default: consecutiveFailures = 0
        }
    }

    /// The caller passes the live instruction so corrections and the final words
    /// of a speculative utterance cannot be replaced by an earlier hypothesis.
    func notice(request: String, correction: String, step: Int, limit: Int) -> String? {
        guard step > 1 || !correction.isEmpty else { return nil }
        var lines = ["Step \(step)/\(limit)."]
        if let last { lines.append(last.rawValue) }
        if consecutiveFailures >= 2 { lines.append("Repeated problem. Change approach or report the blocker.") }
        if !correction.isEmpty {
            lines.append("User correction takes precedence: " + Self.quote(String(correction.suffix(360))))
        } else if request.count <= 360 {
            lines.append("Current request: " + Self.quote(request))
        } else {
            // Do not truncate a long request into a different instruction.
            lines.append("Review the full original request and its constraints.")
        }
        return lines.joined(separator: " ")
    }

    /// Text from the screen or the user, as one JSON string that cannot close an observation.
    static func quote(_ text: String) -> String {
        guard let data = try? JSONEncoder().encode(text) else { return "" }
        return String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c").replacingOccurrences(of: ">", with: "\\u003e")
    }

    /// Add to a copy for this inference only. Neither history nor the cached prefix changes.
    static func applying(_ notice: String?, to messages: [Message]) -> [Message] {
        let end = "\n</observation>"
        guard let notice, let last = messages.indices.last, messages[last].role == .user,
            let text = messages[last].closingText, text.hasSuffix(end)
        else { return messages }
        var outgoing = messages
        outgoing[last].closingText = String(text.dropLast(end.count)) + "\n" + notice + end
        return outgoing
    }

    /// Preserve the user's tool set. Only change the
    /// arguments the actor is asked to supply. Do not change the executor defaults.
    static func tools(_ schemas: [[String: Any]]) -> [[String: Any]] {
        schemas.map { schema in
            guard var function = schema["function"] as? [String: Any],
                let name = function["name"] as? String
            else { return schema }
            switch name {
            case "write":
                function["description"] =
                    "Focus the intended editable field first. Click it explicitly unless already focused, or supply BOTH x and y to focus it in this call. Include the field label in element. Use replace to replace all, append to add at the end. Single-line fields replace by default. Set submit only when asked to submit."
            case "zoom":
                if var params = function["parameters"] as? [String: Any],
                    var required = params["required"] as? [String]
                {
                    if !required.contains("steps") { required.append("steps") }
                    params["required"] = required
                    function["parameters"] = params
                }
            default: return schema
            }
            var updated = schema
            updated["function"] = function
            return updated
        }
    }
}

/// A common contract for the foreground input driver and the isolated browser.
/// Values are compared locally. No previous contents are included in the receipt.
struct WriteEvidence {
    enum Mode: String { case insert, replace, append }
    enum Status: String {
        case matched = "Field value verified."
        case mismatch = "Field value differs from the intended edit. Inspect it before continuing."
        case unavailable = "Field value unavailable. Inspect the screen before continuing."
        case changedTarget = "Focus changed. Inspect the destination before continuing."
    }
    static let missing = "No editable field focused"
    static let conflict = "Focused field differs from the named target. Click the intended field first."
    static let blocked = "This field is protected, disabled or read-only."

    static func refusal(
        editable: Bool, protected: Bool, label: String, description: String,
        pointed: Bool
    ) -> String? {
        if protected { return blocked }
        if !editable { return missing }
        // A description alone must not silently overwrite an unrelated focused
        // field. An explicit point is separately bound and checked by the driver.
        if !pointed {
            let target = naming(description), focused = naming(label)
            if !target.isEmpty, !focused.isEmpty, target.isDisjoint(with: focused) { return conflict }
        }
        return nil
    }

    private static func naming(_ text: String) -> Set<String> {
        Set(AXTarget.words(text)).subtracting(AXTarget.filler).subtracting([
            "input", "focused", "current", "active", "editable", "box", "cursor",
        ])
    }

    /// Whether Holo calls the field it writes in what it called the one it clicked. A page often labels a field with an
    /// example ("Ex: We know each other from…"), which no description repeats.
    static func sameField(_ clicked: String, _ written: String) -> Bool {
        let a = naming(clicked), b = naming(written)
        return !a.isEmpty && !b.isEmpty && (a.isSubset(of: b) || b.isSubset(of: a))
    }

    let expected: String?
    init(before: String?, text: String, mode: Mode, selection: NSRange? = nil) {
        switch mode {
        case .replace: expected = text
        case .append: expected = before.map { $0 + text }
        case .insert:
            if let before, let selection, selection.location >= 0, selection.length >= 0,
                selection.location <= before.utf16.count,
                selection.length <= before.utf16.count - selection.location,
                let lower = String.Index(
                    before.utf16.index(before.utf16.startIndex, offsetBy: selection.location), within: before),
                let upper = String.Index(
                    before.utf16.index(before.utf16.startIndex, offsetBy: NSMaxRange(selection)), within: before)
            {
                expected = before.replacingCharacters(in: lower..<upper, with: text)
            } else {
                expected = nil
            }
        }
    }

    func status(after: String?, sameTarget: Bool) -> Status {
        guard sameTarget else { return .changedTarget }
        guard let expected, let after else { return .unavailable }
        return expected == after ? .matched : .mismatch
    }
}
