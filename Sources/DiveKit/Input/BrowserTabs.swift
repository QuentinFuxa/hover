import AppKit
import ApplicationServices

/// The tabs already open in the browser, so that "open my calendar" goes to the calendar that is open instead of
/// opening it again.
///
/// Accessibility gives the title of every tab, and the address of the page in front only. So a tab is chosen by what is
/// known of it, brought to the front, and its address is checked: if it is another site, the previous tab comes
/// back and a new one is opened. A tab of the user's is only brought to the front, never sent to another page.
/// Private windows and what is hidden from Holo stay where they are: it would work there without seeing.
enum BrowserTabs {
    /// A place on the web, as far as reuse goes: "https://www.Airbnb.com/" and "airbnb.com" are the same.
    struct Place: Equatable, Sendable {
        let host: String
        let path: String
        let query: String

        init?(_ address: String) {
            guard let url = Browser.url(address), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
            let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            // Other names of the same page.
            self.host = ["agenda.google.com": "calendar.google.com", "gmail.com": "mail.google.com"][bare] ?? bare
            let path = url.path
            self.path = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path.isEmpty ? "/" : path
            // In Gmail, what follows "#" is the page: a search, a message.
            let page = self.host == "mail.google.com" ? url.fragment.map { $0 == "inbox" ? "" : "#" + $0 } : nil
            query = (url.query ?? "") + (page ?? "")
        }
        /// The front page of a site. For Google Calendar and Gmail, whatever the account and the view:
        /// calendar.google.com/calendar/u/0/r/week, but not one of its days or events.
        var isHome: Bool {
            guard query.isEmpty else { return false }
            if path == "/" { return true }
            guard ["calendar.google.com", "mail.google.com"].contains(host) else { return false }
            let views: Set = ["calendar", "mail", "u", "b", "r", "day", "week", "month", "year", "agenda", "customday"]
            return path.split(separator: "/").allSatisfy { views.contains(String($0)) || $0.count == 1 && $0.first!.isNumber }
        }
    }

    /// Whether the page `open` already is what `wanted` asks for.
    static func serves(_ open: Place, _ wanted: Place) -> Bool {
        guard sameSite(open.host, wanted.host) else { return false }
        if open == wanted { return true }
        // The front page of a site: any page of it will do, but a page of results is not a fresh search.
        return wanted.isHome && !searchEngines.contains(wanted.host)
    }

    /// airbnb.com sends to airbnb.fr, google.com to google.fr: the same name under another country.
    static func sameSite(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = a.split(separator: "."), y = b.split(separator: ".")
        guard x.count == y.count, x.count >= 2, x.dropLast() == y.dropLast() else { return false }
        return x.count > 2 || x[0].count >= 4
    }
    static let searchEngines: Set<String> = ["google.com", "google.fr", "bing.com", "duckduckgo.com", "qwant.com", "ecosia.org"]

    /// Addresses that make something new each time: a blank document, an email to write.
    static func makesNew(_ place: Place) -> Bool {
        if place.host.hasSuffix(".new") { return true }
        let words = Set((place.path + "/" + place.query).lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted))
        return !words.isDisjoint(with: ["new", "compose", "create", "template", "draft", "eventedit", "mailto", "checkout"])
    }

    /// "Open Gmail in a new tab", "ouvre un deuxième onglet": the open one is not what is wanted. "Another tab" may be the open one.
    static func asksForNew(_ request: String) -> Bool {
        let t = request.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        return t.range(
            of: #"\b(new|second|separate|extra) (browser )?(tab|window)\b|\b(nouvel|nouvelle|deuxieme|second|seconde) (onglet|fenetre)\b"#,
            options: .regularExpression) != nil
    }

    /// A tab with nothing in it yet.
    static func isBlank(_ url: URL) -> Bool {
        let place = (url.host ?? "") + url.path
        return ["about:blank", "favorites://"].contains(url.absoluteString) || place.hasPrefix("newtab") || place.hasPrefix("new-tab-page")
    }

    /// Whether a tab's title looks like a page of this site. Only a reason to look: the address decides.
    static func looksLike(_ title: String, _ host: String) -> Bool {
        let words = title.lowercased().folding(options: .diacriticInsensitive, locale: nil).components(separatedBy: CharacterSet.alphanumerics.inverted).filter
        { !$0.isEmpty }
        let parts = host.split(separator: ".").map(String.init)
        if host.hasSuffix(".google.com"), let service = parts.first {
            let names = [
                "calendar": ["calendar", "agenda"], "mail": ["gmail", "mail"], "drive": ["drive"], "docs": ["docs"], "meet": ["meet"], "maps": ["maps"],
            ]
            return !(names[service] ?? [service]).allSatisfy { !words.contains($0) }
        }
        guard parts.count >= 2 else { return false }
        // "news.site.co.uk" → "site": the longest part is the name.
        let name = parts.dropLast().max { $0.count < $1.count } ?? parts[0]
        return name.count >= 3 && (words.contains(name) || words.joined().contains(name) && name.count >= 5)
    }

    /// The tabs worth a look for an address, best first: known to be there, then titled like it. Never one that is hidden,
    /// or that may be a page of a hidden site.
    static func candidates(
        _ tabs: [(title: String, known: Place?, hidden: Bool)], for wanted: Place, hiding sites: [String] = HiddenSites.list
    ) -> [Int] {
        guard !makesNew(wanted), !HiddenSites.hides(wanted.host, in: sites) else { return [] }
        let seen = tabs.indices.filter { !tabs[$0].hidden }
        let known = seen.filter { tabs[$0].known.map { serves($0, wanted) && !HiddenSites.hides($0.host, in: sites) } == true }
        // An unknown tab can only be told by its title: enough for a site's front page, not for one of its pages.
        guard wanted.isHome, !searchEngines.contains(wanted.host) else { return known }
        let titled = seen.filter { index in
            let title = tabs[index].title
            return tabs[index].known == nil && looksLike(title, wanted.host) && !sites.contains { looksLike(title, $0) }
        }
        return known + titled.prefix(2)
    }

    // MARK: Accessibility

    struct Tab {
        let ref: AXUIElement
        let title: String
        let selected: Bool
        let window: AXUIElement
        /// In a private window, or in one that Holo may not see.
        let hidden: Bool
    }

    /// The tabs of the browser's windows, the one in front first. The page itself is not walked.
    static func open(in pid: pid_t, budget: TimeInterval = 0.25) -> [Tab] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AXTarget.timeout)
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var windows: [AXUIElement] = AXTarget.attribute(app, kAXWindowsAttribute) ?? []
        if let front: AXUIElement = AXTarget.attribute(app, kAXFocusedWindowAttribute) { windows = [front] + windows.filter { !CFEqual($0, front) } }
        var tabs: [Tab] = []
        for window in windows {
            if let minimized: Bool = AXTarget.attribute(window, kAXMinimizedAttribute), minimized { continue }
            let hidden = HiddenWindows.hides(window) || HiddenWindows.isPrivate(title: AXTarget.attribute(window, kAXTitleAttribute) ?? "")
            var queue = [(window, 0)], seen = 0
            while !queue.isEmpty, seen < 400, ProcessInfo.processInfo.systemUptime < deadline {
                let (node, depth) = queue.removeFirst()
                seen += 1
                AXUIElementSetMessagingTimeout(node, AXTarget.timeout)
                let role: String = AXTarget.attribute(node, kAXRoleAttribute) ?? ""
                if role == "AXWebArea" { continue }
                let subrole: String = AXTarget.attribute(node, kAXSubroleAttribute) ?? ""
                if role == "AXRadioButton" || subrole == "AXTabButton" {
                    let title: String = AXTarget.attribute(node, kAXTitleAttribute) ?? AXTarget.attribute(node, kAXDescriptionAttribute) ?? ""
                    let on = (AXTarget.attribute(node, kAXValueAttribute) as NSNumber?)?.boolValue ?? false
                    if !title.isEmpty { tabs.append(Tab(ref: node, title: title, selected: on, window: window, hidden: hidden)) }
                    continue
                }
                if depth < 12, let children: [AXUIElement] = AXTarget.attribute(node, kAXChildrenAttribute) { queue += children.map { ($0, depth + 1) } }
            }
        }
        return tabs
    }

    /// The address of the page in front, from the page itself.
    static func address(in pid: pid_t) -> Place? {
        guard let url = page(in: pid), url.scheme?.hasPrefix("http") == true else { return nil }
        return Place(url.absoluteString)
    }

    static func page(in pid: pid_t) -> URL? { webArea(in: pid).flatMap { AXTarget.attribute($0, "AXURL") } }

    /// The page in front, without the browser's own bars.
    static func webArea(in pid: pid_t, budget: TimeInterval = 0.2) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, AXTarget.timeout)
        guard let window: AXUIElement = AXTarget.attribute(app, kAXFocusedWindowAttribute) else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var queue = [window], seen = 0
        while !queue.isEmpty, seen < 400, ProcessInfo.processInfo.systemUptime < deadline {
            let node = queue.removeFirst()
            seen += 1
            AXUIElementSetMessagingTimeout(node, AXTarget.timeout)
            let role: String = AXTarget.attribute(node, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" { return node }
            if role != "AXRadioButton", let children: [AXUIElement] = AXTarget.attribute(node, kAXChildrenAttribute) { queue += children }
        }
        return nil
    }
}

/// Goes to a tab that is already open. Remembers which address each tab showed; in memory only, never logged.
@MainActor final class TabFinder {
    private var known: [(tab: AXUIElement, place: BrowserTabs.Place)] = []

    /// Call when a page is in front: what this tab shows.
    func note(_ pid: pid_t) async {
        let seen = await Task.detached(priority: .utility) { () -> (BrowserTabs.Tab, BrowserTabs.Place)? in
            guard let tab = BrowserTabs.open(in: pid, budget: 0.12).first(where: \.selected), !tab.hidden, let place = BrowserTabs.address(in: pid)
            else { return nil }
            return (tab, place)
        }.value
        if let seen { remember(seen.0.ref, seen.1) }
    }

    private func remember(_ tab: AXUIElement, _ place: BrowserTabs.Place) {
        known.removeAll { CFEqual($0.tab, tab) }
        known.append((tab, place))
        if known.count > 40 { known.removeFirst() }
    }

    /// Brings the open tab for `address` to the front. False: there is none, open it as before.
    func go(to address: String, in browser: NSRunningApplication) async -> Bool {
        guard let wanted = BrowserTabs.Place(address), !BrowserTabs.makesNew(wanted) else { return false }
        let pid = browser.processIdentifier
        let tabs = await Task.detached(priority: .userInitiated) { BrowserTabs.open(in: pid) }.value
        let before = tabs.first(where: \.selected)
        // On a page of this site and asking for its front page: it is there that it wants to go.
        if browser.isActive, let here = await Task.detached(priority: .userInitiated, operation: { BrowserTabs.address(in: pid) }).value,
            here != wanted, BrowserTabs.serves(here, wanted)
        {
            return false
        }
        let places = tabs.map { tab in (title: tab.title, known: known.first { CFEqual($0.tab, tab.ref) }?.place, hidden: tab.hidden) }
        let candidates = BrowserTabs.candidates(places, for: wanted)
        for index in candidates {
            let tab = tabs[index]
            guard AXUIElementPerformAction(tab.ref, kAXPressAction as CFString) == .success else { continue }
            AXUIElementPerformAction(tab.window, kAXRaiseAction as CFString)
            if !browser.isActive { browser.activate() }
            // The page's address follows the tab after a moment.
            for _ in 0..<8 {
                try? await Task.sleep(nanoseconds: 60_000_000)
                guard let place = await Task.detached(priority: .userInitiated, operation: { BrowserTabs.address(in: pid) }).value else { continue }
                if HiddenSites.hides(place.host) { break }
                if BrowserTabs.serves(place, wanted) { remember(tab.ref, place); return true }
            }
        }
        // None was it: back to where the user was.
        if !candidates.isEmpty, let before {
            AXUIElementPerformAction(before.ref, kAXPressAction as CFString)
            AXUIElementPerformAction(before.window, kAXRaiseAction as CFString)
        }
        return false
    }
}
