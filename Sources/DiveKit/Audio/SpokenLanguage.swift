import Foundation
import NaturalLanguage

/// The languages people can talk to Hover in: the 15 that Gradium transcribes.
///
/// Nothing has to be chosen. The speech engines tell the language of each utterance themselves, and what must be known on this
/// Mac (a stop word, a sentence left open, the voice for a reply) is read from the words.
public enum SpokenLanguage {
    /// ISO 639-1 codes, as Gradium writes them (Norwegian is `no`), with the name people know the language by.
    public static let all: [(code: String, name: String)] = [
        ("en", "English"), ("fr", "Français"), ("de", "Deutsch"), ("es", "Español"), ("it", "Italiano"), ("pt", "Português"),
        ("nl", "Nederlands"), ("pl", "Polski"), ("sv", "Svenska"), ("no", "Norsk"), ("fi", "Suomi"), ("ja", "日本語"),
        ("ko", "한국어"), ("ar", "العربية"), ("hi", "हिन्दी"),
    ]

    /// The only language to expect (Hover → Spoken Input), or nil: whichever one is spoken, sentence by sentence.
    public static var chosen: String? { valid(Preferences.spokenLanguage) }

    static func valid(_ code: String?) -> String? { all.contains { $0.code == code } ? code : nil }

    /// Whether Parakeet, the voice model on this Mac, knows the language.
    public static func onThisMac(_ code: String) -> Bool { letters[code] != nil }

    // MARK: telling the language of some words

    /// The language of a request or a reply; nil when the words do not tell ("Safari", "ok").
    public static func of(_ text: String) -> String? {
        if let script = script(text) { return script }
        let words = words(in: text)
        let english = words.filter(englishWords.contains).count, french = words.filter(frenchWords.contains).count
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = all.map { NLLanguage($0.code == "no" ? "nb" : $0.code) }
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first else { return english > french ? "en" : french > english ? "fr" : nil }
        let code = best.key.rawValue == "nb" ? "no" : best.key.rawValue
        // On a few words, the names in them mislead the recognizer ("open Safari", "book a table at Chez Janou").
        if english != french, best.value < 0.6 || code == "en" || code == "fr" { return english > french ? "en" : "fr" }
        return best.value >= 0.6 && words.count > 1 ? code : nil
    }

    /// Languages with letters of their own.
    private static func script(_ text: String) -> String? {
        var counts: [String: Int] = [:], latin = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF: counts["ja", default: 0] += 3  // kana: no other language has them
            case 0x4E00...0x9FFF: counts["ja", default: 0] += 1
            case 0xAC00...0xD7AF, 0x1100...0x11FF: counts["ko", default: 0] += 2
            case 0x0600...0x06FF: counts["ar", default: 0] += 1
            case 0x0900...0x097F: counts["hi", default: 0] += 1
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: latin += 1
            default: break
            }
        }
        // An app or a name is often written in Latin letters ("Safariを開いて"), a foreign word is quoted in a longer request.
        guard let (code, count) = counts.max(by: { $0.value < $1.value }), count * 3 >= latin else { return nil }
        return code
    }

    static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// How many words there are. Japanese has no spaces: about three characters make one.
    static func count(_ text: String) -> Int {
        let dense = text.unicodeScalars.filter { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }.count
        return dense > 1 ? max(words(in: text).count, (dense + 2) / 3) : words(in: text).count
    }

    /// Pieces of a transcript as one text: a space between them, except between two Japanese characters.
    static func join(_ pieces: [String]) -> String {
        func dense(_ c: Character?) -> Bool {
            guard let scalar = c?.unicodeScalars.first?.value else { return false }
            return (0x3000...0x30FF).contains(scalar) || (0x4E00...0x9FFF).contains(scalar) || (0xFF00...0xFFEF).contains(scalar)
        }
        return pieces.reduce(into: "") { out, piece in
            guard !piece.isEmpty else { return }
            out += (out.isEmpty || dense(out.last) && dense(piece.first) ? "" : " ") + piece
        }
    }

    private static func list(_ words: String) -> Set<String> { Set(words.split(separator: " ").map(String.init)) }
    private static let englishWords = list(
        "the a an and or to of for in at with from my your this that these those it is are was what which who when where why how open close "
            + "show find search play write send reply click scroll go turn read tell put make create add book buy delete remove move please can "
            + "could would you me i about need want next previous back down up left right all every new copy paste start launch check look")
    private static let frenchWords = list(
        "le la les un une des du de et ou à au aux dans sur avec pour par mon ma mes ton ta tes ce cet cette ces est sont quel quelle quels "
            + "quelles qui quoi quand où pourquoi comment combien ouvre ouvrir ferme montre trouve cherche joue écris envoie réponds clique "
            + "défile va mets lis dis fais crée ajoute réserve achète supprime enlève déplace peux tu je moi il elle veux besoin suivant "
            + "suivante précédent haut bas gauche droite tout tous toutes nouveau nouvel nouvelle copie colle lance regarde plaît que l d j qu c n s")

    // MARK: words that are acted on without a model

    /// The whole of what the user said is "stop".
    static func isStop(_ words: String) -> Bool {
        stops.contains(words) || turns.contains(words) || chosen.map { ownStops[$0] == words } ?? false
    }
    /// The same while they still speak: not words that also begin a request ("para mañana…", "cancela la reunión").
    static func isStopSoFar(_ words: String) -> Bool { stops.contains(words) }

    /// As `Agent.normalize` leaves them. Every word stops in every language: the words before it do not matter.
    private static let stops: Set<String> = [
        "stop", "cancel", "stop stop", "stop it",
        "arrête", "arrete", "annule", "arrête toi", "arrete toi", "arrête tout", "arrete tout", "arrête ça", "stoppe",
        "stopp", "halt", "hör auf", "aufhören", "abbrechen", "anhalten",  // German; "stopp" is also Swedish and Norwegian
        "detente", "detén", "párate",
        "fermati", "smettila",
        "pare", "pára", "parar",
        "stoppen", "hou op", "ophouden",
        "zatrzymaj się", "przestań", "stój",
        "sluta", "stanna",
        "slutt", "stans",
        "lopeta", "pysähdy",
        "ストップ", "止まって", "とまって", "止めて", "とめて", "やめて", "キャンセル", "中止", "停止",
        "멈춰", "멈춰줘", "그만", "그만해", "중지", "정지", "스톱", "취소",
        "توقف", "قف",
        "रुको", "रुक जाओ", "रुकिए", "स्टॉप",
    ]
    private static let turns: Set<String> = [
        "para", "basta", "alto", "ferma", "zatrzymaj", "peruuta", "أوقف", "اوقف", "बंद करो", "रद्द करो", "बस",
        "cancela", "cancelar", "annulla", "annuleer", "annuleren", "anuluj", "avbryt", "keskeytä", "إلغاء", "الغاء",
    ]
    /// The whole of what the user said is to forget the conversation so far. As `Agent.normalize` leaves the words.
    static func forgets(_ words: String) -> Bool { forgetting.contains(words) }

    private static let forgetting: Set<String> = [
        "forget everything", "forget this conversation", "forget the conversation", "forget our conversation", "forget what i said",
        "oublie tout", "oublie cette conversation", "oublie la conversation", "oublie notre conversation", "oublie ce que j ai dit",
        "vergiss alles", "olvida todo", "olvídalo todo", "dimentica tutto", "esquece tudo", "esqueça tudo", "vergeet alles",
        "zapomnij wszystko", "zapomnij o wszystkim", "glöm allt", "glem alt", "unohda kaikki", "全部忘れて", "全部忘れてください",
        "다 잊어줘", "전부 잊어줘", "انس كل شيء", "सब भूल जाओ",
    ]
    /// Stop words that are an everyday word elsewhere ("seis" is six in Spanish and Portuguese): only when their language is chosen.
    private static let ownStops = ["fi": "seis"]

    /// The words stop on one that needs more ("ouvre Slack et", "clique sur le", "send it to").
    static func leftOpen(_ text: String) -> Bool {
        let words = words(in: text)
        guard let last = words.last else { return false }
        switch of(text) ?? chosen {
        case "ja": return ["を", "に", "で", "と", "へ", "は", "が"].contains { text.hasSuffix($0) }
        case "ko": return ["을", "를", "에서", "와", "과", "하고", "그리고"].contains { text.hasSuffix($0) }
        case let code?: return open[code]?.contains(last) == true
        case nil: return open["en"]!.contains(last) || open["fr"]!.contains(last)
        }
    }

    private static let open: [String: Set<String>] = [
        "en": list(
            "and or but the a an to of for in on at with from into my your his her our their this that then so because open click go type "
                + "search send find show write um uh like please can could would is are"),
        "fr": list(
            "et ou mais puis donc car le la les l un une des du de d à au aux dans sur avec pour par chez vers mon ma mes ton ta tes sa ses "
                + "notre nos votre leur ce cet cette ces que qu qui si ouvre clique va cherche envoie trouve montre écris tape mets peux euh heu ben"),
        "de": list(
            "und oder aber dann der die das den dem des ein eine einen einem einer zum zur von vom für in im am bei nach mein meine "
                + "meinen dein dass öffne suche klicke zeige schreibe äh ähm"),
        "es": list("y o pero luego el la los las un una de del a al para en con por mi mis tu su que abre busca pulsa muestra escribe eh este"),
        "it": list(
            "e o ma poi il lo la i gli le un uno una di del della dei a al alla per in nel nella su sul con da dal mio mia che apri cerca clicca "
                + "mostra scrivi ehm"),
        "pt": list("e ou mas depois o a os as um uma de do da dos das para em no na com por meu minha que abre abra procura procure clica clique"),
        "nl": list("en of maar dan de het een van voor in met naar bij mijn dat die open zoek klik toon schrijf eh uh"),
        "pl": list("i lub ale potem w we na do z ze dla o od mój moja moje że otwórz znajdź kliknij pokaż napisz yyy"),
        "sv": list("och eller men sedan en ett den det i för med till min mitt mina att öppna sök klicka visa skriv eh"),
        "no": list("og eller men så en ei et den det i for med til min mitt mine at å åpne søk klikk vis skriv eh"),
        "fi": list("ja tai mutta sitten että avaa etsi napsauta näytä kirjoita öö"),
        "ar": list("و أو ثم في على من إلى عن مع افتح ابحث اضغط اكتب"),
        "hi": list("और या फिर को में का की के से पर कि"),
    ]

    // MARK: this Mac's voice model and voices

    /// The letters each language Parakeet knows adds to ASCII. Its other languages are left out: a lone word is never heard as Russian or Greek.
    private static let letters: [String: String] = [
        "en": "", "fr": "àâæçéèêëîïôœùûüÿ", "de": "äöüß", "es": "áéíñóúü¿¡", "it": "àèéìíîòóùú", "pt": "àáâãçéêíóôõúü", "nl": "áèéëíïóöúü",
        "pl": "ąćęłńóśźż", "sv": "åäöé", "fi": "äöåšž",
    ]
    private static let marks = "’‘“”«»–—…€£°"
    private static let everyLetter = alphabet(letters.values.joined())
    private static func alphabet(_ extra: String) -> CharacterSet { CharacterSet(charactersIn: extra + extra.uppercased() + marks) }

    /// Which word pieces the voice model on this Mac may write: those of `language`, or of any language it shares with Hover.
    static func alphabet(for language: String?) -> CharacterSet { language.flatMap { letters[$0] }.map(alphabet) ?? everyLetter }

    /// The voice that reads `text` aloud: `english`, the user's own regional voice, unless the text is in another language.
    static func voice(for text: String, english: Locale) -> Locale {
        guard let code = of(text), code != "en" else { return english }
        return Locale(identifier: voices[code] ?? "en-US")
    }
    private static let voices = [
        "fr": "fr-FR", "de": "de-DE", "es": "es-ES", "it": "it-IT", "pt": "pt-PT", "nl": "nl-NL", "pl": "pl-PL", "sv": "sv-SE", "no": "nb-NO",
        "fi": "fi-FI", "ja": "ja-JP", "ko": "ko-KR", "ar": "ar-SA", "hi": "hi-IN",
    ]
}
