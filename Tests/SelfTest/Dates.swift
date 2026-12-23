import Foundation

@testable import DiveKit

// The browser's own date and time fields: what each part is, and which digits go in it. Nothing is read from the screen.
func dateFieldChecks() {
    typealias Part = DateField.Part
    let us = [Part(name: "Month", low: 1, high: 12), Part(name: "Day", low: 1, high: 31), Part(name: "Year", low: 1, high: 275_760)]
    let fr = [Part(name: "Jour", low: 1, high: 31), Part(name: "Mois", low: 1, high: 12), Part(name: "Année", low: 1, high: 275_760)]
    let clock12 = [Part(name: "Hours", low: 1, high: 12), Part(name: "Minutes", low: 0, high: 59), Part(name: "AM/PM", low: 1, high: 2)]
    let clock24 = [Part(name: "Heures", low: 0, high: 23), Part(name: "Minutes", low: 0, high: 59)]
    func bare(_ parts: [Part]) -> [Part] { parts.map { Part(name: "", low: $0.low, high: $0.high) } }

    for (parts, kinds) in [
        (us, [.month, .day, .year]), (fr, [.day, .month, .year]), (clock12, [.hour12, .minute, .half]), (clock24, [.hour, .minute]),
        (us + clock12, [.month, .day, .year, .hour12, .minute, .half]), (fr + clock24, [.day, .month, .year, .hour, .minute]),
    ] as [([Part], [DateField.Kind])] {
        let named = DateField.kinds(parts) == kinds, ranged = DateField.kinds(bare(parts)) == kinds
        check(named && ranged, "the parts of a date field, by name and by range: \(kinds.map(\.rawValue))")
    }
    check(DateField.kinds([Part(name: "Adults", low: 1, high: 9), Part(name: "Children", low: 0, high: 9)]) == nil, "two counters are not a date")
    check(DateField.kinds([Part(name: "", low: 1, high: 12), Part(name: "", low: 1, high: 31)]) == nil, "a month and a day alone are not a whole date field")

    func set(_ text: String, _ parts: [Part], at: Int? = 0) -> [Int]? {
        guard let kinds = DateField.kinds(parts), case .set(let n) = DateField.plan(text, parts: parts, kinds: kinds, at: at)
        else { return nil }
        return parts.indices.map { n[$0] ?? -1 }
    }
    for text in [
        "2026-12-24", "24/12/2026", "12/24/2026", "24122026", "12242026", "20261224", "24/12/26", "24 décembre 2026", "December 24, 2026",
        "Thursday 24 Dec 2026",
    ] {
        check(set(text, us) == [12, 24, 2026] && set(text, fr) == [24, 12, 2026], "“\(text)” is typed in the order of the field")
    }
    check(set("03/05/2027", us) == [3, 5, 2027] && set("03/05/2027", fr) == [3, 5, 2027], "a date that could be read both ways follows the field")
    check(set("jeudi 1er mars 2027", fr) == [1, 3, 2027], "the first of a month")
    check(set("24", fr) == [24, -1, -1] && set("2027", fr, at: 2) == [-1, -1, 2027], "one part alone, where the focus is")
    for text in ["tomorrow", "24 December", "30/02/2027", "2026-13-01", "2026-12-24 14:30", "24 December 2026, room 12", "", "1026"] {
        check(set(text, us) == nil && set(text, fr) == nil, "“\(text)” is not typed in a date field")
    }

    for (text, us, fr) in [
        ("14:30", [2, 30, 2], [14, 30]), ("2:30 PM", [2, 30, 2], [14, 30]), ("2:30 p.m.", [2, 30, 2], [14, 30]), ("02:30", [2, 30, 1], [2, 30]),
        ("14h30", [2, 30, 2], [14, 30]), ("9h", [9, 0, 1], [9, 0]), ("9 am", [9, 0, 1], [9, 0]), ("12 am", [12, 0, 1], [0, 0]),
        ("12:15 pm", [12, 15, 2], [12, 15]),
        ("1430", [2, 30, 2], [14, 30]), ("0905", [9, 5, 1], [9, 5]), ("0930AM", [9, 30, 1], [9, 30]), ("2:30", nil, [2, 30]), ("at 2:30", nil, [2, 30]),
        ("PM", [-1, -1, 2], nil), ("25:00", nil, nil), ("noon", nil, nil),
    ] as [(String, [Int]?, [Int]?)] {
        check(set(text, clock12) == us && set(text, clock24) == fr, "“\(text)” in a time field")
    }
    for text in ["2026-12-24T14:30", "24/12/2026 14:30", "December 24, 2026 at 2:30 PM", "le 24 décembre 2026 à 14h30", "12/24/2026, 02:30 PM"] {
        let both = set(text, us + clock12) == [12, 24, 2026, 2, 30, 2] && set(text, fr + clock24) == [24, 12, 2026, 14, 30]
        check(both, "“\(text)” in a date and time field")
    }
    check(set("122420260230PM", us + clock12) == [12, 24, 2026, 2, 30, 2], "digits alone, as on a keyboard")
    check(set("241220261430", fr + clock24) == [24, 12, 2026, 14, 30], "digits alone, in the French order")
    check(set("December 24, 2026 at 2:30", us + clock12) == nil, "half past two, morning or afternoon: asked")
    check(set("12/24/2026", us + clock12) == [12, 24, 2026, -1, -1, -1], "the date first, the time later")

    let small = [Part(name: "Month", low: 1, high: 12), Part(name: "Day", low: 1, high: 31), Part(name: "Year", low: 2026, high: 2027)]
    check(set("2030-01-01", small) == nil, "a year the field does not take")
    check(DateField.keys(.day, 3) == ["0", "3"] && DateField.keys(.half, 2) == ["p"], "whole parts are typed, zeros included")
    check(DateField.keys(.year, 2026) == ["2", "0", "2", "6"], "a year has four digits")
    check(
        DateField.receipt([24, 12, 2026, 0, 0], kinds: [.day, .month, .year, .hour, .minute], typed: [0, 1, 2])
            == "The field has day 24, month 12, year 2026. Still to fill: hour, minute.", "the report says what is there and what is missing")
    check(DateField.receipt([0, 0], kinds: [.hour, .minute], typed: [0, 1]) == "The field has hour 0, minute 0.", "midnight is a time")
}
