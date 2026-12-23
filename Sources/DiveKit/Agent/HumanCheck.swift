import ApplicationServices
import Foundation
import NaturalLanguage

/// CAPTCHAs, "I'm not a robot" boxes and "verify you are human" pages, in English and in French. They are for the user alone: Hover
/// refuses to touch them, asks, and waits until the page has moved on.
enum HumanCheck {
    enum Kind: Int, Comparable {
        /// A box to tick or letters to copy in a form: the rest of the form can be filled in first.
        case box
        /// The whole page is the check.
        case page
        /// A puzzle is open: images to pick, a button to hold, a piece to slide.
        case challenge

        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    static let refusal =
        "✗ Not done: this check is for the user alone. Hover asks them to pass it and waits. Never touch it; go on with the task once it is passed."
    static let passed = "The user dealt with the human check. Leave it alone, and go on with the task from this screen."
    static let tooLong = "I waited ten minutes for the human check on this page. Ask me again once you have passed it."
    static let tooMany = "This site keeps asking for a human check. Do this part yourself, then ask me again."

    /// One sentence, in the language of the request.
    static func ask(_ request: String) -> (text: String, french: Bool) {
        let reader = NLLanguageRecognizer()
        reader.languageConstraints = [.english, .french]
        reader.processString(request.components(separatedBy: "\n(Before this").first ?? request)
        return reader.dominantLanguage == .french
            ? ("Passez la vérification anti-robot sur cette page, je continue juste après.", true)
            : ("Please pass the “not a robot” check on this page, and I’ll carry on.", false)
    }

    // MARK: the box

    /// The box itself, by its name in Accessibility, the words on it or Holo's words for it. Not a page or a setting about such boxes, nor a
    /// song of that name. `title`: the user asked for something of that name (`asksForTitle`), so the name alone says nothing.
    static func isBox(_ label: String?, role: String = "", title: Bool = false) -> Bool {
        let label = label ?? "", said = plain(label)
        guard !said.isEmpty, !["AXLink", "AXHeading"].contains(role) else { return false }
        if matches(said, "^(?:\(widget))") { return true }
        let rest = said.replacingOccurrences(of: #"\b(?:\#(claim)|\#(order))\b"#, with: " ", options: .regularExpression)
        let named = rest != said
        guard named || matches(said, #"\b(?:\#(name))\b"#) else { return false }
        let left = rest.replacingOccurrences(of: #"\b(?:\#(name))\b"#, with: " ", options: .regularExpression).split(separator: " ").map(String.init)
        let toggle = ["AXCheckBox", "AXRadioButton", "AXSwitch"].contains(role)
        let control = left.contains(where: named ? boxes.contains : { boxes.contains($0) || puzzle.contains($0) })
        let only = left.allSatisfy { $0.count == 1 || fillers.contains($0) || boxes.contains($0) || !named && puzzle.contains($0) }
        guard named else { return only && (control || ["AXTextField", "AXTextArea"].contains(role)) }
        if control { return only || !left.contains(where: about.contains) }
        // "I Am Not a Robot" is a song: a page writes its box as a sentence.
        return only && (toggle || !title && (matches(said, #"\b(?:\#(order))\b"#) || !matches(label, #"\b(?:Robot|Bot|Human|Humaine?)\b"#)))
    }

    /// "Play I'm Not a Robot": the user wants what has that name.
    static func asksForTitle(_ request: String) -> Bool {
        let said = plain(request)
        return matches(said, #"\b(?:\#(claim))\b"#) && !matches(said, #"\b(?:box|checkbox|captcha|case|tick|check|click|coche[rz]?|clique[rz]?|site|page)\b"#)
    }

    /// The point is on the row of such a box: its square is left of the words, and Holo may only have called it "checkbox".
    static func isOnBox(_ x: Double, _ y: Double, in lines: [WorkingMemory.Line]) -> Bool {
        lines.contains { line in
            let box = line.box, tall = box.height * 0.6
            let row = CGRect(x: box.minX - 60, y: box.minY - tall, width: box.width + 70, height: box.height + 2 * tall)
            return row.contains(CGPoint(x: x, y: y)) && isBox(line.text)
        }
    }

    /// The field of the letters to copy: it has any name, and comes under their sentence.
    static func isUnderLetters(_ x: Double, _ y: Double, in lines: [WorkingMemory.Line]) -> Bool {
        lines.contains { line in
            let box = line.box
            let field = CGRect(x: box.minX - 60, y: box.maxY, width: box.width + 120, height: 200)
            return field.contains(CGPoint(x: x, y: y)) && matches(plain(line.text), "^(?:\(letters))$")
        }
    }

    /// Keys that tick what tab has reached: only tab, space and return, and not a lone tab or return.
    static func ticks(_ lines: [String]) -> Bool {
        let keys = lines.filter { !$0.hasPrefix("wait ") }
        let pressed = Set(keys.filter { $0.hasPrefix("press ") }.map { String($0.dropFirst(6)) })
        guard !keys.isEmpty, keys.allSatisfy({ $0.hasPrefix("press ") }), pressed.isSubset(of: ["tab", "shift+tab", "space", "return", "enter"]) else {
            return false
        }
        return pressed.contains("space") || pressed.contains { $0.hasSuffix("tab") } && !pressed.isDisjoint(with: ["return", "enter"])
    }

    // MARK: the page

    /// The lines, then each one joined with the line straight below it: the box's sentence often takes two in French, with the maker's name
    /// beside it.
    static func joined(_ lines: [WorkingMemory.Line]) -> [WorkingMemory.Line] {
        lines
            + lines.flatMap { line in
                lines.compactMap { next in
                    let a = line.box, b = next.box, drop = b.midY - a.midY
                    guard drop > 0, drop <= 1.9 * max(a.height, b.height), abs(a.minX - b.minX) <= 12, plain(line.text).split(separator: " ").count <= 7
                    else { return nil }
                    return WorkingMemory.Line(text: line.text + " " + next.text, box: a.union(b))
                }
            }
    }

    /// The check on this screen, from its lines of text. A line counts when it is the check's own sentence, not when it speaks of one.
    static func find(in lines: [String]) -> Kind? {
        let said = lines.map(plain)
        // A sentence can go on on the next line.
        let sentences = said + zip(said, said.dropFirst()).map { $0 + " " + $1 }
        if sentences.contains(where: { matches($0, "^(?:\(tasks))$") || matches($0, #"^(?:\#(pick)) (?:\#(squares))\b"#) }) { return .challenge }
        if sentences.contains(where: { matches($0, #"^(?:\#(pick)) (?:\#(images))\b"#) }),
            said.contains(where: { puzzleButtons.contains($0) || matches($0, around) || speaksOf($0) })
        {
            return .challenge
        }
        if sentences.contains(where: { matches($0, "^(?:\(pages))$") }) { return .page }
        guard lines.contains(where: { isBox($0) }) || sentences.contains(where: { matches($0, "^(?:\(letters))$") }) else { return nil }
        return said.contains { matches($0, around) } ? .page : .box
    }

    /// Whether this reply of Holo's waits until the user has passed the check. A box in a form stops nothing before Holo says it is in the way.
    /// On the first step (`first`) the page may be left over from before: going elsewhere is fine, and so is a question about it.
    /// `answered`: what the user has already dealt with, or told Hover to leave.
    static func holds(_ kind: Kind, tool: String?, lines: [String] = [], said: String = "", first: Bool, question: Bool, answered: Kind?) -> Bool {
        if let answered, kind <= answered { return false }
        let answers = tool == nil || tool == "answer"
        if first, answers ? question : leaves(tool ?? "", lines) { return false }
        return kind > .box || answers && speaksOf(said)
    }

    /// Another app, another page or another tab.
    private static func leaves(_ tool: String, _ lines: [String]) -> Bool {
        ["open_app", "go_to_url", "look_at_display"].contains(tool) || !lines.isEmpty && lines.allSatisfy { $0.hasPrefix("press cmd+") }
    }

    private static func speaksOf(_ answer: String) -> Bool {
        matches(plain(answer), #"\b(?:\#(claim)|\#(order)|\#(name)|not a (?:ro)?bot|pas un (?:ro)?bot|security check|verification de securite)\b"#)
    }

    /// Looks at the screen once in a while, until the user has passed the check: it is gone, or no puzzle has opened and they have left it alone
    /// since they used the mouse or the keyboard, for longer when it is a whole page. Twice in a row, as a page can change in two goes.
    struct Watch {
        private let buttons: Set<String>
        private var read: Bool  // the check could be read on the screen
        private var clear = 0
        private var looks: Int?  // since the user last did something

        /// `lines`: the screen when Hover asked.
        init(_ lines: [String]) {
            buttons = Set(lines.map(plain)).intersection(puzzleButtons)
            read = find(in: lines) != nil
        }

        mutating func passed(_ lines: [String], acted: Bool) -> Bool {
            looks = acted ? 0 : looks.map { $0 + 1 }
            guard !lines.isEmpty else { return false }
            let kind = find(in: lines), left = (looks ?? 0) >= (kind == .page ? 10 : 2)
            let opened = !Set(lines.map(plain)).intersection(puzzleButtons).subtracting(buttons).isEmpty
            clear = kind == nil && read || kind != .challenge && left && !opened ? clear + 1 : 0
            read = read || kind != nil
            return clear >= 2
        }
    }

    // MARK: words

    static func plain(_ text: String) -> String {
        Agent.normalize(text.folding(options: .diacriticInsensitive, locale: nil))
    }
    private static func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    /// "I'm not a robot", as Vision reads it too ("l'm", "Im").
    private static let claim =
        #"(?:[il1] ?m|i am) (?:not (?:an? )?(?:ro)?bot|(?:a )?human(?: being)?)"#
        + #"|je (?:ne )?suis (?:pas (?:un )?(?:ro)?bot|(?:une? )?(?:etre )?humaine?)"#
    /// "Verify you are human".
    private static let order =
        #"(?:verify|confirm|prove|check)(?: that| if)? you ?(?:are|re) (?:(?:an? )?(?:real )?(?:human(?: being)?|person)|not a (?:ro)?bot)"#
        + #"|(?:verifie|confirme|prouve)[rz]? que vous (?:etes(?: bien)?|n etes pas)(?: une?)? (?:etre )?(?:humaine?|(?:ro)?bot)"#
    private static let name = #"(?:re|h ?|fun)?captcha|human verification|verification humaine|(?:verification|controle) anti robots?"#
    /// What the boxes of hCaptcha, reCAPTCHA and Cloudflare call themselves in Accessibility.
    private static let widget =
        #"widget (?:containing|contenant) .*(?:captcha|challenge|defi|securite)|h ?captcha checkbox|recaptcha challenge"#
        + #"|(?:the )?(?:cloudflare|turnstile)(?: security| verification| turnstile| human)* (?:checkbox|check box|box|widget|challenge)$"#

    private static let boxes: Set<String> = [
        "checkbox", "box", "tickbox", "checkmark", "widget", "challenge", "case", "cocher", "coche", "button", "bouton", "slider", "curseur",
    ]
    private static let puzzle: Set<String> = [
        "image", "images", "tile", "tiles", "puzzle", "code", "characters", "letters", "text", "input", "field", "audio",
        "caracteres", "lettres", "texte", "champ", "saisie",
    ]
    private static let fillers = Set(
        """
        the an this that check tick mark square empty small icon label labelled labeled with saying says reading next to beside left right of in on
        for from at by and under below above please white blue unchecked cloudflare google security challenge verification verify human captcha
        recaptcha hcaptcha turnstile privacy terms required la le les un une du de des cochee vide petite petit pour cote gauche droite securite
        confidentialite conditions verifier requis et sous datadome geetest arkose
        """.split { $0 == " " || $0 == "\n" }.map(String.init))
    /// Words of a setting, a page or a song about such a box.
    private static let about: Set<String> = [
        "enable", "disable", "show", "hide", "add", "require", "allow", "use", "display", "include", "remove", "settings", "setting", "users", "visitors",
        "what", "why", "how", "when", "does", "article", "video", "result", "link", "tab", "song", "title", "heading", "album", "playlist", "search",
        "activer", "desactiver", "afficher", "masquer", "ajouter", "exiger", "autoriser", "utiliser", "demander", "reglages", "utilisateurs", "visiteurs",
        "comment", "pourquoi", "quoi", "lien", "resultat", "onglet", "titre", "chanson", "morceau", "recherche",
    ]

    /// The sentence of a puzzle, whole.
    private static let tasks =
        #"(?:please )?(?:press|click|tap|activate)(?: and)? hold(?: the button)?(?: below)?(?: to)? (?:\#(order))(?: \w+){0,8}"#
        + #"|(?:appuyez|maintenez|cliquez)(?: \w+){0,6} (?:\#(order))(?: \w+){0,8}"#
        + #"|slide (?:right )?to (?:secure your access|complete the puzzle)"#
        + #"|faites glisser(?: \w+){0,3} pour (?:securiser votre acces|completer le puzzle)"#
    /// The first words of one with images: "select all squares with", before the name of what to pick. Images can also be a user's own.
    private static let pick =
        #"(?:please )?(?:select|click|choose|pick)(?: on)? (?:all|each|every)(?: the)?"#
        + #"|(?:veuillez )?(?:selectionne[rz]|clique[rz] sur|choisi(?:r|ssez)) (?:toute?s les|chaque)"#
    private static let squares = #"(?:squares?|tiles?|cases?|carres?) \#(with)"#
    private static let images = #"(?:images?|pictures?|photos?) \#(with)"#
    private static let with = "(?:with|containing|that|showing|avec|contenant|comportant|montrant|ou|qui)"
    /// The sentence over letters to copy.
    private static let letters =
        #"(?:please )?(?:enter|type|copy) the (?:characters|letters) (?:that )?(?:you see|shown|displayed)(?: below| above| in (?:the|this) (?:image|picture))*"#
        + #"|(?:please )?(?:enter|type|copy) the (?:characters|letters|digits|numbers|words?|text|code)(?: you see| shown| displayed)?"#
        + #" (?:of|in|from|on) (?:the|this) (?:image|picture)(?: \w+){0,10}"#
        + #"|(?:please )?(?:enter|type|copy|solve|answer|complete)(?: \w+){1,10} (?:\#(order))"#
        + #"|(?:veuillez )?\#(copy) les (?:caracteres|lettres|chiffres)(?: que vous voyez| affichee?s| visibles)(?: ci dessous| (?:dans|sur) (?:l|cette) ?image)*"#
        + #"|(?:veuillez )?\#(copy) les (?:caracteres|lettres|chiffres)(?: que vous voyez| affichee?s| visibles)? (?:ci dessous|(?:de|dans|sur) (?:l|cette) ?image)"#
        + #"(?: \w+){0,10}|(?:veuillez )?(?:\#(copy)|resolvez|repondez|completez)(?: \w+){1,10} (?:\#(order))"#
    private static let copy = "(?:saisi(?:r|ssez)|entre[rz]|tape[rz]|recopie[rz])"
    private static let puzzleButtons: Set<String> = ["verify", "skip", "next", "verifier", "valider", "ignorer", "passer", "suivant"]
    /// The sentence of a page that is only the check.
    private static let pages =
        #"let s (?:\#(order))"#
        + #"|(?:please |veuillez )?(?:\#(order)) (?:(?:by completing|to continue|to proceed|to access|before)|en (?:effectuant|realisant|completant)"#
        + #"|(?:pour|avant de) (?:continuer|poursuivre|acceder))(?: \w+){0,10}"#
    /// What such a page says around its box.
    private static let around =
        #"^ray id\b|\bsecurity by cloudflare\b|\bsecurite (?:par|de) cloudflare\b|^performing (?:a )?security (?:verification|check)\b"#
        + #"|\bneeds to review the security of your connection\b|\bdoit verifier la securite de votre connexion\b"#
        + #"|\b(?:unusual|suspicious) (?:traffic|activity) from your (?:computer )?network\b|\btrafic exceptionnel sur votre reseau\b"#
        + #"|^access to this page has been denied\b|^complete the security check\b|^(?:just a moment|un instant)\b"#
}
