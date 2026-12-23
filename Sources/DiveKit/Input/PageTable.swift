import AppKit
import ApplicationServices

/// The tables of the web page in front, read through Accessibility: every row, also those off the screen, as text a
/// spreadsheet splits into cells.
struct PageTable: Equatable, Sendable {
    /// One row and where it is on the page.
    struct Row: Equatable, Sendable {
        var cells: [String]
        var top: Double = 0
        var bottom: Double = 0
    }
    /// A list beside a table: some pages keep the row names (hours, dates) out of the table itself.
    struct Label: Equatable, Sendable {
        let text: String
        /// Nil when it is scrolled out of view: the browser then gives no place for it.
        let middle: Double?
    }

    var header: [String]
    var rows: [[String]]

    /// The table as tab-separated lines.
    var text: String { ([header] + rows).map { $0.map(Self.cell).joined(separator: "\t") }.joined(separator: "\n") }

    // MARK: numbers

    /// The same table for a spreadsheet, with its numbers as numbers: "178,89" pasted as text stays a text in a sheet
    /// that writes decimals with a point, and "12.05" can become a date in one that uses a comma. Google Sheets reads
    /// `data-sheets-value`, whatever the sheet's language; other apps read the cells.
    var html: String {
        let mark = decimalMark
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        func td(_ s: String) -> String {
            let shown = escape(Self.cell(s))
            guard let mark, let n = Self.number(s, decimal: mark) else { return "<td>\(shown)</td>" }
            return "<td data-sheets-value=\"{&quot;1&quot;:3,&quot;3&quot;:\(n)}\">\(shown)</td>"
        }
        let lines = ([header] + rows).map { "<tr>" + $0.map(td).joined() + "</tr>" }
        return "<meta charset=\"utf-8\"><google-sheets-html-origin><table>" + lines.joined() + "</table>"
    }

    /// How the page writes decimals, from cells that leave no doubt. Nil when none does, or when they disagree:
    /// "1,234" alone can be a thousand or a bit more than one.
    var decimalMark: Character? {
        var marks: Set<Character> = []
        for s in rows.joined() {
            let t = s.filter { !$0.isWhitespace }
            for (mark, group) in [(".", ","), (",", ".")] {
                let sure = "^[+-]?(\\d+\\\(mark)(\\d{1,2}|\\d{4,})|\\d{1,3}(\\\(group)\\d{3})+\\\(mark)\\d+|\\d{1,3}(\\\(group)\\d{3}){2,})$"
                if t.range(of: sure, options: .regularExpression) != nil { marks.insert(Character(mark)) }
            }
        }
        return marks.count == 1 ? marks.first : nil
    }

    /// A plain number, written with a point; nil for anything else (a unit, a date, an hour).
    static func number(_ s: String, decimal: Character) -> String? {
        let t = s.filter { !$0.isWhitespace }.replacingOccurrences(of: "\u{2212}", with: "-")
        let group = decimal == "." ? "," : "."
        guard t.range(of: "^[+-]?(0|[1-9]\\d*|[1-9]\\d{0,2}(\\\(group)\\d{3})+)(\\\(decimal)\\d+)?$", options: .regularExpression) != nil,
            t.filter(\.isNumber).count <= 15
        else { return nil }
        let plain = t.replacingOccurrences(of: group, with: "").replacingOccurrences(of: String(decimal), with: ".")
        return plain.hasPrefix("+") ? String(plain.dropFirst()) : plain
    }

    // MARK: from rows to tables

    /// Pages also lay out several tables in one, with an empty row between them: each is a table of its own.
    static func split(_ rows: [Row], labels: [[Label]] = []) -> [PageTable] {
        var blocks: [[Row]] = [[]]
        for row in rows {
            if row.cells.allSatisfy(\.isEmpty) { blocks.append([]) } else { blocks[blocks.count - 1].append(row) }
        }
        return blocks.filter { $0.count > 1 }.map { block in
            let body = Array(block.dropFirst())
            let names = labels.first { name($0, body) }?.map(\.text)
            return PageTable(
                header: (names == nil ? [] : [""]) + block[0].cells,
                rows: body.enumerated().map { i, row in (names.map { [$0[i]] } ?? []) + row.cells })
        }
    }

    /// The labels name the rows, in order: as many of each, and every label in view is level with its row.
    private static func name(_ labels: [Label], _ rows: [Row]) -> Bool {
        labels.count == rows.count && labels.contains { $0.middle != nil }
            && zip(labels, rows).allSatisfy { label, row in label.middle.map { $0 > row.top && $0 < row.bottom } ?? true }
    }

    /// The largest table that has all these columns, with only them (and the names of its rows). Nil when none has.
    static func choose(_ tables: [PageTable], columns: [String]) -> PageTable? {
        let wanted = columns.map(fold).filter { !$0.isEmpty }
        let fits = tables.compactMap { table -> PageTable? in
            guard !wanted.isEmpty else { return table }
            let names = table.header.map(fold)
            var keep: [Int] = []
            for want in wanted {
                guard
                    let i = names.firstIndex(of: want) ?? names.firstIndex(where: { $0.hasPrefix(want + " ") })
                        ?? names.firstIndex(where: { $0.contains(want) })
                        ?? (names.first == "" && isTime(want) ? 0 : nil)
                else { return nil }
                if !keep.contains(i) { keep.append(i) }
            }
            if names.first == "", !keep.contains(0) { keep.insert(0, at: 0) }
            return PageTable(
                header: keep.map { table.header[$0] }, rows: table.rows.map { row in keep.map { $0 < row.count ? row[$0] : "" } })
        }
        return fits.max { $0.rows.count * $0.header.count < $1.rows.count * $1.header.count }
    }

    /// The names of the rows have no header of their own: they are what "Hours" asks for.
    private static func isTime(_ column: String) -> Bool {
        column.range(of: "^(hours?|times?|periods?|delivery|dates?|days?|heures?|periodes?|jours?)\\b", options: .regularExpression) != nil
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "[^\\p{L}\\p{N}]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// One cell on one line. A page must not put a formula in the user's spreadsheet: such text stays text.
    static func cell(_ s: String) -> String {
        let line = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let first = line.first, "=+-@".contains(first), line.count > 1,
            line.range(of: "^[+-]\\s?[\\p{Sc}]?[\\d.,\\s]+\\s?[%\\p{Sc}]?$", options: .regularExpression) == nil
        else { return line }
        return "'" + line
    }

    /// The page's address for Holo, so it can change one value of it. Without what may be a key or a session.
    static func address(_ url: URL?) -> String? {
        guard let url, ["http", "https"].contains(url.scheme ?? ""), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.user = nil; parts.password = nil; parts.fragment = nil
        let items = parts.queryItems ?? []
        let secret = "(?i)token|key|secret|session|auth|sig|password|code"
        // A long value is kept when it reads as words, dates and codes (a page's settings), not as one long key.
        let opaque = "[A-Za-z0-9_+/=.~-]{25,}"
        func hides(_ item: URLQueryItem) -> Bool {
            let value = item.value ?? ""
            return item.name.range(of: secret, options: .regularExpression) != nil || value.range(of: opaque, options: .regularExpression) != nil
                || value.range(of: secret, options: .regularExpression) != nil
        }
        if items.contains(where: hides) { parts.query = nil }
        return parts.string.flatMap { $0.count <= 600 ? $0 : nil }
    }

    // MARK: what Holo is told

    static func report(_ page: Page?, columns: [String]) -> (text: String, table: PageTable?) {
        guard let page else { return ("✗ No web page is in front, or it cannot be read.", nil) }
        let place = "Page heading: “\(page.heading)”." + (page.address.map { " Address: \($0)" } ?? "")
        // Never half a table as if it were whole.
        if page.cut { return ("✗ The page is too long to read in time: nothing was copied. " + place, nil) }
        guard !page.tables.isEmpty else {
            return ("✗ This page has no table that can be read. If it is still loading, wait; if it shows a chart, look for its table view. " + place, nil)
        }
        guard let table = choose(page.tables, columns: columns) else {
            let headers = page.tables.prefix(6).map { "[" + $0.header.map(cell).joined(separator: " | ") + "]" }.joined(separator: ", ")
            return ("✗ No table has all these columns. Headers on this page: \(headers.prefix(600)). " + place, nil)
        }
        let line = { (row: [String]) in String(row.map(cell).joined(separator: " | ").prefix(160)) }
        let shown = [line(table.header)] + table.rows.prefix(3).map(line) + (table.rows.count > 4 ? ["…"] : []) + table.rows.dropFirst(3).suffix(1).map(line)
        return (
            "Copied \(table.rows.count) rows and \(table.header.count) columns, with the header. \(place)\n" + shown.joined(separator: "\n")
                + "\nIf this is the right place and date, open the spreadsheet, click the first cell and press cmd+v.", table
        )
    }

    // MARK: reading the page

    struct Page: Sendable {
        var tables: [PageTable] = []
        var heading = ""
        var address: String?
        /// Reading took too long: rows may be missing.
        var cut = false
    }

    /// Nil when the app in front shows no web page.
    static func read(pid: pid_t, seconds: Double = 12) -> Page? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let window = AXRead.node(app, kAXFocusedWindowAttribute) else { return nil }
        var reader = Reader(deadline: ProcessInfo.processInfo.systemUptime + seconds)
        guard let web = reader.web(in: window) else { return nil }
        reader.walk(web, depth: 0)
        var page = Page(heading: reader.headings.last ?? "", address: address(AXRead.attr(web, kAXURLAttribute) as? URL))
        for (table, heading) in reader.tables {
            let (rows, frame) = reader.rows(of: table)
            let found = split(rows, labels: reader.labels(beside: frame))
            if !found.isEmpty, page.tables.isEmpty { page.heading = heading }
            page.tables += found
        }
        page.cut = reader.late
        return page
    }

    private struct Reader {
        struct Node {
            var role = "", value = "", name = "", frame = CGRect.null, children: [AXUIElement] = []
        }
        let deadline: TimeInterval
        var late = false
        var headings: [String] = []
        var tables: [(AXUIElement, heading: String)] = []
        var lists: [(frame: CGRect, items: [AXUIElement])] = []

        init(deadline: TimeInterval) { self.deadline = deadline }

        /// Everything about an element in one message: a page has thousands.
        mutating func node(_ e: AXUIElement) -> Node {
            guard ProcessInfo.processInfo.systemUptime < deadline else { late = true; return Node() }
            AXUIElementSetMessagingTimeout(e, 0.5)
            let keys = [kAXRoleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute]
            var out: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e, keys as CFArray, [], &out) == .success, let v = out as? [AnyObject], v.count == keys.count
            else { return Node() }
            var point = CGPoint.zero, size = CGSize.zero
            if CFGetTypeID(v[3]) == AXValueGetTypeID() { AXValueGetValue(v[3] as! AXValue, .cgPoint, &point) }
            if CFGetTypeID(v[4]) == AXValueGetTypeID() { AXValueGetValue(v[4] as! AXValue, .cgSize, &size) }
            return Node(
                role: v[0] as? String ?? "", value: v[1] as? String ?? "", name: v[2] as? String ?? "",
                frame: CGRect(origin: point, size: size), children: v[5] as? [AXUIElement] ?? [])
        }

        mutating func web(in window: AXUIElement) -> AXUIElement? {
            var level = [window]
            for _ in 0..<40 where !level.isEmpty {
                var next: [AXUIElement] = []
                for e in level {
                    let n = node(e)
                    if n.role == "AXWebArea" { return e }
                    if !["AXToolbar", "AXTabGroup", "AXMenuBar"].contains(n.role) { next += n.children }
                }
                level = next
            }
            return nil
        }

        mutating func walk(_ e: AXUIElement, depth: Int) {
            guard depth < 80, !late else { return }
            let n = node(e)
            switch n.role {
            case "AXTable": tables.append((e, headings.last ?? "")); return
            case "AXHeading": headings.append(String(PageTable.cell(text(n)).prefix(200)))
            case "AXList": lists.append((n.frame, n.children))
            default: break
            }
            for child in n.children { walk(child, depth: depth + 1) }
        }

        mutating func text(_ n: Node, depth: Int = 0) -> String {
            // Never a field: it may hold what the user typed.
            if n.role.contains("Text"), n.role != "AXStaticText" { return "" }
            if n.role == "AXStaticText" { return n.value }
            guard depth < 12 else { return "" }
            var parts: [String] = []
            for child in n.children {
                let t = text(node(child), depth: depth + 1).trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { parts.append(t) }
            }
            return parts.isEmpty ? n.name : parts.joined(separator: " ")
        }

        mutating func rows(of table: AXUIElement) -> ([Row], CGRect) {
            let frame = node(table).frame
            var out: [Row] = []
            for ref in AXRead.attr(table, kAXRowsAttribute) as? [AXUIElement] ?? [] {
                let row = node(ref)
                if late { break }
                var cells: [String] = []
                for cell in row.children { cells.append(text(node(cell)).trimmingCharacters(in: .whitespacesAndNewlines)) }
                if late { break }
                out.append(Row(cells: cells, top: row.frame.minY, bottom: row.frame.maxY))
            }
            return (out, frame)
        }

        /// The lists right against a table, left or right of it.
        mutating func labels(beside table: CGRect) -> [[Label]] {
            var out: [[Label]] = []
            for list in lists where list.items.count > 1 {
                guard min(abs(list.frame.maxX - table.minX), abs(list.frame.minX - table.maxX)) <= 12, list.frame.minY < table.maxY,
                    list.frame.maxY > table.minY
                else { continue }
                var labels: [Label] = []
                for item in list.items {
                    let n = node(item)
                    labels.append(Label(text: text(n).trimmingCharacters(in: .whitespacesAndNewlines), middle: n.frame.height > 1 ? n.frame.midY : nil))
                }
                out.append(labels)
            }
            return out
        }
    }
}
