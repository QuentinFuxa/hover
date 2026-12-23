import Foundation

/// The hours of a request on the 24-hour clock: on a page that lists 19:00, 19:30… 21:30, Holo took "nine pm" for 19:00.
enum SaidHours {
    /// Nil when every hour is a plain one of the morning, or noon.
    static func hint(_ request: String) -> String? {
        var seen: Set<String> = []
        let said = hours(request).filter { ($0.minutes.last! >= 720 || $0.relative) && seen.insert($0.words.lowercased()).inserted }.map {
            "“\($0.words)” is " + $0.minutes.map(both).joined(separator: " or ") + ($0.minutes.count > 1 ? ", whichever fits" : "")
        }
        return said.isEmpty ? nil : "Hours: " + said.joined(separator: "; ") + "."
    }

    /// The user's words, and the minutes since midnight: two when "half past eight" can be the morning or the evening.
    struct Hour: Equatable {
        let words: String
        let minutes: [Int]
        /// "Half past", "moins le quart".
        let relative: Bool
    }

    static func hours(_ request: String) -> [Hour] {
        let words = request.components(separatedBy: "\n(Before this")[0].precomposedStringWithCanonicalMapping
        let plain = words.lowercased().replacingOccurrences(of: "’", with: "'").folding(options: .diacriticInsensitive, locale: nil)
        // The words are quoted as they were said.
        let quoted = plain.utf16.count == words.utf16.count ? words : plain
        return matches(english, plain).compactMap { inEnglish($0, quoted) } + matches(french, plain).compactMap { inFrench($0, quoted) }
    }

    private static func both(_ minutes: Int) -> String {
        let (h, m) = (minutes / 60 % 24, String(format: "%02d", minutes % 60))
        return "\(h):\(m) " + (h >= 12 ? "(\((h + 11) % 12 + 1):\(m) pm)" : "(in the morning)")
    }

    private static func inEnglish(_ m: Match, _ quoted: String) -> Hour? {
        let past = m["rel"].map { $0.hasPrefix("half") ? 30 : $0.hasSuffix("past") ? 15 : -15 }
        guard let h = number(m["h1"] ?? m["h2"], ones) ?? (past == nil ? nil : 12), 1...12 ~= h else { return nil }
        let minute = past ?? number(m["m2"] ?? m["w2"], minutes) ?? 0
        guard minute < 60 else { return nil }
        // A quarter to twelve is before noon, or before midnight.
        let late = h == 12 && minute < 0, first = h % 12 * 60 + minute + (late ? 720 : 0)
        var morning: Bool? = (m["p1"] ?? m["p2"]).map {
            $0.hasPrefix("at") ? h < 5 || h == 12 && !late : $0.hasPrefix("a") || $0.contains("morning")
        }
        if m["h1"] == "noon" { morning = late }
        if m["h1"] == "midnight" { morning = !late }
        if morning == nil, h == 12 && minute > 0 || h == 1 && minute < 0 { morning = false }
        return Hour(
            words: m.words(quoted), minutes: morning.map { [$0 ? first : first + 720] } ?? [first, first + 720], relative: past != nil)
    }

    private static func inFrench(_ m: Match, _ quoted: String) -> Hour? {
        let past = (m["r1"] ?? m["r2"]).map { $0.contains("demi") ? 30 : $0.hasSuffix("et quart") ? 15 : -15 }
        if let noon = m["noon"] {
            guard let past else { return nil }
            return Hour(words: m.words(quoted), minutes: [(noon == "midi" ? 720 : past < 0 ? 1440 : 0) + past], relative: true)
        }
        guard let h = number(m["h1"], heures), h < 24 else { return nil }
        let minute = (number(m["m1"], quarts) ?? 0) + (past ?? 0), half = m["p1"] ?? "", before = m.before(14)
        guard minute < 60, !half.isEmpty || !has(before, #"(?:pendant|dans|dure[er]?|durant|il y a) (?:environ )?$"#) else { return nil }
        var value = [h * 60 + minute]
        if half.isEmpty, h <= 12 {
            // "Deux heures et demie" can be a length, and "9 h 30" is the morning.
            guard let past, has(before, #"(?:\b(?:a|vers|des|pour|avant|apres|jusqu.a)|a partir de|,|d.accord|plutot) $"#) else { return nil }
            value = h == 12 || h == 1 && past < 0 ? [720 + (h == 1 ? 60 : 0) + minute] : [h * 60 + minute, (h + 12) * 60 + minute]
        } else if h <= 12, !half.isEmpty, !half.contains("matin") {
            value = [(h % 12 + 12) * 60 + minute]
        }
        return Hour(words: m.words(quoted), minutes: value, relative: past != nil)
    }

    private static let ones = table("one two three four five six seven eight nine ten eleven twelve")
    private static let heures = table(
        "une deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze seize dix-sept dix-huit dix-neuf vingt vingt-et-une vingt-deux vingt-trois"
    ).merging(["un": 1, "vingt et un": 21]) { a, _ in a }
    private static let minutes = [
        "o five": 5, "ten": 10, "fifteen": 15, "twenty": 20, "twenty five": 25, "thirty": 30, "thirty five": 35, "forty": 40, "forty five": 45,
        "fifty": 50, "fifty five": 55,
    ]
    private static let quarts = [
        "cinq": 5, "dix": 10, "quinze": 15, "vingt": 20, "vingt cinq": 25, "trente": 30, "trente cinq": 35, "quarante": 40, "quarante cinq": 45,
        "cinquante": 50, "cinquante cinq": 55,
    ]

    private static func table(_ words: String) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: words.split(separator: " ").enumerated().map { ($1.replacingOccurrences(of: "-", with: " "), $0 + 1) })
    }
    private static func number(_ word: String?, _ table: [String: Int]) -> Int? {
        word.flatMap { Int($0) ?? table[$0.replacingOccurrences(of: "-", with: " ")] }
    }
    private static func any(_ table: [String: Int]) -> String {
        #"(?:\d{1,2}|"# + table.keys.sorted { ($0.count, $0) > ($1.count, $1) }.map { $0.replacingOccurrences(of: " ", with: "[- ]") }.joined(separator: "|")
            + ")"
    }

    private static let english: NSRegularExpression = {
        let half = #"(?:am|pm|a\.m\.?|p\.m\.?|in the (?:morning|afternoon|evening)|at night|tonight|this (?:morning|afternoon|evening))"#
        return pattern(
            #"\b(?<rel>half past|(?:a )?quarter past|(?:a )?quarter to) (?<h1>"# + any(ones) + "|noon|midnight)(?: (?<p1>" + half + #"))?(?![\w:])"#
                + #"|\b(?<h2>"# + any(ones) + #")(?:[:. ](?<m2>\d\d)|[ -](?<w2>"# + any(minutes) + "))?(?: o.?clock)? ?(?<p2>" + half + #")(?!\w)"#)
    }()
    private static let french = pattern(
        #"\b(?<h1>"# + any(heures) + #") ?(?:h(?=\d)|h\b|heures?\b)(?: ?(?<m1>\d\d|"# + any(quarts) + #")\b(?! (?:minutes|personnes|euros)))?"#
            + #"(?<r1> et demie?| et quart| moins le quart)?(?: (?<p1>du (?:matin|soir)|de l.apres.midi|ce (?:soir|matin)|cet apres.midi))?"#
            + #"|\b(?<noon>midi|minuit)\b(?<r2> et demie?| et quart| moins le quart)?"#)

    private static func pattern(_ s: String) -> NSRegularExpression { try! NSRegularExpression(pattern: s) }
    private static func has(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

    private struct Match {
        let text: NSString
        let found: NSTextCheckingResult
        subscript(name: String) -> String? {
            let range = found.numberOfRanges > 1 ? found.range(withName: name) : NSRange(location: NSNotFound, length: 0)
            return range.location == NSNotFound ? nil : text.substring(with: range)
        }
        func words(_ quoted: String) -> String { (quoted as NSString).substring(with: found.range).trimmingCharacters(in: .whitespaces) }
        func before(_ count: Int) -> String {
            let start = max(0, found.range.location - count)
            return text.substring(with: NSRange(location: start, length: found.range.location - start))
        }
    }
    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> [Match] {
        pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { Match(text: text as NSString, found: $0) }
    }
}
