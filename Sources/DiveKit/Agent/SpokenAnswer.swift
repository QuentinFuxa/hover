import Foundation

/// The user hears the answer to a question or a summary: what matters most in one or two sentences, everything only when they ask for it.
/// Holo follows this next to the request; in the system prompt it kept writing whole reports.
enum SpokenAnswer {
    static let brief =
        "The user hears your answer. Say it in the language of their request, in one or two short sentences, without a list or bold text. To "
        + "a question, answer just that, after checking the page that has the details. For an overview or a summary, name the two or three "
        + "things that matter most (what is still ahead, what they have to do, what changed), one by one, each event with its own day and time "
        + "as written on the screen, never two in one, and end by asking if they want the rest; what the list on the screen already shows is "
        + "enough for that: do not open each item."
    static let complete =
        "The user hears your answer, in the language of their request. They want all of it: give every item, complete and exact, each in a "
        + "few words, without an introduction, comments or bold text."

    /// Goes with `brief` for the latest emails or messages: from one look at the list, Holo tends to name the newest ones, urgent or not.
    static let urgentFirst =
        "First what they have to do, answer or decide today, then what changed. Leave out news, thanks and small talk, even "
        + "when they are the newest."

    /// In chats, Holo opened the "Unread" filter and summarized only that, without the urgent messages the user had already opened.
    static let wholeList =
        "Answer from the whole recent list, with the messages already read: never open an Unread filter."

    /// After a yes to "do you want the rest?". Without it, Holo answered from the same screen again and never reached the end of the list.
    static let rest =
        "The user hears your answer, in the language of the conversation. They want what your last answer left out, also "
        + "what is not on the screen yet: scroll down the list to its end before you answer. Then name, one by one and in a "
        + "few words each, everything they still have to do, answer or decide, and what changed; put the other items together "
        + "in one last sentence. Do not repeat what you already said, and do not offer the rest again."

    /// What the user asked before, if they now only say yes to the rest that Hover offered at the end of its answer.
    static func offered(_ request: String, after history: [Message]) -> String? {
        guard saysGoOn(request) else { return nil }
        var reply: String?
        for message in history.reversed() {
            if message.role == .assistant {
                if reply == nil { reply = message.toolCalls.last { $0.name == "answer" }?.args["content"] as? String ?? message.text ?? "" }
            } else if message.role == .user, let before = LookOnly.requests(in: message) {
                return !mayAct(before) && offersRest(reply ?? "") ? before : nil
            }
        }
        return nil
    }

    /// The rest of a list of emails or messages, most of it below the screen.
    static func asksForRest(_ request: String, after history: [Message]) -> Bool { offered(request, after: history).map(isAboutLists) ?? false }

    /// "Yes", "go on", "oui, lis-moi la suite", and nothing else.
    static func saysGoOn(_ request: String) -> Bool {
        let words = plain(request).replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression).split(separator: " ")
        return (1...12).contains(words.count) && words.allSatisfy { goOn.contains(String($0)) }
    }

    /// The last sentence asks whether to go on. "Shall I archive the others?" is another question.
    private static func offersRest(_ reply: String) -> Bool {
        let said = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard said.hasSuffix("?") else { return false }
        let last = said.replacingOccurrences(of: #"(?<=[.!?:])\s+|\n"#, with: "\u{0}", options: .regularExpression).components(separatedBy: "\u{0}").last ?? ""
        return matches(offer, plain(last)) && !matches(offersAct, plain(last))
    }

    private static func isAboutLists(_ request: String) -> Bool {
        let t = plain(request).replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\bboite (?:de reception|e mails?|mails?)\b"#, with: "inbox", options: .regularExpression)
        return !split(t).isDisjoint(with: listed.union(["mail", "email", "message"]))
    }

    /// The note that goes with the request, if it only asks for an answer.
    static func note(for request: String) -> String? {
        guard Agent.isAnswerRequest(request), !mayAct(request) else { return nil }
        if wantsEverything(request) { return complete }
        // "My last three emails" are those three, urgent or not.
        let note = isFirstScreenEnough(request) && !matches(counted, plain(request)) ? brief + " " + urgentFirst : brief
        return isAboutChats(request) ? note + " " + wholeList : note
    }

    /// What to do after reading the part that was off the screen.
    static func afterReading(_ request: String) -> String {
        note(for: request)?.hasPrefix(brief) == true
            ? "Then call answer again, about the whole text and as short as before." : "Then call answer with everything, including what you had."
    }

    /// Ways of asking for an answer besides a question: "sum up…", "give me an overview", "read me…", and in French. `t` is folded.
    /// Such a request shows its answer and skips the last check of the screen, so anything that may also be an order stays out.
    static func isAsked(_ t: String, in request: String) -> Bool {
        let words = t.replacingOccurrences(of: opening, with: "", options: .regularExpression)
        return matches(asked, words) && !mayAct(request)
    }

    /// "Summarize my latest emails", "what's in my inbox": the list as it shows is the answer, and Hover offers the rest. Every word has to
    /// be a known one: a name, a day, "unread", "twenty" or a single "message" is not, and then the rest is read first.
    static func isFirstScreenEnough(_ request: String) -> Bool {
        guard Agent.isAnswerRequest(request), !mayAct(request), !wantsEverything(request) else { return false }
        let t = plain(request).replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\bboite (?:de reception|e mails?|mails?)\b|\be ?mail inbox\b"#, with: "inbox", options: .regularExpression)
            .replacingOccurrences(of: #"\be mails\b"#, with: "emails", options: .regularExpression)
            .replacingOccurrences(of: #"\btext messages\b"#, with: "messages", options: .regularExpression)
        let words = split(t)
        return words.isSubset(of: asking.union(listed)) && !words.isDisjoint(with: listed) && !words.isDisjoint(with: latest)
    }

    /// Chat messages, not "my email messages", and not only the new or unread ones.
    private static func isAboutChats(_ request: String) -> Bool {
        let t = plain(request).replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
        return !split(t).isDisjoint(with: chats) && !matches(unread, t) && !matches(mailWords, t)
    }

    /// "Read me everything", "all the details", "word for word": the answer is as long as it needs to be.
    static func wantsEverything(_ request: String) -> Bool { matches(everything, plain(request)) }

    /// The request also asks for a change ("Read my emails and star the important ones"), or may do so. A list of verbs would never be
    /// complete: whatever starts the request or follows "and", a comma or a full stop has to be a word that goes on asking.
    static func mayAct(_ request: String) -> Bool {
        let t = plain(request)
        if [elsewhere, wish, polite, others, lists].contains(where: { matches($0, t) }) { return true }
        guard let parts = try? NSRegularExpression(pattern: part) else { return true }
        return parts.matches(in: t, range: NSRange(t.startIndex..., in: t)).contains { found in
            guard let range = Range(found.range, in: t) else { return true }
            let rest = String(t[range.upperBound...])
            return !rest.isEmpty && !matches("^(?:" + goesOn + "|" + how + ")", rest)
        }
    }

    private static func matches(_ pattern: String, _ t: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }

    /// The user's own words, folded, with their punctuation and without "um".
    private static func plain(_ request: String) -> String {
        ReplyPolicy.unquoted(request.components(separatedBy: "\n(Before this").first ?? request)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: #"[ '’-]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?:, ?)?\b(?:um|uh|euh|heu|hum)\b,? ?"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: " +", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func split(_ words: String) -> Set<String> { Set(words.split(separator: " ").map(String.init)) }
    private static let asking = split(
        "can could would will you please hey hi ok okay so just right now real quick quickly briefly in short brief little "
            + "give me us a an the of for my our mine summary summarize summarise sum up recap rundown overview gist read out tell "
            + "what s is are do does say says about there latest newest new recent most last top few couple two three four five 2 "
            + "3 4 5 i ve got have received one sentence sentences words tu te peux pourrais peut moi resume resumer resumes fais "
            + "fait faire donne lis lire dis dire un une petit petite rapide rapidement vite bref bon l d apercu point essentiel "
            + "de des du la le les mes ma nos dans en qu est ce que quoi il y ai j ont disent dit ils elles c plus recents "
            + "recentes derniers dernieres nouveau nouveaux nouvelles deux trois quatre cinq phrase phrases mots recu recus plait "
            + "stp neuf ca synthese comme recemment")
    private static let listed = split("emails mails messages texts chats conversations discussions dms inbox mailbox messagerie")
    private static let latest = split(
        "my our mes ma nos inbox latest newest recent recents recentes last derniers dernieres new nouveaux nouvelles")
    private static let chats = split("messages texts chats conversations discussions dms messagerie")
    private static let mailWords = #"\b(?:e ?mails?|mails?|inbox|mailbox|gmail|outlook|boite de reception)\b"#
    private static let unread =
        #"\b(?:unread|unseen|non lue?s?|pas (?:encore )?lue?s?|pas (?:encore )?ouverte?s?|new (?:e ?mails?|mails?"#
        + #"|messages?|texts?|chats?|conversations?|discussions?)|nou(?:veaux?|vel(?:le)?s?) (?:e ?mails?|mails?"#
        + #"|messages?|texts?|chats?|conversations?|discussions?))\b"#
    private static let goOn = split(
        "yes yeah yep sure ok okay please go on ahead keep going continue carry through read tell give show me us the rest "
            + "others other ones remaining them all of it what s is left next more and now i want would like to hear oui ouais d "
            + "accord vas y allez il te plait stp volontiers bien sur lis dis donne montre raconte detaille moi nous la le les "
            + "suite reste autres je veux voudrais et maintenant ce qui qu aussi too also")
    private static let offer = #"\b(?:rest|others?|more|further|continue|go on|keep going|suite|reste|autres?|detaill\w*)\b"#
    private static let offersAct =
        #"\b(?:send|forward|repl(?:y|ies)|answer|write|draft|delete|remove|archive|move|mark|star|open|click|book|buy"#
        + #"|order|pay|confirm|cancel|call|add|create|save|share|post|accept|decline|envo\w+|transf\w+|repond\w*|ecri\w+"#
        + #"|redig\w+|supprim\w*|archiv\w*|deplac\w*|marqu\w*|ouvr\w*|cliqu\w*|reserv\w*|achet\w*|command\w*|pa(?:ye"#
        + #"|ie)\w*|confirm\w*|annul\w*|appel\w*|ajout\w*|cree\w*|enregistr\w*|partag\w*|publi\w*|accept\w*|refus\w*)\b"#
    private static let counted =
        #"\b(?:couple|two|three|four|five|deux|trois|quatre|cinq|[2-5])\b(?! (?:short )?(?:sentences?|words|phrases?|mots))"#

    private static let opening =
        #"^(?:(?:ok|okay|yes|yeah|sure|oui|hey|holo|holoprime|hover|now|so|and|alors|et|bon|tiens|eh|he|ah|dis(?! moi| nous)|s il te plait"#
        + #"|please|can you|could you|tu peux|peux tu|est ce que tu peux) )+"#
    /// "Comment on Paul's doc" is an order, "comment on fait" a question.
    private static let how =
        #"comment (?:on (?:fait|peut|va|doit|s|se|y)|s|se|est|sont|va|vont|ca|c|je|j|tu|t|il|elle|ils|elles|nous|vous|faire|fait"#
        + #"|fonctionne\w*|marche\w*|aller|avoir|puis|peut|peux|dois|doit|le|la|les|mon|ma|mes|ce|cette|y)\b"#
    private static let asked =
        #"^(?:sum (?:it |this |that |them )?up|summari[sz]e|recap|read (?:me|out|it|this|that|them|the|my)|remind me (?:what|who|when|where"#
        + #"|which)|list(?! .*\b(?:for sale|for \d+|on (?:ebay|etsy|vinted|airbnb|craigslist|facebook|marketplace))\b)"#
        + #"|give me (?:\w+ ){0,3}(?:gist|overview|rundown|recap|summary|points?|details|list|news)|(?:me )?(?:(?:dis|dire)(?: moi| nous)"#
        + #"|(?:lis|lire)(?! .*\b(?:videos?|musique|playlists?|chansons?|albums?|morceaux?|podcasts?|films?)\b)(?: moi| nous| le| la| les| l"#
        + #"| ce| cette| mes| mon| ma)|(?:resume[rs]?|liste[rs]?|explique[rs]?|decris|decrire|recapitule[rs]?)(?: moi| nous| le| la| les| l"#
        + #"| ce| cette| mes| mon| ma))(?! (?:a|au|aux) )|(?:fais|faire|donne|donner)(?: moi)? (?:\w+ ){0,3}(?:points?|resume|recap"#
        + #"|recapitulatif|apercu)|donner?(?: moi)? (?:\w+ ){0,3}(?:details|liste|idee)|donne moi (?:le|la|les|l)(?! (?:itineraire|trajet"#
        + #"|chemin|route|direction))|rappelle moi (?:ce|qui|quand|quel|quelle|ou|comment)|qu|que|quoi|qui|pourquoi|combien|quels?|quelles?"#
        + #"|est ce que|comment (?:on (?:fait|peut|va|doit|s|se|y)|s|se|est|sont|va|vont|ca|c|je|j|tu|t|il|elle|ils|elles|nous|vous|faire|fait"#
        + #"|fonctionne\w*|marche\w*|aller|avoir|puis|peut|peux|dois|doit|le|la|les|mon|ma|mes|ce|cette|y)\b|(?:ou|quand) (?:est|sont|ai|a|se"#
        + #"|dois|part|arrive|commence|finit|sera)|c est (?:quoi|quand|ou)|ai je|suis je)\b"#
    private static let everything =
        #"\b(everything|every|all|each|whole|entire|full|word for word|details?|list|tout|toute?s?|tous|chaque|en entier|mot a mot"#
        + #"|mot pour mot|liste|integral\w*|complete?)\b"#
    /// "Can you", "peux-tu" and anything but a word that asks for an answer.
    private static let polite =
        #"\b(?:(?:can|could|would|will) you|(?:can|could) we|is it possible to|(?:peux|puis|pourrais) tu|tu (?:peux|pourrais)|(?:pouvez"#
        + #"|pourriez) vous|vous (?:pouvez|pourriez)) (?:(?:please|just|maybe|quickly|me|m|nous|stp) )*(?!(?:please|just|maybe|quickly|me|m"#
        + #"|nous|stp|tell|say|give|sum|summar\w+|recap|read|explain|describe|check|see|list|remind me (?:what|who|when|where|which|how)"#
        + #"|confirm|look|find out|let me know|dire|lire|relire|resumer|donner|expliquer|decrire|lister|recapituler|verifier|regarder|voir"#
        + #"|rappeler (?:ce|qui|quand|quel|quelle|ou)|faire (?:un|le) (?:point|resume|recap))\b)\w"#
    /// "Summarize this page in an email to Paul": the summary goes somewhere else than the answer.
    private static let elsewhere =
        #"\b(?:in|into|as|to|dans|en) (?:a|an|un|une)(?: (?:new|short|quick|google|word|nouveau|nouvel|nouvelle|petit))* (?:docs?|documents?"#
        + #"|e mails?|emails?|mails?|messages?|notes?|slides?|sheets?|spreadsheets?|files?|fichiers?|drafts?|brouillons?|tableurs?|tableaux?"#
        + #"|pages?|presentations?|posts?|reply|reponse|tweet)\b|\b(?:by|via|par|through) (?:(?:a|an|un|une) )?(?:(?:direct|quick|slack|short"#
        + #"|petit) )?(?:e mail|email|mail|message|slack|whatsapp|sms|text)\b"#
    private static let wish =
        #"\b(?:i need you to|il faut que tu|j ai besoin que tu)\b|\b(?:i want|i d like|i would like|je veux|je voudrais"#
        + #"|j aimerais)\b(?! (?:to know|to hear|you to tell|savoir|que tu me dises))"#
    /// "Tell the group I'm late", "leave a comment": somebody else hears it.
    private static let others =
        #"^(?:please |ok |okay )?(?:drop|leave|note|jot|mind|comment on(?! (?:fait|peut|va|doit|s|se|y)\b))\b|\b(?:tell|telling|remind"#
        + #"|inform|notify|warn|ask|asking) (?!me\b|us\b|if\b|for\b|about\b)|\bremind me to\b"#
    /// "List my bike in the shopping app": a list may be something to write.
    private static let lists =
        #"\blist\w* .*\b(?:in|on|to|dans|sur|for|pour) (?:my |the |our |mon |ma |mes |le |la |l )?(?:\w+ ){0,2}(?:apps?|applis?"#
        + #"|applications?|carts?|lists?|maps?|notes?|files?|profile|panier|purchase|sale|vente)\b|\blist\w* .* as (?:sold|done)\b"#
    /// Where the request starts, and where it may go on to something else.
    private static let part =
        #"(?:^|[.!?;:,]+ |\b(?:and|then|but|after that|et|puis|mais|ensuite|apres ca) )(?:(?:and|then|after that|also|please|just|maybe|now"#
        + #"|so|yes|yeah|no|ok|okay|sure|hey|holo|holoprime|hover|nice|great|super|perfect|et|puis|ensuite|apres ca|aussi|alors|oui|non|bon"#
        + #"|tiens|eh|he|ah|dis(?! moi| nous)|parfait|s il te plait|stp|vite)\b[.!?;:,]* ?)*"#
    /// What a question starts with or goes on with.
    private static let goesOn =
        #"(?!(?:le|la|les|l|en|y) \w+(?:er|ir|re)\b)(?:the|a|an|my|your|our|their|his|her|its|this|that|these|those|it|they|he|she|we|i|you"#
        + #"|any\w*|some\w*|every\w*|all|no|nothing|nobody|none|both|each|other|others|more|not|until|till|there|word for word|what\w*|when\w*"#
        + #"|who\w*|which|where\w*|why|how|if|whether|is|are|was|were|do|does|did|has|have|had|am|should|will|would|can i|tell me|tell us|say"#
        + #"|give me|explain|describe|summari[sz]e|sum|read|recap|list|(?:remind|show) me (?:what|how|when|where|which|who)|(?:can|could|would"#
        + #"|will) you|let me know|with|without|for|from|by|can we|could we|may i|on|in|at|of|to|about|as|than|or|but|because|since|so"#
        + #"|especially|including|like|please|thanks|thank you|today|tomorrow|tonight|yesterday|next|last|one|two|three|only|just the|le|la"#
        + #"|les|l|un|une|des|du|de|d|mon|ma|mes|ton|ta|tes|son|sa|ses|notre|nos|votre|vos|leur|leurs|ce|cet|cette|ces|c|ca|cela|il|elle|ils"#
        + #"|elles|on|je|j|tu|t|nous|vous|qu|que|qui|quoi|quand|combien|pourquoi|quels?|quelles?|ou|si|s|est|sont|jusqu|mot a mot|mot pour mot"#
        + #"|ai|as|a|y|avec|sans|pour|par|dans|en|sur|chez|au|aux|vers|avant|apres|depuis|surtout|notamment|comme|mais|car|donc|ni|ne|pas|plus"#
        + #"|tout|toute|tous|toutes|aussi|(?:peux|puis|pourrais) tu|(?:pouvez|pourriez) vous|(?:me )?(?:dis|dire|lis|lire|liste[rs]?"#
        + #"|rappelle moi (?:ce|qui|quand|quel|quelle|ou)|fais|faire|donner?)|dites moi|donne moi|raconte[rz]? (?:moi|nous)|explique[rz]?|decris|decrire"#
        + #"|resume[rsz]?|recapitule[rs]?|s il|stp|svp|merci|aujourd|demain|hier|ce soir|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche"#
        + #"|monday|tuesday|wednesday|thursday|friday|saturday|sunday|\d+|deux|trois)\b"#
}
