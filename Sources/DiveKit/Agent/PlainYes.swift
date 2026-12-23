import Foundation
import NaturalLanguage

/// A plain yes in the languages Hover hears beside English and French, which OrderGate reads. The whole sentence must be made of these
/// words, and one of them must say yes: "sí, gracias", but not "sí, dos". Anything else is no yes.
enum PlainYes {
    private struct Words {
        let languages: Set<NLLanguage>
        let yes, with: [String]
        /// Written without spaces: whole sentences.
        var whole = false
    }

    private static let all: [Words] = [
        .init(
            languages: [.spanish], yes: ["si", "confirmo"],
            with: ["por favor", "gracias", "claro", "adelante", "hazlo", "hagalo", "vale", "de acuerdo", "haz el pedido", "pidelo", "compralo"]),
        .init(
            languages: [.italian], yes: ["si", "confermo"],
            with: ["per favore", "grazie", "certo", "va bene", "procedi", "pure", "fallo", "ordina", "ordinalo"]),
        .init(
            languages: [.portuguese], yes: ["sim", "confirmo"],
            with: ["por favor", "obrigado", "obrigada", "claro", "pode", "pode fazer", "faz o pedido", "faca o pedido"]),
        .init(
            languages: [.german], yes: ["ja", "jawohl"],
            with: ["bitte", "danke", "gerne", "genau", "klar", "mach das", "bestellen", "bestell es", "bestatige", "ich"]),
        .init(languages: [.dutch], yes: ["ja"], with: ["graag", "bedankt", "alsjeblieft", "alstublieft", "prima", "hoor", "doe maar", "bestel maar"]),
        .init(
            languages: [.swedish, .norwegian, .danish], yes: ["ja"], with: ["tack", "takk", "tak", "garna", "gjerne", "gerne", "bestall", "bestill", "bestil"]),
        .init(languages: [.polish], yes: ["tak", "potwierdzam"], with: ["prosze", "poprosze", "dziekuje", "zamow", "zamawiam"]),
        .init(languages: [.arabic], yes: ["نعم"], with: ["من فضلك", "شكرا", "تفضل"]),
        .init(languages: [.hindi], yes: ["हाँ", "हां", "हा"], with: ["जी", "कृपया", "ठीक है", "कर दो", "कर दीजिए", "धन्यवाद"]),
        .init(languages: [.japanese], yes: ["はい", "ええ", "お願いします", "はいお願いします", "はい注文して", "はい注文してください"], with: [], whole: true),
        .init(languages: [.korean], yes: ["네", "예", "네부탁해요", "네부탁합니다", "네해주세요", "네주문해주세요", "네진행해주세요"], with: [], whole: true),
    ]
    private static let known: [NLLanguage] = [.english, .french] + all.flatMap { Array($0.languages) }

    /// The languages in which these words are a yes.
    static func languages(_ words: String) -> Set<NLLanguage> {
        guard !words.contains(where: { "?？؟".contains($0) }) else { return [] }
        let line = plain(words)
        guard !line.isEmpty else { return [] }
        return all.reduce(into: []) { found, w in
            let yes = w.yes.map(plain)
            if w.whole {
                if yes.contains(line.replacingOccurrences(of: " ", with: "")) { found.formUnion(w.languages) }
            } else {
                let any = (yes + w.with.map(plain)).joined(separator: "|"), says = yes.joined(separator: "|")
                if line.range(of: "^(?:(?:\(any))(?: |$))+$", options: .regularExpression) != nil,
                    line.range(of: "(?:^| )(?:\(says))(?: |$)", options: .regularExpression) != nil
                {
                    found.formUnion(w.languages)
                }
            }
        }
    }

    /// These words are a yes to this question: it was asked in their language, or in English. "Tak" is yes in Polish and thanks in Danish.
    static func answers(_ words: String, to question: String) -> Bool {
        let spoken = languages(words)
        guard !spoken.isEmpty else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = known
        recognizer.processString(question)
        let asked = Set(recognizer.languageHypotheses(withMaximum: 3).filter { $0.value > 0.2 }.keys)
        return !asked.isDisjoint(with: spoken) || asked.contains(.english) && Set(plain(words).split(separator: " ")) != ["tak"]
    }

    /// The question marks of Japanese and Arabic, as the others.
    static func marked(_ text: String) -> String { text.replacingOccurrences(of: "？", with: "?").replacingOccurrences(of: "؟", with: "?") }

    private static func plain(_ text: String) -> String {
        ActionGate.fold(text).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
