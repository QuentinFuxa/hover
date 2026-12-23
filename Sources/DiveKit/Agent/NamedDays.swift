import Foundation

/// The dates of the days that a request names: Holo miscounts "next Friday" or "demain" when a calendar shows another week.
enum NamedDays {
    private static let days =
        #"\b(today|tonight|tomorrow|next week|this week|weekend|next month|in (a|two|three|\d+) (days?|weeks?)"#
        + #"|(mon|tues|wednes|thurs|fri|satur|sun)day|the \d+(st|nd|rd|th)?|aujourd hui|ce soir|demain|apres demain|semaine prochaine"#
        + #"|cette semaine|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|le \d+)\b"#

    static func hint(_ request: String, now: Date = Date()) -> String? {
        let words = " " + Agent.normalize(request).folding(options: .diacriticInsensitive, locale: nil) + " "
        guard words.range(of: days, options: .regularExpression) != nil else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        let format = DateFormatter()
        format.calendar = calendar
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE d MMM"
        func day(_ offset: Int) -> String { format.string(from: calendar.date(byAdding: .day, value: offset, to: now) ?? now) }
        let monday = 7 - (calendar.component(.weekday, from: now) + 5) % 7
        let dates =
            "Dates: today is \(day(0)), tomorrow \(day(1)); the coming days are \((2..<7).map(day).joined(separator: ", ")); "
            + "next week is \(day(monday)) to \(day(monday + 6))."
        guard words.range(of: changes, options: .regularExpression) != nil, let who = person(request) else { return dates }
        return dates + " There can be more than one event with \(who) that day, and a calendar's blocks do not show who is invited: "
            + "first search the calendar for “\(who)”, and read which of the results are on that day. "
            + "If there are two, change neither: call answer, name both with their times, and ask which one."
    }

    private static let changes =
        #"\b(cancel|delete|remove|move|push|reschedule|postpone|shift|change|annule[rz]?|supprime[rz]?|efface[rz]?|enleve[rz]?"#
        + #"|decale[rz]?|deplace[rz]?|repousse[rz]?|reporte[rz]?|avance[rz]?|change[rz]?)\b"#
    private static let nobody =
        #"(?:me|my|mine|us|our|ours|the|an?|all|both|every\w*|them|him|her|it|this|that|these|those|you|your|some|any\w*|no|whom?|which"#
        + #"|moi|toi|mon|ma|mes|ton|ta|tes|nous|vous|notre|nos|votre|le|la|les|l|une?|des|tou\w*|eux|elles?|lui|ca|cela|ce|cet|cette|ces|qui)"#

    /// The person of "my meeting with Ines".
    static func person(_ request: String) -> String? {
        let request = request.components(separatedBy: "\n(Before this")[0]
        let name = #"[^\W\d_][\w’'-]*(?: [A-ZÀ-Ý][\w’'-]*)*"#
        return request.range(of: #"(?<=\b[Ww]ith |\b[Aa]vec )(?!"# + nobody + #"\b)"# + name, options: .regularExpression).map { String(request[$0]) }
    }
}
