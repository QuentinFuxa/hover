import Foundation

/// An order, a payment, a message sent or a deletion must not happen twice. When the report on one is refused, it may have
/// gone through all the same: for the rest of the request Holo may look for the result, not act again.
struct FinalAction: Sendable {
    private var done = false
    private(set) var lookOnly = false
    /// What was clicked or typed into, for the user.
    private var target = ""
    /// What Holo calls the field the last text went into. Empty after a click: unknown.
    private var field = ""

    static let note = "It may already have gone through. Do not do it again. Open the view that shows the result and report what you see."

    /// Told to the user when the result still cannot be read. Nil: nothing final ran.
    var unsure: String? {
        guard done else { return nil }
        let what = target.isEmpty ? "my last action" : "my action on “\(target.prefix(60))”"
        return "I'm not sure that \(what) went through. Check it before you ask me to do it again."
    }

    /// After each action that reached the screen. Return sends a message in many apps, and nothing on the screen says so:
    /// it counts where a message is written and where the field is unknown. In a date, a guest or a title it only ends the entry.
    mutating func record(_ tool: String, args: [String: Any], lines: [String], judged: Bool, irreversible: Bool, risky: Bool) {
        if tool == "write" { field = args["element"] as? String ?? "" }
        if ["click", "double_click"].contains(tool) { field = "" }
        let returns = lines.contains("press return") && Self.sends(field)
        guard
            irreversible || (risky && !judged) || returns || lines.contains(where: { ["press cmd+return", "press ctrl+return"].contains($0) })
        else { return }
        done = true
        target = args["element"] as? String ?? ""
    }

    mutating func reportRefused() { lookOnly = done }

    /// Opening, scrolling, searching and clicks on plain things go on. `final`: the judge says the click cannot be undone, or
    /// could not tell. `labels`: what Holo and the system call the target.
    func refuses(_ tool: String, args: [String: Any], lines: [String], labels: [String?], final: Bool) -> Bool {
        guard lookOnly, OutcomeVerifier.mayChangeState(tool) else { return false }
        switch tool {
        case "open_app", "go_to_url": return false
        case "write": return !Self.searches(args)
        case "click", "double_click":
            return final || labels.compactMap { $0 }.contains { (HoloTools.isRisky($0) || ClickGuard.confirms($0)) && !Self.shows($0) }
        default:
            let harmless = ["escape", "up", "down", "left", "right", "pageup", "pagedown", "home", "end", "cmd+f"].map { "press " + $0 }
            return !lines.allSatisfy(harmless.contains)
        }
    }

    private static func sends(_ field: String) -> Bool {
        let written =
            #"\b(messages?|chat|reply|replies|comments?|ask|prompt|post|tweet|sms|thread|compose"#
            + #"|repondre|reponse|commentaires?|discussion)\b"#
        return field.isEmpty || matches(field, written) && !matches(field, #"\b(message body|corps du message|commit)\b"#)
    }

    static func searches(_ args: [String: Any]) -> Bool {
        matches(args["element"] as? String ?? "", #"\b(search|find|address bar|url bar|omnibox)\b"#)
    }

    /// "Order history", "View order": where the result can be read.
    private static func shows(_ label: String) -> Bool {
        matches(label, #"\b(history|details?|view|status|track|tracking)\b"#)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        Agent.normalize(text).folding(options: .diacriticInsensitive, locale: nil).range(of: pattern, options: .regularExpression) != nil
    }
}
