import Foundation

/// The words in a request that are looked for on this Mac, for the languages other than English. English has its lists where they
/// are used. French has the same ones; for the rest, Holo reads the request (`RequestReading`) and only what must be known before
/// is here.
extension SpokenLanguage {
    // MARK: "open Safari"

    /// The app in "ouvre l'app Notes", "öffne Safari", "Safariを開いて": the words as they are, to be matched with an installed app.
    static func appToOpen(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        for pattern in openers {
            guard
                let found = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
                    .firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let range = Range(found.range(at: 1), in: t)
            else { continue }
            return String(t[range])
        }
        return nil
    }
    private static let asking = #"^(?:s.il te pla[iî]t,? |stp,? )?(?:(?:est.ce que )?tu peux |peux.tu |tu pourrais |pourrais.tu )?"#
    private static let openers = [
        asking + #"(?:ouvre|ouvrir|lance|lancer|d[eé]marre|d[eé]marrer)(?:.moi)? "#
            + #"(?:l.application |l.appli |l.app |le |la |les |l['’]|mon |ma )?(.+?)(?:,? s.il te pla[iî]t|,? s.il vous pla[iî]t|,? stp|,? merci| (?:sur|de) mon mac)?$"#,
        #"^(?:öffne|starte) (?:bitte )?(?:die app |den |die |das )?(.+?)(?:,? bitte)?$"#,
        #"^(?:abre|abra|abrir|apri|avvia) (?:la app |l.app |la aplicación |o app |o |a |el |la |il )?(.+?)(?:,? por favor|,? per favore)?$"#,
        #"^(?:otwórz|uruchom|öppna|starta|åpne|start|avaa|käynnistä) (?:aplikację |appen )?(.+?)(?:,? proszę|,? tack|,? takk|,? kiitos)?$"#,
        #"^(.+?) ?を ?(?:開いて|起動して)(?:ください)?$"#, #"^(.+?)(?:을|를)? ?(?:열어|실행해) ?(?:줘|주세요)?$"#,
        #"^افتح (?:تطبيق )?(.+)$"#, #"^(.+?) (?:खोलो|खोलें|खोलिए|खोल दो)$"#,
    ]

    /// "Start the music", "lance la musique", "starte die Musik" are about more than an app. "Start Safari" and "lance l'app notes" are not.
    static func startsMore(_ text: String) -> Bool {
        let verb = asking + #"(?:start|launch|lance|lancer|d[eé]marre|d[eé]marrer|starte|avvia|uruchom|starta|käynnistä)(?:.moi)? (?:bitte )?"#
        guard let start = text.range(of: verb, options: [.regularExpression, .caseInsensitive]) else { return false }
        let what = text[start.upperBound...]
        return what.first?.isLowercase == true
            && what.range(of: #"\b(?:app|appli|application|appen|aplikację)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
    }

    // MARK: what a request may need

    /// The English words that `HoloTools.schemas` and `Agent.hints` look for, for what a request in French says.
    static func inEnglish(_ request: String) -> String {
        let t =
            " "
            + request.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: #"[ '’-]+"#, with: " ", options: .regularExpression) + " "
        return french.compactMap { t.range(of: #"\b(?:"# + $0.0 + #")\b"#, options: .regularExpression) == nil ? nil : $0.1 }.joined(separator: " , ")
    }
    private static let french: [(String, String)] = [
        ("cartes? (?:de|du|des|d)|la carte|sur (?:google )?maps|ou je suis|ma position", "maps , where i am"),
        ("itineraires?", "directions"), ("reperes?|epingles?|marqueurs?", "placemark"), ("zoome[rz]?|agrandi[srt]\\w*", "zoom"),
        ("copie[rz]?|recopie[rz]?", "copy"), ("colle[rz]?", "paste"), ("captures? d ecran", "screenshot"),
        ("jusqu (?:en bas|a la fin|au bout)|tout en bas|en bas de (?:la |cette )?page|(?:a|vers) la fin", "to the bottom"),
        ("tout en haut|en haut de (?:la |cette )?page", "to the top"),
        ("diagrammes?|croquis|organigramme", "diagram"), ("dessine[rz]?|dessins?", "draw a drawing"), ("tableau blanc", "whiteboard"),
        (
            "montre[rz]? (?:moi )?(?:comment|ou)|(?:apprends?|explique[rz]?) (?:moi )?(?:a|comment)|pas a pas|etape par etape|guide[rz]? moi",
            "show me how , step by step"
        ),
        ("comment (?:je |on |tu |puis je |est ce qu(?:e je| on) )?(?:fais|fait|faire|peux|peut|pourrais)", "how do i"),
        ("entoure[rz]?|encadre[rz]?|souligne[rz]?|surligne[rz]?|annote[rz]?|fleches?", "circle"), ("a l ecran|sur (?:l|mon) ecran", "on the screen"),
        ("differences?|compare[rz]?", "compare"), ("(?:qui|que) (?:cloche|ne va pas|va pas)|critique[rz]?", "what is wrong"), ("etiquettes?", "label"),
        ("reprodui[srt]\\w*", "reproduce"), ("musique|chansons?|morceaux?", "music"), ("plein ecran", "full screen"),
    ]

    /// Tools kept from a request in a language whose words are not looked for: it might need them.
    static func readable(_ request: String) -> Bool { ["en", "fr", nil].contains(of(request)) }

    // MARK: questions

    /// The text with the question marks of other scripts, and the Japanese endings that need none, as "?".
    static func questionMarked(_ text: String) -> String {
        text.replacingOccurrences(of: "[？؟]", with: "?", options: .regularExpression)
            .replacingOccurrences(of: #"(です|ます|ません|でしょう|ました)か[。.]?(?=\s|$)"#, with: "$1か?", options: .regularExpression)
    }
}
