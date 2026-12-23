import Foundation

/// How long a new event lasts. A calendar form starts with one hour, and Holo saved half an hour as "20:30 to 21:30", then said thirty minutes.
enum EventLength {
    /// Nil for one hour, for no length, and when nothing is added.
    static func hint(_ request: String) -> String? {
        let words = plain(request)
        guard let length = minutes(request), length != 60, has(words, add), !has(words, other) else { return nil }
        let (h, m) = (length / 60, length % 60)
        let said = h == 0 ? "\(m) minutes" : "\(h) hour" + (h > 1 ? "s" : "") + (m > 0 ? " \(m) minutes" : "")
        return "The event lasts \(said). New events last one hour: set the end time too, and check it before you save."
    }

    /// The length the user said, when they said one.
    static func minutes(_ request: String) -> Int? {
        let words = plain(request), found = lasts.matches(in: words, range: NSRange(words.startIndex..., in: words))
        guard found.count == 1 else { return nil }
        func part(_ name: String) -> String? {
            [name + "1", name + "2"].lazy.compactMap { Range(found[0].range(withName: $0), in: words) }.first.map { String(words[$0]) }
        }
        let value =
            part("name").flatMap { names[$0] } ?? part("hours").flatMap { Int($0) }.map { $0 * 60 }
            ?? part("minutes").flatMap { Int($0) ?? numbers[$0.replacingOccurrences(of: "-", with: " ")] }
        return value.flatMap { 5...600 ~= $0 ? $0 : nil }
    }

    private static let names = [
        "a quarter of an hour": 15, "half an hour": 30, "half hour": 30, "three quarters of an hour": 45, "an hour": 60, "one hour": 60,
        "an hour and a half": 90, "one and a half hours": 90, "two hours": 120, "three hours": 180, "un quart d'heure": 15, "une demi-heure": 30,
        "une demi heure": 30, "trois quarts d'heure": 45, "une heure": 60, "une heure et demie": 90, "deux heures": 120, "deux heures et demie": 150,
        "trois heures": 180,
    ]
    private static let numbers = [
        "o five": 5, "ten": 10, "fifteen": 15, "twenty": 20, "twenty five": 25, "thirty": 30, "thirty five": 35, "forty": 40, "forty five": 45,
        "fifty": 50, "fifty five": 55, "cinq": 5, "dix": 10, "quinze": 15, "vingt": 20, "vingt cinq": 25, "trente": 30, "trente cinq": 35,
        "quarante": 40, "quarante cinq": 45, "cinquante": 50, "cinquante cinq": 55,
    ]
    private static let add =
        #"\b(?:add|put|create|schedule|plan|book|block|set up|make|ajoute|mets|met|cree|planifie|programme|bloque|prevois|cale|note|pose|reserve)\b"#
    private static let other =
        #"\b(?:each|chacune?|timer|minuteur|alarm|alarme|playlist|(?:two|three|deux|trois) (?:meetings|calls|events|reunions|appels))\b"#
    private static let lasts: NSRegularExpression = {
        func length(_ n: Int) -> String {
            let words = { (t: [String: Int]) in t.keys.sorted { ($0.count, $0) > ($1.count, $1) }.joined(separator: "|") }
            return "(?:(?<name\(n)>" + words(names) + #")|(?<minutes\#(n)>\d{1,3}|"# + words(numbers).replacingOccurrences(of: " ", with: "[- ]")
                + #")[ -]minutes?|(?<hours\#(n)>\d) (?:hours?|heures?))"#
        }
        let kind = "(?:reunion|rendez-vous|rdv|appel|point|creneau|seance|visite)"
        return try! NSRegularExpression(
            pattern: #"(?:\b(?:for|lasting|lasts?|pendant|duree(?: de| d')?|dure|durant|bloque|block|"# + kind + " de) |, |" + kind + " d')" + length(1)
                + #"(?![\w'])(?! (?:before|after|earlier|later|early|late|avant|apres|plus tot|plus tard|du|de l|cet?))"#
                + #"|\b"# + length(2) + #" (?:long|meeting|call|appointment|event|slot|session)\b"#)
    }()

    private static func plain(_ request: String) -> String {
        request.components(separatedBy: "\n(Before this")[0].lowercased().replacingOccurrences(of: "’", with: "'")
            .folding(options: .diacriticInsensitive, locale: nil)
    }
    private static func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
}
