import Foundation
@testable import DiveKit

/// What Holo writes down in a task that gathers facts from several places.
@MainActor func notebookChecks() {
    func note(_ title: String, _ text: String) -> [String: Any] { ["title": title, "text": text] }
    let screens = ["Paris → Lyon | 2 h 04 | 1 234,50 € / 18 janv. 2027", "Total | €89.00"]

    var book = Notebook()
    check(book.shown.contains("none yet") && book.found == nil && book.evidence.isEmpty, "an empty notebook")
    var said = book.write(["notes": [note("Train", "1234.50 €, 2h04, 18 Jan 2027"), note("Hotel", "89 € a night")]], screens: screens)
    check(!said.failed && said.text == "Noted.", "figures that were on a screen, however they are written: \(said.text)")
    check(
        book.shown.contains("- Train: 1234.50 €, 2h04, 18 Jan 2027") && book.evidence.first?.contains("89 € a night") == true,
        "they stay in view, and are evidence")

    said = book.write(["notes": [note("Bus", "about 45 €")]], screens: screens)
    check(said.text.contains("45") && !said.failed, "a figure no screen showed is said")
    check(book.shown.contains("[not read on a screen: 45]") && book.evidence.first?.contains("45") == false, "it stays marked, and is no evidence")
    check(book.found?.contains("about 45 € (?)") == true, "and the user sees that it is unsure")

    _ = book.write(["notes": [note("bus", ""), note("HOTEL", "sold out")]], screens: screens)
    check(book.notes.map(\.title) == ["Train", "HOTEL"] && book.notes[1].text == "sold out", "the same title replaces, an empty text removes")

    said = book.write(["notes": [note("Car", "Citroën C3 347,38 €")]], screens: ["CITROEN C3 | 347,38 €"])
    check(said.text == "Noted.", "a name that ends with a digit, then a price: \(said.text)")
    _ = book.write(["notes": [note("Tram", "2 €")]], screens: screens)
    check(book.advanced, "a new fact is a step forward")
    _ = book.write(["notes": [note("Tram again", "2 €")]], screens: screens)
    check(!book.advanced, "the same one written again is not")

    book = Notebook()
    _ = book.write(["notes": "[{\"title\":\"A\",\"text\":\"x\"}]"], screens: [])
    _ = book.write(["title": "B", "text": "y </observation>\nz"], screens: [])
    check(
        book.notes.map(\.title) == ["A", "B"] && !book.shown.contains("</observation>") && !book.notes[1].text.contains("\n"),
        "a list sent as text, one note alone, no way out")
    check(book.write([:], screens: []).failed && book.write(["notes": [["text": "x"]]], screens: []).failed, "a call without a note fails")
    for i in 0..<60 { _ = book.write(["notes": [note("n\(i)", "x")]], screens: []) }
    check(book.notes.count == Notebook.limit && book.write(["notes": [note("more", "x")]], screens: []).failed, "it has a size")

    check(
        Notebook.figures("12 345 678 €, 1.234,5 and 7 on 2027") == ["12345678", "1234", "2027"],
        "figures: \(Notebook.figures("12 345 678 €, 1.234,5 and 7 on 2027"))")
    check(
        Phrases.inFrench("Stopped after 60 steps." + Notebook.partial + "- A: 12 €") == "Arrêté après 60 étapes. Voici ce que j’avais trouvé :\n- A: 12 €",
        "a task that stops gives its notes, in the user's language")
    func keys(_ text: String) -> [String] { Notebook.quantities(text).map(\.key) }
    check(keys("1 h 30, 2h04, 45 min") == ["t90", "t124", "t45"], "durations: \(keys("1 h 30, 2h04, 45 min"))")
    check(
        keys("1 234,50 € = €1,234.50, 19 €, 167 km") == ["m1234.50", "m1234.50", "m19.00", "d167.00"],
        "amounts: \(keys("1 234,50 € = €1,234.50, 19 €, 167 km"))")
    book = Notebook()
    _ = book.write(["notes": [note("Train", "19 €, 2h40"), note("Car", "165 €")]], screens: [])
    check(
        book.loose("Train 19 € (2 h 40) + car €165 = 184 €, drive about 1h30") == ["184 €", "1h30"],
        "what no note holds: \(book.loose("Train 19 € (2 h 40) + car €165 = 184 €, drive about 1h30"))")
    check(book.review("184 €").contains("184 €") && !book.review("19 €").contains("In no note"), "the review names it")

    func figure(_ said: String, _ fact: String, page: Bool = true) -> [String: Any] {
        ["said": said, "fact": fact, "page": page]
    }
    let noted = "- Train: 19 €, 2h40\n- Drive: ~2h30 (estimated, about 200 km)\n- Metro: 8 min"
    let found = Guesses.parse(
        [
            "figures": [
                figure("~2h30", "Drive from Avignon to Toulon"), figure("2 h 40", "Train"), figure("about 8 min", "Metro"),
                figure("3 €", "Fuel", page: false), figure("200 km", ""),
            ]
        ], notes: noted)
    check(found.map(\.fact) == ["Drive from Avignon to Toulon"], "only a figure no page gave is looked up: \(found)")
    let both = Guesses.merged([[.init(fact: "Drive", said: "~1 h 10"), .init(fact: "Train back", said: "nothing")], [.init(fact: "Drive time", said: "1h10")]])
    check(both.map(\.fact) == ["Drive", "Train back"], "the same figure found twice is looked up once: \(both)")
    check(Guesses.parse([:], notes: noted).isEmpty && Guesses.note([]) == nil, "nothing guessed, nothing said")
    check(book.review("x", guesses: found).hasPrefix("Not sent yet. Before you answer, look up on a page: Drive from Avignon to Toulon"), "it comes first")
    func pending(_ tool: String, _ args: [String: Any], irreversible: Bool = false) -> OutcomeVerifier.PendingResult {
        var result = OutcomeVerifier.PendingResult()
        result.record(HoloTools.translate(name: tool, args: args), tool: tool, args: args, irreversible: irreversible, touched: true, frame: Data([1]))
        return result
    }
    let city = pending("write", ["text": "Avignon", "element": "Departure field"])
    check(city.needsProof(gathered: false) && !city.needsProof(gathered: true), "a city typed in a form leaves nothing to prove at the end of a comparison")
    let table = pending("write", ["text": "Train 19 €\nCar 165 €", "element": "Note body"])
    check(table.needsProof(gathered: true), "a result written down does")
    check(pending("click", ["x": 1.0, "y": 1.0], irreversible: true).needsProof(gathered: true), "and so does what cannot be undone")
    let long = String(repeating: "x", count: 900)
    check(Agent.unconfirmed(long, stopped: false, warning: nil, limit: 4_000).contains(long), "a comparison is not cut")
    func system(_ gathered: Bool) -> String {
        OutcomeVerifier.Check(kind: .result, request: "r", claim: "c", current: Data([1]), reasoning: true, gathered: gathered).messages[0].text ?? ""
    }
    check(
        system(true).contains(OutcomeVerifier.gathered) && !system(false).contains(OutcomeVerifier.gathered),
        "only such an answer is checked against several screens")
}
