import Foundation

/// A message the user only asked to prepare is not sent, and one that must leave later is not sent now. Both are read in
/// the user's own words, in English and French, without what the message is to say.
enum SendRule {
    private static let later =
        "this sends the message now, and the user wants it to leave later. Open the small arrow next to Send (or the ⋮ menu) and choose "
        + "“Schedule send”. If there is no such entry, this app cannot do it: leave the message written and unsent, and tell the user."
    private static let prepared =
        "the user asked you to prepare this message, not to send it. Leave it open, then answer: say that it is ready, and ask whether you "
        + "should send it."

    /// Why a message must not leave now, or nil. `said`: what the user added since. `reply`: what Hover told them last.
    static func held(_ request: String, said: String = "", reply: String = "") -> String? {
        if sendsLater(request, said: said) { return later }
        return onlyPrepares(request, said: said, reply: reply) ? prepared : nil
    }

    private static let mail = #"(?:e ?mails?|mails?|messages?|reply|answer|draft|brouillon|reponse|courriel)"#

    /// The message must leave at another time ("send it tomorrow at 8"). "Send it now", said since, takes the delay back.
    static func sendsLater(_ request: String, said: String = "") -> Bool {
        let it = #"(?:it|(?:this|that|the|my) \#(mail)|this|that)"#
        let when = #"(?:later|(?:tomorrow|tonight)(?! s\b)|(?:on )?(?:mon|tues|wednes|thurs|fri|satur|sun)day(?! s\b)|next week|at \d)"#
        let quand = #"(?:plus tard|demain|ce soir|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche)"#
        let delayed =
            #"(?<!\b(?:ll|will|we|i|he|she|they|can|could|would) )(?:\bschedule (?:\#(it)|(?:an?|my) \#(mail))\b|\bsend (?:\#(it) )?\#(when)\b"#
            + #"|\bhave (?:\#(it) )?(?:go out|leave|sent) \#(when)\b|\bprogramme[rz]? (?:l|le|la|un|une)\b"#
            + #"|\benvoie (?:(?:le|la|l|ca|cela)(?: lui| leur)? )?\#(quand)\b|\benvoie (?:lui|leur) (?:ca )?\#(quand)\b"#
            + #"|(?<!\bto )\b(?:hold|delay|keep) (?:off )?(?:on )?(?:sending )?\#(it) (?:\w+ ){0,3}(?:until|till)\b"#
            + #"|\b(?:do not|don t) send \#(it) (?:\w+ ){0,3}(?:until|till|before) (?:\w+ )?\#(when)\b"#
            + #"|\bn envo\w+ pas (?:\w+ ){0,3}avant \#(quand)\b|\bl envo\w+ pas avant \#(quand)\b)"#
        let t = own([request, said])
        return has(flat(t), delayed) && has(t, #"\b(?:\#(mail)|write to|send|tell|ecris|reponds|envoie|envoi|dis)\b"#)
            && !has(own([said]), #"\b(?:now|right away|immediately|maintenant|tout de suite)\b"#)
    }

    /// "Don't send it", "let me read it first".
    private static let refuses =
        #"\b(?:(?:do not|don t|dont|without|not to|(?<!\bif )not|no need to) (?:send|sending)|send nothing|(?<!that )i ll (?:send|do) it myself"#
        + #"|just (?:a |the )?draft|leave it (?:open|there|as a draft|in (?:my |the )?drafts?)|before (?:it|this|that) (?:goes|leaves)"#
        + #"|before (?:i|we) send it|(?:add|write|change|finish) [\w ]{0,30}(?:myself|by hand) (?:before|first|after)"#
        + #"|(?<!that )(?<!to )(?:let me|i ll|i want to|i need to) (?:read|see|check|review|look at|finish) (?:it|this|that)(?: over| through)? "#
        + #"(?:first|before)|n envo\w+ (?:pas|rien)|ne l envo\w+ pas|sans (?:l )?envoy\w+|pas l envoyer|(?<!que )je l enverrai moi meme"#
        + #"|(?<!que )je (?:le |la |l )?(?:relis|relirai|verifie) (?:d abord|avant)|avant qu (?:il|elle|ca|on) (?:l envoie|parte?|ne parte)"#
        + #"|avant (?:l envoi|de l envoyer|que ca parte)|(?:ajouter\w*|completer\w*|finir\w*) [\w ]{0,30}moi meme)\b"#
    /// "Draft a reply to Emma, say yes."
    private static let drafts =
        #"\b(?:draft|prepare|start|commence) (?:\w+ ){0,3}\#(mail)\b|\b(?:get|have) (?:\w+ ){0,3}\#(mail) ready\b"#

    /// The user wants a message prepared: they said so, or only asked to draft it or to put something in it. What they said last counts.
    static func onlyPrepares(_ request: String, said: String = "", reply: String = "") -> Bool {
        let sent = #"\b(?:send|envoi\w*|envoy\w*)\b"#
        let t = flat(own([request, said]))
        if let last = ends(refuses, t).last {
            if !has(flat(own([said])), refuses), sendsInOneCase(request) { return false }
            return !has(String(t[last...]), sent)
        }
        // "Shall I send it?" "Yes."
        if has(t, sent) || reply.contains("?") && has(words(reply), #"\b(?:send|envoy\w+|envoie)\b"#) { return false }
        if has(t, drafts) { return true }
        // "Put the chart in an email to Paul."
        let puts = #"\b(?:put|add|attach|paste|insert|mets|mettre|ajoute|colle|joins|insere|glisse)\b.*\b\#(mail)\b"#
        return has(t, puts) && !asksToSend(t)
    }

    /// "Shall I send it?" "Yes.": the user has just answered the question that the guard would ask.
    static func agreed(_ request: String, reply: String) -> Bool {
        OrderGate.approves(request) && OrderGate.sameLanguage(request, as: reply) && reply.contains("?") && has(words(reply), #"\b(?:send|envoy\w+|envoie)\b"#)
    }

    /// "If Jade wrote, reply that it is booked and send it. Otherwise don't send anything": the refusal is for the other case.
    private static func sendsInOneCase(_ request: String) -> Bool {
        let otherwise =
            #"\b(?:otherwise|or else|if not|if there (?:is|are) (?:none|no)|if there (?:isn|aren) t|sinon|autrement"#
            + #"|s il n y (?:en )?a (?:pas|rien))\b"#
        let cases = flat(own([request])).replacingOccurrences(of: otherwise, with: "\n", options: .regularExpression)
            .split(separator: "\n").map(String.init)
        guard cases.count > 1, has(cases[0], #"\b(?:if|in case|si|s ils?|au cas ou)\b"#) else { return false }
        // "Tell me", "he will answer": not an order to send.
        let other =
            #"\b(?:(?:tell|ask|let|dis|previens) (?:le )?(?:me|moi)|(?:he|she|they|i|we|you|il|elle|ils|elles|on|je|j|tu|vous) "#
            + #"(?:(?:ll|d|will|would|can|may|might|me|m|te|t|lui|nous|va|vont|vais|deja|already) ){0,3}\w+)\b"#
        return cases.contains { !has($0, refuses) && !has($0, drafts) && asksToSend(without(other, $0)) }
    }

    private static func asksToSend(_ t: String) -> Bool {
        let sends =
            #"\b(?:send|reply|answer|respond|forward|tell|say|ask|notify|invite|unsubscribe|wish|thank|write to|let (?:him|her|them|\w+) know"#
            + #"|(?:e ?mail|mail|message|text|ping) (?!to |about |from |with |and |or |for |is |it |then |so |but |draft |app )\w+"#
            + #"|envoi\w*|envoy\w*|repond\w*|transfer\w*|ecri[st]?|ecrire|dis|dire|previen\w*|demand\w*|remerci\w*|fais suivre|invite\w*)\b"#
        let noun = #"\b(?:an?|the|my|this|that|un|une|le|la|mon|ma|ce|cette) (?:new )?(?:e ?mail|mail|message|reply|answer|reponse)\b(?: to| a)?"#
        return has(without(noun, t), sends)
    }

    /// A click sends a message now. `element`: Holo's name for the target, `words`: read there on the screen. `control`: what macOS
    /// reports there. It settles it: looking for the menu arrow, Holo calls the Send button "small arrow next to Send".
    static func sends(_ element: String, words: String?, control: [String?] = []) -> Bool {
        let near =
            #"\b(?:options?|arrow|dropdown|drop down|more|later|schedule\w*|menu|next to|fleche|plus tard|programmer|field|body|suggestion"#
            + #"|recipient|subject|attach\w*|discard|close|text)\b"#
        let name = without(#"\([^)]*\)?"#, fold(element))  // "Send button (blue circle with arrow)"
        return control.contains { isSend(fold($0 ?? "")) } || (isSend(name) || isSend(fold(words ?? ""))) && !has(name, near)
    }

    private static func isSend(_ label: String) -> Bool {
        has(label, #"^\W*(?:(?:the |blue |le bouton |bouton )*(?:send|envoyer)|(?:the )?(?:blue )?(?:paper plane|avion en papier))\b"#)
            && !has(
                label,
                #"\b(?:options?|arrow|dropdown|drop down|more|later|schedule\w*|menu|next to|fleche|plus tard|programmer|sent|feedback|copy"#
                    + #"|to (?:field|box)|request|application|demande|form|formulaire|code|report)\b"#)
    }

    /// An invitation from a calendar is not a message of its own.
    static func isCalendar(_ window: String) -> Bool { has(fold(window), "calend[ar]|agenda") }
    /// Command-Return sends in a mail window.
    static func isMail(_ window: String) -> Bool { has(fold(window), "mail|outlook|inbox|compose|reception") }

    /// The keys that send the message being written.
    struct Keys {
        /// What Holo calls the field the last text went into. Empty after a click: unknown.
        private var field = ""

        /// After each action that reached the screen.
        mutating func record(_ tool: String, args: [String: Any]) {
            if tool == "write" { field = args["element"] as? String ?? "" }
            if ["click", "double_click"].contains(tool) { field = "" }
        }

        /// Return where a message is written, Command-Return in a mail window. In a date, a guest or a title, Return only ends the entry.
        func send(_ tool: String, args: [String: Any], lines: [String], inMail: Bool) -> Bool {
            let field = tool == "write" ? args["element"] as? String ?? "" : field
            return lines.contains("press return") && Self.takesMessage(field)
                || inMail && lines.contains { ["press cmd+return", "press ctrl+return"].contains($0) }
        }

        private static func takesMessage(_ field: String) -> Bool {
            let written =
                #"\b(messages?|chat|reply|replies|comments?|ask|prompt|post|tweet|sms|thread|compose"#
                + #"|repondre|reponse|commentaires?|discussion)\b"#
            let name = SendRule.words(field)
            return SendRule.has(name, written) && !SendRule.has(name, #"\b(message body|corps du message|commit)\b"#)
        }
    }

    /// The user's words with their pauses as " . ", " , " and " : ", without what somebody else is to send or the message says:
    /// "ask Lucas to send it tomorrow", "reply to him: send it Monday".
    private static func own(_ said: [String]) -> String {
        var text = said.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: " . ")
        for (mark, pause) in [(#"[.!?;\n](?=\s|$)"#, " . "), (#",(?=\s|$)"#, " , "), (#":(?=\s|$)"#, " : ")] {
            text = text.replacingOccurrences(of: mark, with: pause, options: .regularExpression)
        }
        let parts = text.split(whereSeparator: \.isWhitespace).map { [".", ",", ":"].contains($0) ? String($0) : words(String($0)) }
        let content =
            #"\b(?:tell|ask|remind) (?:(?!to\b|if\b|whether\b|that\b|and\b|then\b)\w+ ){1,6}(?:to|if|whether|that) (?:(?!and\b|then\b|but\b)\w+ ){0,3}send\b"#
            + #"|\b(?:dis|demande|rappelle|ecris|reponds) (?:a|au|aux) (?:\w+ ){1,3}(?:de|d|que|qu|si) (?:(?!et\b|puis\b|mais\b)\w+ ){0,3}"#
            + #"(?:envoyer|envoies?|enverrai)\b|: (?:please |can you |could you |do not |don t )*(?:send|hold|delay|keep)\b"#
        return without(content, " " + parts.filter { !$0.isEmpty }.joined(separator: " ") + " ")
    }
    private static func flat(_ t: String) -> String { without(#" (?:[.,:] )+"#, t) }

    private static func words(_ text: String) -> String {
        fold(Agent.normalize(text.replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "Œ", with: "Oe")))
    }
    private static func fold(_ text: String) -> String { text.lowercased().folding(options: .diacriticInsensitive, locale: nil) }
    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    private static func without(_ pattern: String, _ text: String) -> String {
        text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
    }
    /// Where each match of `pattern` ends.
    private static func ends(_ pattern: String, _ text: String) -> [String.Index] {
        var found: [String.Index] = []
        while let match = text.range(of: pattern, options: .regularExpression, range: (found.last ?? text.startIndex)..<text.endIndex) {
            found.append(match.upperBound)
        }
        return found
    }
}
