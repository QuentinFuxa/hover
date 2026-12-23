import Foundation

/// A task can finish without a message. The model still returns its claim for
/// verification and conversation history. Presentation never authorizes an action.
public struct ReplyPolicy {
    static let languageInstruction =
        "Reply in the language of the user's latest request, whatever the language of the screen, the interface or earlier turns, unless they ask for another one. Preserve names, quoted text and the requested language of content you translate or create."

    /// The user's words ask for information: there is no result to check on the screen, only an answer.
    private(set) var wantsText: Bool
    /// Holo read that they want to be told something, in any language. They may also have asked for an action ("read it and
    /// archive it"), so this shows the reply and never spares it the check.
    private(set) var tellsWords = false

    var showsReply: Bool { wantsText || tellsWords }

    init(_ request: String, requestedReport: Bool = false) {
        wantsText = requestedReport || Agent.isAnswerRequest(request)
    }

    /// A yes to the rest of an answer is no question, but what follows has to be shown.
    mutating func showAnswer() { wantsText = true }
    mutating func tellWords() { tellsWords = true }

    mutating func follow(_ words: String) {
        // A corrected name or number should not cancel a request for information.
        if Agent.isAnswerRequest(words) { wantsText = true } else if Agent.isNewTask(words) { wantsText = false; tellsWords = false }
    }

    func completion(_ result: String) -> Agent.Phase {
        let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
        // A polite follow-up in the model's own output must never turn an
        // action into a user question. A real question must be heard.
        return (showsReply || Self.asksBack(text)) && !text.isEmpty ? .finished(text) : .completed
    }

    /// The reply asks the user something, and is not an offer at the end of a finished job.
    public static func asksBack(_ answer: String) -> Bool {
        let text = ReplyWords.withoutOffers(SpokenLanguage.questionMarked(answer)).trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: politeness, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // The subject of an email may be a question ("Kitchen worktop: which one?"), and so may what someone wrote.
        var parts = text.replacingOccurrences(of: #""[^"\n]{1,200}"|“[^”]{1,200}”|«[^»]{1,200}»"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n\s*(?:[-*•]|\d+[.)])\s"#, with: "\u{0}", options: .regularExpression).components(separatedBy: "\u{0}")
        if needsAnswer(text) { return true }
        if parts.count > 1 { parts = [parts[0], afterFirstLine(parts[parts.count - 1])] }
        let finished =
            #"^(?i)(done|sent|i've (added|sent|moved|created|put|set)|c'est fait"#
            + #"|the .{3,80} (is|are|has been) (now )?(added|sent|moved|created|playing))"#
        // "I've added all six. Shall I place the order?" is no offer: nothing is ordered without the answer.
        let orders = #"(?i)\b(?:order|pay|payment|purchase|book|commander?|commande|payer|paiement|achat|buy|acheter|réserver)\b(?:[^.!?\n]|\.(?=\d))*\?"#
        return parts.contains { $0.contains("?") }
            && (text.range(of: finished, options: .regularExpression) == nil
                || parts.last?.range(of: orders, options: .regularExpression) != nil)
    }

    /// The text after a list, from its last item.
    private static func afterFirstLine(_ item: String) -> String { item.components(separatedBy: "\n").dropFirst().joined(separator: "\n") }

    /// "Do you need anything else?", "Autre chose ?", but not "Shall I cancel it, move it, or something else?"
    private static let politeness =
        #"[^.!?\n]*\b(?:anything|(?<!\bor )(?<!\bor is there )something) else\b[^.!?]*\?"#
        + #"|[^.!?\n]*\bwhat (?:would you like|do you want)(?: me)?(?: to)? do\b[^.!?]*\bsomething else\b[^.!?]*\?"#
        + #"|[^.!?\n]*\b(?:besoin|veux|voulez|souhaite[sz]?|fasse|faire|aider|puis.je|y a.t.il)\b[^.!?\n]*"#
        + #"(?<!\bou )(?<!\bou bien )\b(?:quelque chose d.autre|autre chose|faire d.autre)\b[^.!?]*\?"#
        + #"|(?<![^.!?\n])\s*(?:et |quelque chose d.)?(?:autre chose|autre|avec ça)[^.!?\w]*\?"#

    /// A question the task waits for, even after "I've set the date" or in a list: "Which time would you like?", "I need two details: 1. At what time? …"
    private static func needsAnswer(_ answer: String) -> Bool {
        func has(_ s: String, _ pattern: String) -> Bool { s.range(of: "(?i)" + pattern, options: .regularExpression) != nil }
        let parts = answer.replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: #""[^"\n]{1,200}"|“[^”]{1,200}”|«[^»]{1,200}»"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n\s*(?:[-•]|\d+[.)])\s"#, with: "\u{0}", options: .regularExpression)
            .components(separatedBy: "\u{0}")
        let end = parts.count == 1 ? parts[0] : afterFirstLine(parts[parts.count - 1])
        if let last = end.range(of: #"[^.!?\n]*\?[\s)]*$"#, options: .regularExpression).map({ String(end[$0]) }) {
            return has(last, asking) && !has(last, offering)
        }
        if has(end, telling) { return true }
        // The line before a list of questions. Another list may come first: "Free: 19:00, 19:30… I need two details: …"
        return parts.indices.dropFirst().contains { i in
            let lines = parts[i - 1].trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
            return (i == 1 || lines.count > 1) && has(lines.last ?? "", #":\s*$"#) && has(lines.last ?? "", needing)
                && parts[i...].contains { $0.components(separatedBy: "\n")[0].contains("?") }
        }
    }

    private static let asking =
        #"(?<!\bce )\b(?:which|what|when|where|who|whom|how (?:many|much|long)|quel(?:le)?s?|lequel|laquelle|combien|quand|où|qui)\b"#
    /// "Please tell me which time and how many guests."
    private static let telling =
        #"(?<!\bjust )\b(?:(?:tell me|let me know) (?:which|what (?:time|day|date)|how (?:many|long))"#
        + #"|(?:dis|dites).moi (?:quel(?:le)?s?|combien|laquelle|lequel|pour combien))\b[^.!?\n]*[.!]?\s*$"#
    /// After a finished job.
    private static let offering =
        #"\b(?:else|next|autre chose|d.autre|ensuite|what (?:would you like|do you want|can i|should i|shall i)(?: me)?(?: to)? do)\b"#
    private static let needing =
        #"\b(?:i(?:.ll| will| still|.d)? need|(?:two|a few|some|quick) questions|(?:une|deux|trois|quelques|derni.res?) questions?|i.m missing|could you|can you|please|tell me|let me know|before i"#
        + #"|to (?:confirm|finish|complete|continue|proceed)|j.ai (?:encore |juste |seulement )?besoin|il me (?:faut|manque|reste)|dis.moi|dites.moi"#
        + #"|peux.tu|pouvez.vous|pourrais.tu|pourriez.vous|pr[ée]cise[rz]?|pr[ée]cisions?|pour (?:confirmer|finaliser|continuer|terminer|r[ée]server))\b"#

    static func unquoted(_ s: String) -> String {
        s.replacingOccurrences(
            of: #"«[^»]*»|“[^”]*”|"[^"]*"|\x60[^\x60]*\x60"#,
            with: " ", options: .regularExpression
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Agent {
    /// Voice recognition often drops punctuation. Conversely an interrogative
    /// politeness formula or a dictated question can be part of a command.
    nonisolated public static func isAnswerRequest(_ request: String) -> Bool {
        let current = request.components(separatedBy: "\n(Before this").first ?? request
        let plain = ReplyPolicy.unquoted(current)
        let t = intentKey(plain).folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(
                of: #"^(?:(?:(?:ok|okay|hey) hover|ok|okay|hey|holo|holoprime|now) )+"#,
                with: "", options: .regularExpression)
        guard !t.isEmpty else { return false }
        func matches(_ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }

        if SpokenAnswer.isAsked(t, in: request) { return true }
        // A requested explanation or report can follow an action in the same turn.
        let report = #"(?:tell me|let me know|give me (?:a |the )?(?:summary|answer|count|number)|explain|describe|summari[sz]e)\b"#
        if matches("^" + report) || matches(#"(?:^| )(?:and|then|also) "# + report) { return true }

        let polite = #"^(?:can you|could you|would you|will you|do you mind|are you able to)\b"#
        if matches(polite) {
            let info =
                #"(?: (?:just|maybe|please))* (?:tell|give me (?:a summary|the answer)|explain|describe|summari[sz]e|see (?:if|my screen)|check (?:if|whether)|remind me|confirm (?:if|whether))\b"#
            return matches(polite + info)
        }
        // The same in French. "Resume the video" and "comment on this" are English orders.
        let frenchReport =
            #"(?:resume(?:z)?(?: moi)? (?:ce|cet|cette|ces|le|la|les|l|mon|ma|mes|ca)|(?:explique|decris|dis|raconte|lis)(?:z)? moi|explique (?:ce|cet|cette|ces|le|la|les|l|pourquoi|comment)"#
            + #"|decris (?:ce|cet|cette|ces|le|la|les|l)|fais(?: moi)? un resume|donne moi (?:un |le )?(?:resume|nombre|total|prix))\b"#
        let frenchQuestion =
            #"(?:combien|quel|quelle|quels|quelles|pourquoi|qui|que|qu|quoi|quand est|c est quoi|est ce que|ou (?:est|sont|se)|y a t il"#
            + #"|comment (?:est|sont|ca|je|tu|fait|faire|se|s|puis|dois|fonctionne|marche|va|vont))\b"#
        if matches("^" + frenchQuestion) { return true }
        // Not when it is for somebody else ("Explique-le à Paul"), or starts with a report and also acts ("Résume-le et imprime-le").
        if !matches(#"\b(?:expliquer?|resumer?|decris|decrire)(?: (?:le|la|les|l|ca))? (?:a|au|aux) "#) {
            if matches(" (?:et|puis) " + frenchReport) { return true }
            let politeReport =
                #"(?:tu (?:peux|pourrais)|(?:peux|pourrais) tu|vous pouvez|pouvez vous) (?:me dire|(?:m )?expliquer|(?:me )?(?:resumer|decrire))\b"#
            if matches("^(?:" + frenchReport + "|" + politeReport + ")"), !SpokenAnswer.mayAct(request) { return true }
        }
        // Direct information requests remain questions when the topic is an action.
        if matches(#"^(?:what|when|who|whose|which|where|why|how|is|are|has|have|did|does|do you|can i|could i|should|will it)\b"#) {
            return true
        }
        if isNewTask(t)
            || matches(
                #"^(?:open|close|click|type|write|play|pause|stop|scroll|go|show|select|enable|disable|switch|change|replace|send|copy|paste|delete|launch|start|continue|i want you to|i d like you to)\b"#
            )
        {
            return false
        }
        return asksQuestion(plain)
    }
}
