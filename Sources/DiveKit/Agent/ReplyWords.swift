import Foundation

/// What a reply of Holo's is, in the languages other than English that it may be written in: an offer to do more, a report of
/// where it is, or an action it describes instead of doing. Also whether a request is a click.
enum ReplyWords {
    /// "¿Necesitas algo más?" at the end of a finished job, but not "¿La cancelo, la muevo u otra cosa?". French is in `ReplyPolicy`.
    private static let offers: [(offer: String, or: String)] = [
        (#"\b(?:algo|alguna cosa) más\b|\botra cosa\b|\bqué más puedo\b"#, #"\b(?:o|u)\b"#),
        (#"\bqualcos.altro\b|\bqualcosa d.altro\b|\bnient.altro\b|\bcos.altro posso\b|(?<!\bun )\baltro\s*\?"#, #"\b(?:o|oppure)\b"#),
        (#"\balgo mais\b|\bmais alguma coisa\b|\boutra coisa\b|\bque mais posso\b"#, #"\bou\b"#),
        (#"\bnoch (?:et)?was\b|\bsonst noch\b|\betwas anderes\b"#, #"\boder\b"#),
        (#"\bnog iets\b|\biets anders\b|\bverder nog\b"#, #"\bof\b"#),
        (#"\bcoś jeszcze\b|\bjeszcze coś\b|\bcze(?:goś|mś) jeszcze\b|\bczymś jeszcze\b|\bcoś innego\b"#, #"\b(?:lub|albo)\b"#),
        (#"\bnågot (?:annat|mer)\b"#, #"\beller\b"#),
        (#"\bnoe (?:annet|mer)\b"#, #"\beller\b"#),
        (#"\bjota(?:in|kin) muuta\b|\bmuuta apua\b"#, #"\b(?:tai|vai)\b"#),
        ("(?:他|ほか)に(?:も)?(?:何か|なにか)", "それとも|または"),
        ("더 필요|더 도와|다른 도움", "아니면|또는"),
        ("شيء آخر|شيئا آخر", #"\bأو\b"#),
        ("और कुछ|कुछ और", #"(?:^|\s)या\s"#),
    ].map { (plain($0.0), plain($0.1)) }

    /// `text` without the questions that only offer more. Its question marks are "?" (`SpokenLanguage.questionMarked`).
    static func withoutOffers(_ text: String) -> String {
        var out = text
        while let range = questions(in: out).first(where: { isOffer(String(out[$0])) }) { out.removeSubrange(range) }
        return out
    }

    private static func questions(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = [], from = text.startIndex
        while let range = text.range(of: #"[^.!?。！\n]*\?"#, options: .regularExpression, range: from..<text.endIndex) {
            found.append(range)
            from = range.upperBound
        }
        return found
    }

    private static func isOffer(_ question: String) -> Bool {
        let said = plain(question.lowercased())
        return offers.contains { has(said, $0.offer) && !has(said, $0.or) }
    }

    /// "J'ai ouvert la page": where Holo is, not what the user asked. A longer text also says something else.
    static func reportsNavigation(_ answer: String) -> Bool { matches(answer, navigation) }

    /// "Clique sur le bouton Envoyer", "Voy a abrir los ajustes". Words that also say what something does are left out:
    /// "Ouvre les réglages" is an answer to "what does this button do?".
    static func describesAction(_ text: String) -> Bool { matches(text, action) }

    private static let navigation = whole([
        #"j ai (?:ouvert|navigué)|je suis (?:maintenant )?(?:sur|dans)(?! que)|(?:la page|l onglet|le site) (?:est (?:maintenant )?ouverte?|affiche)"#,
        #"(?:ya )?he (?:abierto|navegado)|abrí|(?:ya )?estoy en|la página (?:ya )?(?:está abierta|muestra)"#,
        #"ho (?:aperto|navigato)|sono (?:ora |adesso )?(?:su|sul|sulla|nella)|la pagina (?:è (?:ora )?aperta|mostra)"#,
        #"abri|naveguei|estou (?:na|no|em)|a página (?:está aberta|mostra)"#,
        #"ich habe .{1,80} geöffnet|ich bin (?:jetzt )?auf|die seite (?:ist (?:jetzt )?(?:geöffnet|offen)|zeigt)"#,
        #"ik heb .{1,80} geopend|ik ben (?:nu )?op|de pagina (?:is (?:nu )?(?:geopend|open)|toont)"#,
        #"otworzył[ea]m|jestem (?:teraz )?na|strona (?:jest (?:teraz )?otwarta|pokazuje)"#,
        #"jag (?:har öppnat|öppnade)|jag är (?:nu )?på|sidan (?:är (?:nu )?öppen|visar)"#,
        #"jeg (?:har åpnet|åpnet)|jeg er (?:nå )?på|siden (?:er (?:nå )?åpen|viser)"#,
        #"avasin|olen (?:nyt )?sivulla|sivu (?:on (?:nyt )?auki|näyttää)"#,
        ".{1,60}(?:を開きました|に移動しました|を表示しています)$",
        ".{1,60}(?:열었습니다|열었어요|이동했습니다)$",
        "(?:لقد )?(?:فتحت|انتقلت إلى)|الصفحة مفتوحة",
        ".{1,60}(?:खोल दिया है|खोल दिया|खुल गया है)$",
    ])

    private static let action = whole([
        #"(?:cliquez|clique|appuyez|appuie) sur|tapez|saisissez|ouvrez|sélectionnez|choisissez|faites défiler|allez (?:dans|sur)|je vais(?! bien)|laissez? moi"#,
        #"ha(?:z|ga) clic|puls[ae] (?:en|el|la)|seleccione|voy a|déjame"#,
        #"fai clic|clicca|premi|sto per|ora (?:apro|clicco)|lasciami"#,
        #"clique (?:em|no|na)|pressione|vou|deixe me"#,
        #"klicken? (?:sie )?auf|klicken sie|drücken? (?:sie )?auf|ich (?:werde|klicke|öffne)|lass mich"#,
        #"klik op|druk op|ik (?:ga|zal)|laat me"#,
        #"kliknij|naciśnij|kliknę|otworzę|zamierzam"#,
        #"klicka på|tryck på|jag (?:ska|kommer att)|låt mig"#,
        #"klikk på|trykk på|jeg skal|la meg"#,
        #"napsauta|klikkaa|paina|aion|avaan"#,
        ".{1,60}(?:をクリックします|をクリックしてください|を押します|を押してください|を開きます)$",
        ".{1,60}(?:클릭하세요|클릭합니다|클릭하겠습니다|누르세요|열겠습니다)$",
        "انقر|اضغط|سأنقر|سأضغط|سأفتح",
        ".{1,60}(?:क्लिक करें|क्लिक करूँगा|क्लिक करूंगा|खोलूँगा|खोलूंगा)$",
    ])

    /// "Click Save", "Could you press Q3?", "Clique sur Envoyer": a click on something the user names. Not a key ("press escape"),
    /// nor "select" and "choose", which often ask for a choice.
    static func asksClick(_ request: String) -> Bool { matches(Agent.intentKey(Agent.ownWords(request)), click) }

    private static let click: String = {
        let polite =
            #"(?:(?:just|now|ok|okay|hey|hover|go ahead and|(?:can|could|would|will) you|vas y|(?:est ce que )?(?:tu peux|vous pouvez)|peux tu|pouvez vous"#
            + #"|bitte|por favor|puedes|per favore|puoi|pode) )*"#
        let verbs = [
            "(?:double |right )?click|tap|press|hit",
            "(?:double )?cliqu(?:e|ez|er)|appu(?:ie|yez|yer) sur",  // "clique" is also Portuguese
            "(?:haz|haga|hacer|da|dale) (?:doble )?clic|puls[ae]|press?ion[ae]",
            "(?:fai|fare) (?:doppio )?clic|clicc?(?:a|are?)|premi|premere",
            "carreg(?:a|ue) (?:em|no|na)",
            "(?:klicke?n?|drücke?n?)(?: sie)?|tippe?n?(?: sie)? auf",  // "tippe Hallo" is typing
            "(?:dubbel)?klik|(?:druk|tik) op",
            "kliknij|naciśnij|wciśnij",
            "(?:dubbel)?klicka|tryck|klikk|trykk",
            "napsauta|napauta|klikkaa|paina",
            "(?:انقر|اضغط)ي?",
        ].joined(separator: "|")
        let key =
            #"(?:the |la touche )?(?:enter|return|esc|escape|tab|space|entrée|échap|espace|(?:up|down|left|right)(?: arrow)?"#
            + #"|(?:cmd|command|ctrl|control|alt|shift)(?: (?:\w{1,5}|return|delete|escape))*)(?: key)?"#
        // The verb comes last in these; another action before it ("…て ", "…고 ", "और") makes it a longer task.
        let before = "(?:(?!て |고 | और | फिर ).){1,60}"
        return whole([
            polite + "(?:" + verbs + ")(?= (?!(?:" + key + ")$))",
            before + "(?:クリック|タップ|押)(?:して(?:ください|くれる)?)?$",
            before + "(?:클릭|클릭해|눌러)(?: ?(?:줘|주세요|줄래))?$",
            before + "(?:(?:पर|को) (?:क्लिक|टैप) (?:करो|करें|कर दो|कीजिए)|दबा(?:ओ|एं|इए| दो))$",
        ])
    }()

    private static func whole(_ patterns: [String]) -> String { plain("^(?:" + patterns.joined(separator: "|") + #")(?=\s|$)"#) }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        let said = plain(Agent.normalize(text))
        return said.count < 140 && has(said, pattern)
    }

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    /// Without accents: a pattern and the text it reads go through the same folding.
    private static func plain(_ s: String) -> String { s.folding(options: .diacriticInsensitive, locale: nil) }
}
