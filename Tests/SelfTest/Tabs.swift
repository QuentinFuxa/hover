import Foundation
@testable import DiveKit

/// Which open tab an address goes to.
func tabChecks() {
    typealias Place = BrowserTabs.Place
    func place(_ s: String) -> Place { Place(s)! }
    check(place("https://www.Example.com/") == place("example.com") && place("example.com").isHome, "the same address")
    check(Place("three words here") == nil, "not an address")
    for (open, wanted, yes) in [
        ("https://calendar.google.com/calendar/u/0/r/week", "https://calendar.google.com", true), ("https://shop.test/cart", "shop.test", true),
        ("https://www.travel.fr/s/lyon", "travel.com", true), ("https://shop.test/cart", "shop.test/orders", false),
        ("https://shop.test/orders", "https://www.shop.test/orders/", true), ("https://www.google.com/search?q=a", "google.com", false),
        ("https://www.google.com/", "google.com", true), ("https://mail.google.com/mail", "https://calendar.google.com", false),
        ("https://ab.com", "ab.org", false), ("https://shop.test/p?id=1", "https://shop.test/p?id=2", false),
        ("https://calendar.google.com/calendar/u/0/r/week/2026/12/21", "https://calendar.google.com/calendar/u/0/r", true),
        ("https://calendar.google.com/calendar/u/0/r", "https://calendar.google.com/calendar/u/0/r/day/2026/12/24", false),
        ("https://calendar.google.com/calendar/u/0/r/week", "https://agenda.google.com", true),
        ("https://mail.google.com/mail/u/0/#inbox/abc", "https://mail.google.com/mail/u/0/", true),
        ("https://mail.google.com/mail/u/0/#inbox", "gmail.com", true),
        ("https://mail.google.com/mail/u/0/#inbox", "https://mail.google.com/mail/u/0/#search/lease", false),
        ("https://docs.google.com/document/d/x/edit", "https://docs.google.com/document/u/0/", false),
    ] { check(BrowserTabs.serves(place(open), place(wanted)) == yes, "\(open) \(yes ? "serves" : "does not serve") \(wanted)") }
    for new in [
        "docs.new", "https://docs.google.com/document/create", "https://mail.google.com/mail/?view=cm&compose=new",
        "https://calendar.google.com/calendar/render?action=TEMPLATE",
    ] {
        check(BrowserTabs.makesNew(place(new)), "\(new) makes something new")
    }
    check(!BrowserTabs.makesNew(place("https://news.test/")) && !BrowserTabs.makesNew(place("https://shop.test/newest")), "news is not new")
    check(
        BrowserTabs.looksLike("Acme – Calendar - Week of 8 March", "calendar.google.com")
            && BrowserTabs.looksLike("Google Agenda - Semaine du 8 mars", "calendar.google.com")
            && BrowserTabs.looksLike("Inbox (3) - someone@example.com - Gmail", "mail.google.com")
            && BrowserTabs.looksLike("Holiday rentals | Airbnb", "airbnb.com"), "titles of known sites")
    check(!BrowserTabs.looksLike("Inbox (3) - Gmail", "calendar.google.com") && !BrowserTabs.looksLike("How to pack", "airbnb.com"), "other titles")
    let week = "Acme – Calendar - Week of 8 March", calendar = place("https://calendar.google.com")
    let tabs: [(title: String, known: Place?, hidden: Bool)] = [
        ("Weather", nil, false), (week, nil, false), ("Cart", place("https://shop.test/cart"), false),
        ("Calendar tips – a blog", place("https://blog.test/tips"), false),
    ]
    check(BrowserTabs.candidates(tabs, for: calendar) == [1], "by its title, not the blog known to be another site")
    check(
        BrowserTabs.candidates(tabs, for: place("shop.test")) == [2] && BrowserTabs.candidates(tabs, for: place("shop.test/help")).isEmpty,
        "another page of the site opens as before")
    check(
        BrowserTabs.candidates(tabs, for: place("weather.test/paris")).isEmpty && BrowserTabs.candidates(tabs, for: place("docs.new")).isEmpty,
        "never by title alone for a page, never for something new")
    // Never a private window, nor a page hidden from Holo.
    check(BrowserTabs.candidates([(week, nil, true), (week, calendar, true), (week, nil, false)], for: calendar) == [2], "the calendar of an ordinary window")
    check(BrowserTabs.candidates([(week, nil, true), (week, calendar, true)], for: calendar).isEmpty, "a new tab when only a private window has it")
    let sites = ["bank.test", "pass.vault.test", "chaser.com"]
    check(
        BrowserTabs.candidates([("Bank", nil, false), ("Bank", place("https://bank.test/"), false)], for: place("bank.test"), hiding: sites).isEmpty,
        "a hidden site stays where it is")
    check(
        BrowserTabs.candidates([("Vault Pass", nil, false), ("News", place("https://vault.test/news"), false)], for: place("vault.test"), hiding: sites) == [1],
        "not a tab titled like a hidden site")
    check(
        BrowserTabs.candidates([("Home", place("https://chaser.com/"), false)], for: place("chaser.fr"), hiding: sites).isEmpty,
        "nor a hidden site under another country")
    for (request, new) in [
        ("Open Gmail in a new tab.", true), ("Open a second tab with my calendar", true), ("Ouvre Gmail dans un nouvel onglet", true),
        ("ouvre un deuxième onglet avec mon agenda", true), ("Open my calendar, it's in another tab", false), ("What's new in my mail?", false),
        ("Va sur l'onglet avec le nouveau budget", false),
    ] { check(BrowserTabs.asksForNew(request) == new, "\(request) \(new ? "wants" : "does not want") a new tab") }
    for (address, blank) in [
        ("chrome://new-tab-page/", true), ("chrome://newtab/", true), ("about:blank", true), ("https://shop.test/newtab", false), ("chrome://history/", false),
    ] { check(BrowserTabs.isBlank(URL(string: address)!) == blank, "\(address) \(blank ? "is" : "is not") a blank tab") }
}
