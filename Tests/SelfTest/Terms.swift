import Foundation
@testable import DiveKit

func termsChecks() {
    let now = Date()
    check(!Terms.covers(nil) && !Terms.covers([:]), "nothing is accepted by default")
    check(Terms.covers(Terms.consent(at: now)) && Terms.consent(at: now)["date"] as? Date == now, "the record names the version and the date")
    check(!Terms.covers(["version": "older", "date": now]) && !Terms.covers(["version": Terms.version]), "new terms, or a record without a date, ask again")
    let older: [String: Any] = ["version": "older", "date": now]
    let both = Terms.consent(at: now, after: older)
    check(
        Terms.covers(both) && Terms.covers(both, version: "older") && !Terms.covers(both, version: "newer"),
        "terms accepted before stay accepted, new ones ask")
    check(Terms.covers(Terms.consent(at: now, after: both), version: "older"), "accepting again forgets none")
    legalTextChecks()
}

/// The documents as they ship: whole, without drafting notes, and dated as the version says.
private func legalTextChecks() {
    // scripts/test.sh compiles with relative paths, from the root of the repository.
    let tests = URL(fileURLWithPath: #filePath).absoluteURL.deletingLastPathComponent().deletingLastPathComponent()
    let folder = tests.deletingLastPathComponent().appendingPathComponent("Resources/Legal")
    let written = DateFormatter(), day = DateFormatter()
    for (format, pattern) in [(written, "MMMM d, yyyy"), (day, "yyyy-MM-dd")] {
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = pattern
    }
    for (document, name) in [(Terms.Document.terms, "terms"), (.privacy, "privacy")] {
        guard let text = document.text(in: folder) else {
            check(false, "\(document.rawValue) is in Resources/Legal")
            continue
        }
        let blocks = LegalText.blocks(text)
        if case .title(_, level: 1)? = blocks.first {} else { check(false, "\(name) starts with its title") }
        let notes = text.range(of: #"\[(FLAG|TODO|TBD|link)\b|\\\[|</?\w+>"#, options: [.regularExpression, .caseInsensitive])
        check(notes == nil, "\(name) has no drafting note: \(notes.map { String(text[$0]) } ?? "")")
        let date = text.range(of: #"(?<=last updated:? )\w+ \d{1,2}, \d{4}"#, options: [.regularExpression, .caseInsensitive])
            .flatMap { written.date(from: String(text[$0])) }.map(day.string(from:))
        check(date.map { Terms.version.contains("\(name) \($0)") } == true, "the version names the date of \(name): \(date ?? "none")")
    }
    check(
        LegalText.blocks("# A\n\n## 1. B\nOne **two**.\n- c\n2. d\n\n| E | F |\n| --- | --- |\n| g | h, i |\n")
            == [
                .title("A", level: 1), .title("1. B", level: 2), .paragraph("One **two**."), .item("c", marker: "•"), .item("d", marker: "2."),
                .table([["E", "F"], ["g", "h, i"]]),
            ], "titles, words, lists and tables are told apart")
    check(
        URL(string: "privacy-policy.md").flatMap(Terms.Document.init(link:)) == .privacy
            && URL(string: "https://hcompany.ai/privacy-policy.md").flatMap(Terms.Document.init(link:)) == nil,
        "a link to the other document stays in Hover, a web address does not")
}
