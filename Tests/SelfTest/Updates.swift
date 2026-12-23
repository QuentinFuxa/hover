import Foundation
@testable import DiveKit

/// The notice of a newer Hover, with GitHub's answers made up here.
@MainActor func updateChecks() async {
    versionChecks()
    releaseChecks()
    let day: TimeInterval = 86_400, now = Date()
    check(UpdateCheck.isDue(last: nil, now: now), "the first check is due at once")
    check(
        !UpdateCheck.isDue(last: now, now: now + day - 1) && UpdateCheck.isDue(last: now, now: now + day) && UpdateCheck.isDue(last: now, now: now - 2 * day),
        "then one a day, also after the clock was set back")
    let request = UpdateCheck.request
    check(
        request.url?.absoluteString == "https://api.github.com/repos/hcompai/hover/releases/latest" && request.httpMethod == "GET"
            && request.httpBody == nil
            && request.allHTTPHeaderFields
                == ["User-Agent": "Hover-update-check", "Accept-Language": "en", "Accept": "application/vnd.github+json"],
        "the request says nothing about the user or the Mac: \(request.allHTTPHeaderFields ?? [:])")
    await updateFlowChecks()
}

private func versionChecks() {
    func numbers(_ text: String) -> [Int]? { UpdateCheck.Version(text)?.numbers }
    for text in ["0.1.5", "v0.1.5", "0.1.5 (3a9a668b)", "0.1.5 (3a9a668b-dirty)", "0.1.5 (unknown)", "v0.1.5-preview", "0.1.5+2"] {
        check(numbers(text) == [0, 1, 5], "\(text) is 0.1.5")
    }
    for text in ["", "v", "0.1", "0.1.5.2", "0.1.x", "0.1.5rc1", "hover-0.1.5", "-1.0.0", "vv1.0.0", "1.0.99999999999999999999", "nightly"] {
        check(numbers(text) == nil, "“\(text)” is not a version")
    }
    let ordered = ["0.1.5", "0.1.9", "0.1.10", "0.2.0", "0.10.0", "1.0.0"].compactMap(UpdateCheck.Version.init)
    check(ordered.count == 6 && zip(ordered, ordered.dropFirst()).allSatisfy(<), "versions are compared as numbers")
}

private let pages = "https://github.com/hcompai/hover/releases/tag/"

private func answer(_ tag: String, page: String? = nil, draft: Bool = false, prerelease: Bool = false) -> Data {
    let release: [String: Any] = ["tag_name": tag, "html_url": page ?? pages + tag, "draft": draft, "prerelease": prerelease, "assets": [], "body": "New"]
    return (try? JSONSerialization.data(withJSONObject: release)) ?? Data()
}

@MainActor private func releaseChecks() {
    func found(_ data: Data, by version: String = "0.1.5 (3a9a668b-dirty)") -> String? {
        UpdateCheck.Version(version).flatMap { UpdateCheck.newer(than: $0, in: data) }?.version
    }
    check(found(answer("v0.2.0")) == "0.2.0" && found(answer("v0.1.10"), by: "0.1.9 (abc)") == "0.1.10", "a newer release is found")
    check(found(answer("v0.2.0-preview")) == "0.2.0", "so is one with a word after its number")
    check(["v0.1.5", "v0.1.5-preview", "v0.1.4", "latest"].allSatisfy { found(answer($0)) == nil }, "the same, an older or an unreadable one is not")
    check(found(answer("v0.2.0", draft: true)) == nil && found(answer("v0.2.0", prerelease: true)) == nil, "drafts and pre-releases are ignored")
    for page in [
        "https://example.com/hcompai/hover/", "http://github.com/hcompai/hover/", "https://github.com/hcompai/hover-2/releases",
        "",
    ] {
        check(found(answer("v0.2.0", page: page)) == nil, "a page elsewhere is refused: \(page)")
    }
    for text in ["", "null", "[]", "<html>", #"{"message":"Not Found"}"#, #"{"tag_name":"v0.2.0"}"#] {
        check(found(Data(text.utf8)) == nil, "an unexpected answer is ignored: \(text)")
    }
}

/// From the request to the notice, with the user's own choices put back afterwards.
@MainActor private func updateFlowChecks() async {
    let (terms, on) = (Preferences.terms, Preferences.store.object(forKey: "checkForUpdates"))
    defer { Preferences.terms = terms; Preferences.store.set(on, forKey: "checkForUpdates") }
    Preferences.store.removeObject(forKey: "checkForUpdates")
    check(Preferences.checkForUpdates, "the check is on by default")

    var asked = 0, status: Int? = 200, changes = 0, tag = "v0.2.0"
    let updates = UpdateCheck(version: "0.1.5 (3a9a668b)") { _ in
        asked += 1
        guard let status else { throw URLError(.notConnectedToInternet) }
        return (answer(tag), status)
    }
    updates.onChange = { changes += 1 }
    let start = Date(), hour: TimeInterval = 3600

    Preferences.terms = nil
    await updates.run(at: start)
    check(asked == 0 && updates.update == nil, "nothing is sent before the terms are accepted")

    Preferences.terms = Terms.consent(at: start)
    await updates.run(at: start)
    check(asked == 1 && updates.update == .init(version: "0.2.0", page: URL(string: pages + "v0.2.0")!) && changes == 1, "then the newer version is told")
    await updates.run(at: start + 23 * hour)
    check(asked == 1, "not asked again the same day")
    status = nil
    await updates.run(at: start + 24 * hour)
    status = 403
    await updates.run(at: start + 48 * hour)
    check(asked == 3 && updates.update?.version == "0.2.0" && changes == 1, "asked each day; a failure changes nothing")
    let offline = UpdateCheck(version: "0.1.5") { _ in
        asked += 1
        guard asked > 4 else { throw URLError(.notConnectedToInternet) }
        return (answer("v0.2.0"), 200)
    }
    await offline.run(at: start)
    await offline.run(at: start + hour)
    await offline.run(at: start + 2 * hour)
    check(asked == 5 && offline.update?.version == "0.2.0", "opened without a connection, it asks again an hour later, then once a day")
    asked = 3
    status = 200
    tag = "v0.1.5"
    await updates.run(at: start + 72 * hour)
    check(asked == 4 && updates.update == nil && changes == 2, "a release that was withdrawn is no longer told")

    tag = "v0.2.0"
    await updates.run(at: start + 96 * hour)
    Preferences.checkForUpdates = false
    await updates.run(at: start + 97 * hour)
    await updates.run(at: start + 200 * hour)
    check(asked == 5 && updates.update == nil, "switched off, the notice goes and nothing is sent")
    Preferences.checkForUpdates = true
    await updates.run(at: start + 201 * hour)
    check(asked == 6 && updates.update != nil, "switched on again, it checks at once")

    let late = UpdateCheck(version: "0.1.5") { _ in
        Preferences.checkForUpdates = false
        return (answer("v0.2.0"), 200)
    }
    await late.run(at: start)
    check(late.update == nil, "an answer that comes after the switch is off is dropped")
    Preferences.checkForUpdates = true

    let unknown = UpdateCheck(version: nil) { _ in
        asked += 1
        return (answer("v0.2.0"), 200)
    }
    await unknown.run(at: start)
    check(asked == 6 && unknown.update == nil, "a build without a version does not ask")
}
