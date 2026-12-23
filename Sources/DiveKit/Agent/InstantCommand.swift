import Foundation

/// Requests that need no model: directions and a few keys, spoken or typed, run at once
/// ("up", "left left down", "right three times", "enter", "again"), in English and French ("gauche gauche bas").
///
/// Speech-to-text often hears a lone command word as a near-homophone ("lift" for left, "write" for
/// right); those count too. A request is a command only if every word in it is understood, so a
/// sentence that merely contains "down" still goes to the model.
public enum InstantCommand {
    public struct Match: Equatable {
        public let lines: [String]
        /// What the user sees: "↑ ↑ ←".
        public let caption: String
    }

    private static let keys: [(words: [String], line: String, glyph: String)] = [
        (["up", "haut"], "press up", "↑"),
        (["down", "dawn", "bas"], "press down", "↓"),
        (["left", "lift", "gauche"], "press left", "←"),
        (["right", "write", "droite"], "press right", "→"),
        (["enter", "return", "entree"], "press return", "⏎"),
        (["space", "espace"], "press space", "␣"),
        (["escape", "esc", "echap"], "press escape", "⎋"),
    ]
    /// Whole requests (after fillers are dropped) that are one shortcut.
    private static let phrases: [String: (line: String, glyph: String)] = {
        var m: [String: (line: String, glyph: String)] = [:]
        func add(_ keys: [String], _ line: String, _ glyph: String) { for k in keys { m[k] = (line, glyph) } }
        add(["next tab", "onglet suivant"], "press ctrl+tab", "Next tab")
        add(["previous tab", "onglet precedent"], "press ctrl+shift+tab", "Previous tab")
        add(["new tab", "nouvel onglet"], "press cmd+t", "New tab")
        add(["close tab", "ferme onglet"], "press cmd+w", "Close tab")
        add(["back", "go back", "retour", "reviens", "page precedente"], "press cmd+[", "Back")
        add(["forward", "go forward", "page suivante"], "press cmd+]", "Forward")
        add(["reload", "refresh", "actualise", "recharge"], "press cmd+r", "Reload")
        add(["zoom", "zoom in", "zoome"], "press cmd+=", "Zoom in")
        add(["zoom out", "dezoome"], "press cmd+-", "Zoom out")
        add(["copy", "copie"], "press cmd+c", "Copy")
        add(["paste", "colle"], "press cmd+v", "Paste")
        add(["cut", "coupe"], "press cmd+x", "Cut")
        add(["select all", "selectionne tout", "tout selectionner"], "press cmd+a", "Select all")
        add(["undo", "defais"], "press cmd+z", "Undo")
        add(["redo", "refais"], "press cmd+shift+z", "Redo")
        add(["page down", "scroll down", "descends", "descend", "plus bas"], "press pagedown", "Page down")
        add(["page up", "scroll up", "remonte", "plus haut"], "press pageup", "Page up")
        add(["top", "tout haut", "haut page"], "press cmd+up", "Top")
        add(["bottom", "tout bas", "bas page"], "press cmd+down", "Bottom")
        add(["full screen", "fullscreen", "plein ecran"], "press ctrl+cmd+f", "Full screen")
        return m
    }()
    private static let again: Set<String> = ["again", "repeat", "encore"]
    private static let fillers: Set<String> = [
        "the", "to", "then", "and", "go", "please", "x", "times",
        "a", "en", "de", "la", "le", "l", "vers", "puis", "et", "va", "s", "il", "te", "vous", "plait", "stp", "fois",
    ]
    /// The fillers that may end a request. After any other one, more is coming ("enter a…", "coupe le…").
    private static let endings: Set<String> = ["please", "x", "times", "go", "plait", "stp", "fois"]
    private static let counts: [String: Int] = [
        "2": 2, "3": 3, "4": 4, "5": 5, "two": 2, "three": 3, "four": 4, "five": 5, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5,
    ]

    /// `lenient` (a game is on: a direction ran moments ago): a lone short word that matches
    /// nothing goes to the direction whose word starts like it ("lef" → left, "rye" → right).
    public static func parse(_ text: String, last: Match? = nil, lenient: Bool = false) -> Match? {
        let tokens = normalize(text)
        guard let end = tokens.last, tokens.count <= 10 else { return nil }
        if tokens.count > 1, fillers.contains(end), !endings.contains(end) { return nil }
        let core = tokens.filter { !fillers.contains($0) }.joined(separator: " ")
        if let p = phrases[core] { return Match(lines: [p.line], caption: p.glyph) }
        if lenient, tokens.count == 1, let t = tokens.first, lookup(t) == nil, t.count <= 6, let key = guess(t) {
            return Match(lines: [key.line], caption: key.glyph)
        }
        var steps: [(line: String, glyph: String)] = []
        var pendingCount: Int?
        var any = false
        for token in tokens {
            if fillers.contains(token) { continue }
            if let n = counts[token] {
                // "three times left" (before) or "left three times" (after).
                if let lastStep = steps.last, pendingCount == nil, any {
                    steps.append(contentsOf: Array(repeating: lastStep, count: n - 1))
                } else {
                    pendingCount = n
                }
                continue
            }
            if again.contains(token) {
                guard let last else { return nil }
                steps.append(contentsOf: zip(last.lines, last.caption.split(separator: " ").map(String.init)).map { ($0, $1) })
                any = true
                continue
            }
            guard let key = lookup(token) else { return nil }
            steps.append(contentsOf: Array(repeating: (key.line, key.glyph), count: pendingCount ?? 1))
            pendingCount = nil
            any = true
        }
        guard any, !steps.isEmpty, steps.count <= 12 else { return nil }
        return Match(lines: steps.map(\.line), caption: steps.map(\.glyph).joined(separator: " "))
    }

    private static func lookup(_ token: String) -> (line: String, glyph: String)? {
        // A letter typed twice ("lefft") is forgiven. Nothing looser: "center", "light" and "list" are one letter off a key.
        let single = token.reduce(into: "") { if $0.last != $1 { $0.append($1) } }
        return keys.first { $0.words.contains(token) || $0.words.contains(single) }.map { ($0.line, $0.glyph) }
    }

    private static func guess(_ token: String) -> (line: String, glyph: String)? {
        guard let first = token.first else { return nil }
        switch first {
        case "u": return ("press up", "↑")
        case "d": return ("press down", "↓")
        case "l": return ("press left", "←")
        case "r", "w": return ("press right", "→")
        default: return nil
        }
    }

    static func normalize(_ text: String) -> [String] {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
}
