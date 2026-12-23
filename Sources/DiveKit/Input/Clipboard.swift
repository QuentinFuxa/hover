import AppKit

/// The clipboard belongs to the user. Hover pastes what it copied itself, or what the user asked it to paste; a
/// password or a key only after they confirm. Its content is never logged, and a secret is never shown to a model.
@MainActor final class Clipboard {
    private let board: NSPasteboard
    /// The change count after Hover's own last copy: any other one means someone else wrote since.
    private var own: Int?
    /// A click that may be on a "Copy" button or menu item: the count before it, until something else happens.
    private var clicked: (count: Int, at: TimeInterval)?

    init(_ board: NSPasteboard = .general) { self.board = board }

    var count: Int { board.changeCount }
    var isOwn: Bool { own == board.changeCount }

    func reset() { own = nil; clicked = nil }

    /// Hover just wrote to the clipboard.
    func filled() { own = board.changeCount }

    /// Hover writes this text itself.
    func fill(_ text: String, html: String? = nil) {
        board.clearContents()
        board.setString(text, forType: .string)
        if let html { board.setString(html, forType: .html) }
        filled()
    }

    /// After Hover's ⌘C or ⌘X: waits for the app to write, and to finish (some write in two steps).
    func copied(since before: Int) async {
        for _ in 0..<12 where board.changeCount == before { try? await Task.sleep(nanoseconds: 40_000_000) }
        guard board.changeCount != before else { return }
        var last = -1
        for _ in 0..<5 where last != board.changeCount {
            last = board.changeCount
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        filled()
    }

    func willClick() { clicked = (board.changeCount, ProcessInfo.processInfo.systemUptime) }

    /// Before the next action: the clipboard changed since Hover's click, with nothing from the user in between
    /// (`userActed`), so that click copied.
    func settleClick() {
        guard let click = clicked else { return }
        let late = ProcessInfo.processInfo.systemUptime - click.at > 10
        guard late || click.count != board.changeCount else { return }  // the app may still be writing
        clicked = nil
        if !late { filled() }
    }

    func userActed() { clicked = nil }

    // MARK: whether to paste

    enum Verdict: Equatable { case paste, confirm, refuse }

    /// `asked`: the user wants what they copied themselves pasted.
    nonisolated static func verdict(own: Bool, asked: Bool, sensitive: Bool) -> Verdict {
        guard own || asked else { return .refuse }
        return sensitive ? .confirm : .paste
    }

    func verdict(asked: Bool) -> Verdict {
        // The content is read only when it may be pasted.
        Self.verdict(own: isOwn, asked: asked, sensitive: (isOwn || asked) && isSensitive)
    }

    nonisolated static let refused =
        "Not pasted: the clipboard holds something the user copied, and they did not ask to paste it. "
        + "Use write for text you composed. To move text from the screen, select it and press cmd+c first."
    nonisolated static let declined = "Not pasted: the clipboard may hold a password or a key, and the user did not confirm. Do not try again."

    /// A password manager marks its copies; anything else is judged by its shape.
    var isSensitive: Bool {
        let marks = Set((board.types ?? []).map(\.rawValue))
        if !marks.isDisjoint(with: ["org.nspasteboard.ConcealedType", "com.agilebits.onepassword"]) { return true }
        return board.string(forType: .string).map(Self.looksSecret) ?? false
    }

    private nonisolated static let secrets = [
        "-----BEGIN [A-Z ]*PRIVATE KEY",
        "\\b(sk|pk|rk|hk)[-_–—][A-Za-z0-9_–—-]{16,}",
        "\\b(gh[pousr]_|github_pat_|glpat-|npm_|hf_|ya29\\.|AIza|AGE-SECRET-KEY-|xox[a-z]-)[A-Za-z0-9_.-]{16,}",
        "\\b(AKIA|ASIA)[0-9A-Z]{16}\\b",
        "\\beyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.",
        "(?i)(api[ _-]?key|secret|token|password|passwd|passphrase|mot de passe)[\"' ]*[:=][\"' ]*[^\\s\"']{8,}",
    ]

    nonisolated static func looksSecret(_ text: String) -> Bool {
        let text = String(text.prefix(20_000))
        if secrets.contains(where: { text.range(of: $0, options: .regularExpression) != nil }) { return true }
        // One long word of mixed characters, on its own: a generated password or token. Not an address, a path or an id
        // in the usual 8-4-4-4-12 form.
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...512).contains(word.count), !word.contains(where: \.isWhitespace), !word.contains("://"), !word.hasPrefix("/"), !word.hasPrefix("www."),
            word.range(of: "^[^@]+@[^@]+\\.[a-zA-Z]+$|\\.[a-z0-9]{2,5}$|^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", options: .regularExpression)
                == nil,
            word.contains(where: \.isNumber), word.contains(where: \.isLetter)
        else { return false }
        if word.count >= 32, word.allSatisfy(\.isHexDigit) { return true }
        let cased = word.contains(where: \.isUppercase) && word.contains(where: \.isLowercase)
        let kinds = Dictionary(grouping: word, by: { $0 }).count
        return cased && kinds >= 10 && (word.count >= 40 || !word.contains("/"))
    }

    // MARK: what is a paste

    /// ⌘V, with Shift or Option or not. `held`: modifiers already down.
    nonisolated static func isPaste(_ keys: [String], held: [String] = []) -> Bool {
        let flags = (keys + held).compactMap { KeyMap.modifier($0)?.flag }
        return keys.last { KeyMap.modifier($0) == nil }?.lowercased() == "v" && flags.contains(.maskCommand) && !flags.contains(.maskControl)
    }

    nonisolated static func isCopy(_ keys: [String]) -> Bool {
        let main = keys.last { KeyMap.modifier($0) == nil }?.lowercased()
        return (main == "c" || main == "x") && keys.contains { KeyMap.modifier($0)?.flag == .maskCommand }
    }

    /// A command line of the executor: "press cmd+shift+v".
    nonisolated static func isPaste(line: String) -> Bool {
        guard case .success(.press(let keys, _))? = CommandParser.parse(line) else { return false }
        return isPaste(keys)
    }

    /// A Paste button or menu item, by its name on screen or in the model's words; not a field that says "Paste a link".
    nonisolated static func isPasteControl(_ name: String) -> Bool {
        let t = name.lowercased().replacingOccurrences(of: "[⌘⇧⌥⌃]+ ?v|cmd\\+(shift\\+)?v", with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let command = "(paste|coller)( (and|et) [a-zà-ÿ ]+| (without|sans|special|as|with|avec)\\b[a-zà-ÿ ]*)?"
        let place =
            "( ?(button|menu|item|option|command|entry|icon|bouton|commande|in the|from the|du|dans le|context|contextual|contextuel|edit|édition))*"
        let before = "(the |le |la |edit |édition |menu |bouton |option |commande )*"
        return has(t, "^\(before)[\"“«'’ ]*\(command)[\"”»'’ ]*\(place)$")
    }

    // MARK: what the user asked for

    private nonisolated static func fold(_ s: String) -> String {
        " " + s.lowercased().replacingOccurrences(of: "[^\\p{L}\\p{N}]+", with: " ", options: .regularExpression) + " "
    }
    private nonisolated static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    private nonisolated static let paste = " (paste|pastes|pasting|colle|coller|collez|colles|recolle|recoller) "
    private nonisolated static let negated =
        " (do not|don t|dont|never|without|not|no need to|instead of) (\\w+ ){0,2}(paste|pasting) | ne (\\w+ ){0,2}(colle|coller|collez|colles) "
        + "| (sans|pas|jamais|au lieu de|évite de) (\\w+ ){0,1}coller "

    /// The user wants something pasted: their words, in English or French.
    nonisolated static func mentionsPaste(_ words: String) -> Bool {
        has(fold(words).replacingOccurrences(of: negated, with: "  ", options: .regularExpression), paste)
    }

    /// The user wants their own clipboard used: "paste it here", "use what I copied", "colle le lien". Not when the
    /// request has Hover copy first ("copy the summary and paste it in my notes"): that must be its own copy.
    nonisolated static func asksForUsersClipboard(_ request: String, later: String = "") -> Bool {
        let said = fold(later)
        if has(said, negated) { return false }
        let text = (fold(request) + said).replacingOccurrences(of: negated, with: "  ", options: .regularExpression)
        let theirs =
            " i (just |ve |have |already |had ){0,3}(copied|cut) | copied (text|link|url|address|content|image|picture|paragraph) "
            + "| (from|using|use|with|what s (on|in)|what is (on|in)|contents? of) (my |the )?clipboard | (?<!to |onto |into )my clipboard "
            + "| j ai (\\w+ )?(copié|copie|coupé) | je viens de (copier|couper) | (le|la|les|l|mon|ma|mes|ce|cette|ces) \\w+ (copié|copiée|copiés|copiées) "
            + "| (contenu|contient|depuis|utilise|avec|colle|coller|collez) (\\w+ ){0,3}presse papiers? | mon presse papiers? "
        if has(text, theirs) { return true }
        let copies = " (copy|copying|cut|copie|copier|copies|copiez|coupe|couper) "
        return has(text, paste) && !has(text, copies)
    }
}
