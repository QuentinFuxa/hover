import Foundation

/// Before a click that books in the user's name: have they said the day, the time and for how many? Like the purchase gate, it
/// has no setting.
enum Reservation {
    /// "Confirm booking", "Réserver".
    static func books(_ label: String?) -> Bool {
        let t = plain(label ?? "").components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        return has(t, #"^(?:the |le |bouton )?"# + booking + #"(?: button| bouton)?$"#)
    }

    /// What the user has not said: the day and the time, if the page shows some, and for how many, if it asks.
    /// Nothing is missing when they point to a message that says it ("the table Paul asks for in his email").
    static func unsaid(_ said: String, shown: String) -> [String] {
        let said = plain(said), page = plain(shown)
        if has(said, elsewhere) { return [] }
        var missing: [String] = []
        if !has(said, day), has(page, #"\b(?:date|day|jour|"# + days + "|" + shortDays + #")\b"#) { missing.append("the day") }
        if !has(said, hour), !has(said, nights), has(page, #"\b\d{1,2} ?(?:[:h] ?\d{2}|am\b|pm\b)"#) { missing.append("the time") }
        if !has(said, party), has(page, #"\b(?:people|persons?|personnes?|guests?|party size|couverts?|convives?|table (?:for|pour))\b"#) {
            missing.append("for how many people")
        }
        return missing
    }

    static func refusal(_ unsaid: [String]) -> String {
        let what = unsaid.joined(separator: " and ")
        return "✗ Not clicked: this makes a reservation in the user's name, and they have not said \(what). Do not choose for them. Call answer now: "
            + "the place and the day, what is still free on the screen (say if several places have a similar name), and ask \(what), with a question mark."
    }

    private static let booking =
        #"(?:(?:confirm|complete|finish|make|request|submit|send) (?:the |my |your |this |a )?(?:booking|reservation|appointment)(?: request)?"#
        + #"|(?:submit|send|confirm) (?:the |my |your )?request"#
        + #"|book (?:a |the |this |my )?(?:table|appointment|visit|slot|room)|(?:book|reserve)(?: now| it)?"#
        + #"|(?:confirmer|valider|finaliser|terminer|soumettre|envoyer) (?:la |ma |votre |le |mon )?(?:demande(?: de)? )?(?:reservation|rendez vous|rdv)"#
        + #"|(?:soumettre|envoyer|confirmer|valider) (?:la |ma |votre )?demande"#
        + #"|reserver(?: (?:une |la |cette |ma )?table| maintenant| ce creneau)?|(?:prendre|demander) (?:un |le |ce )?(?:rendez vous|rdv))"#
    private static let number =
        #"(?:\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|une?|deux|trois|quatre|cinq|sept|huit|neuf"#
        + #"|dix(?:.(?:sept|huit|neuf))?|onze|douze|treize|quatorze|quinze|seize|vingt(?:.et.une?|.(?:deux|trois))?)"#
    private static let days =
        #"(?:mon|tues|wednes|thurs|fri|satur|sun)day|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|janvier|fevrier|avril|juin|juillet"#
        + #"|aout|septembre|octobre|novembre|decembre|january|february|april|june|july|august|september|october|november|december"#
    private static let shortDays = "mon|tues?|wed|thu(?:rs)?|fri|sat|sun|lun|mar|mer|jeu|ven|sam|dim"
    private static let ordinal =
        #"(?:(?:(?:twenty|thirty).)?(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth)|tenth|eleventh|twelfth|thirteenth"#
        + #"|fourteenth|fifteenth|sixteenth|seventeenth|eighteenth|nineteenth|twentieth|thirtieth)"#
    private static let day =
        // "Mon" alone is also a French word, and Sam a person. "May" and "march" are also verbs.
        #"\b(?:"# + days + "|(?:" + shortDays + #")(?=\.|,? ?\d| (?:at|the|morning|evening|night|a|le|matin|soir|midi)\b)"#
        + #"|today|tonight|tomorrow|this (?:evening|morning|afternoon)|now|day after|weekend|week end|aujourd.?hui|ce (?:soir|matin|midi)"#
        + #"|cet apres.midi|demain|maintenant|whenever|any ?(?:day|time)|earliest|first (?:free|available)|au plus tot|le plus tot"#
        + #"|\d{1,2}(?:st|nd|rd|th)|(?:le|du|from) \d{1,2}|\d{1,2}[/.]\d{1,2}|(?:may|march|mars|mai) (?:the )?(?:\d{1,2}|"# + ordinal
        + #")|(?:\d{1,2}|"# + ordinal + "|premier) (?:of )?(?:may|march|mars|mai)|(?:on|for) the " + ordinal + #")\b"#
    private static let hour =
        #"\b"# + number + #"(?: (?:thirty|fifteen|forty.five|o.?five|ten|twenty))? ?(?:am|pm|a\.m|p\.m|in the (?:morning|afternoon|evening)"#
        + #"|at night|du (?:matin|soir)|de l.apres.midi)\b|\b\d{1,2} ?(?:h(?:\b|\d)|:|heures?\b|am\b|pm\b|a\.m|p\.m|o.?clock)"#
        + #"|\b(?:at|around|about|from|by|before|after|vers|a|des|half past|quarter (?:past|to)) "# + number
        + #"\b(?! (?:people|persons?|personnes?|guests?|of us))|\b"# + number + #" (?:heures?|o.?clock|thirty|fifteen|forty.five)\b"#
        + #"|\b(?:noon|midday|midnight|midi|minuit)\b"#
        + #"|\b(?:any ?time|whenever|earliest|latest|first (?:free|available)|as (?:early|late) as|n.importe quelle heure|peu importe"#
        + #"|premier creneau|au plus tot|le plus tot|le plus tard)\b"#
    /// A stay is by the day, not by the hour.
    private static let nights =
        #"\b(?:nights?|nuits?|check.?in|stay(?:ing)?|hotel|hostel|airbnb|auberge|gite|chambre)\b|\bfrom (?:the )?\S+ (?:\S+ )?(?:to|until|till) |\bdu \S+ (?:\S+ )?au "#
    private static let party =
        #"\b(?:for|of|we.?re|we are|we.?ll be|there.?(?:s|ll be)|party of|table of|pour|sera|serons|sommes|est) "# + number
        // "Pour dix-neuf heures", "for seven in the evening"
        + #"\b(?!.(?:sept|huit|neuf|et|deux|trois)\b)(?! ?(?:h\b|:|heures?|[ap]\.?m\b|o.?clock|thirty|fifteen|forty|in the|at night"#
        + #"|du (?:matin|soir)|euros?|minutes?|hours?))|\b"# + number
        + #" (?:people|persons?|personnes?|guests?|of us|adults?|adultes?|couverts?|seats?|places?)\b"#
        + #"|\b(?:just me|on my own|by myself|alone|tout seul|toute seule|both of us|nous deux|tous les deux|(?:me|i) and|and (?:me|i|my)"#
        + #"|et moi|with my|avec m(?:a|on)|with [a-z]+|avec [a-z]+)\b"#
    private static let elsewhere =
        #"\b(?:in|from|per|like|as|see|dans|selon|d.apres|comme|suivant) (?:\S+ ){0,2}?(?:e.?mail|mail|courriel|message|text|texto|sms|invitation)\b"#
        + #"|\b(?:wrote|texted|sent|emailed|messaged) (?:to )?(?:me|us)\b|\b(?:m|nous) ?.?a (?:ecrit|envoye)\b"#

    private static func plain(_ text: String) -> String { text.lowercased().folding(options: .diacriticInsensitive, locale: nil) }
    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
}
