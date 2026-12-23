import AppKit

/// A Google Sheet in the browser. It draws its cells as a picture, so Accessibility has none of them: Hover copies the sheet as the
/// user would, and reads the copy.
public enum GoogleSheet {
    static func isSheet(_ url: URL?) -> Bool {
        url?.host == "docs.google.com" && url?.path.range(of: "^/spreadsheets/(u/\\d+/)?d/", options: .regularExpression) != nil
    }

    static func inFront(pid: pid_t?) -> Bool {
        guard let pid, let web = BrowserTabs.webArea(in: pid) else { return false }
        return isSheet(AXRead.attr(web, kAXURLAttribute) as? URL)
    }

    /// Said with a request when a sheet is in front.
    public static let note =
        "A Google Sheet is in front. Its cells are not elements of the page: to read, count or add them, call create_tool with code that calls "
        + "hover.read_table({}), which gives every row, with the numbers as numbers. The sum at the bottom of the window adds "
        + "whatever is selected, quantities and dates included: never answer with it, answer with what your code returned."
    static let unread =
        "The cells could not be copied. If a cell is being edited or a dialog is open, close it, click a cell, then try again."

    /// The copy is of cells: the keys can go to another part of the page, such as its side panel.
    static func isCells(html: String?) -> Bool { html.map { $0.contains("google-sheets-html-origin") || $0.contains("<table") } ?? false }

    /// The rows of a copy: cells between tabs, a cell with a tab, a line break or a quote inside quotes.
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false, start = true
        let all = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        var i = 0
        while i < all.count {
            let c = all[i]
            if quoted {
                if c == "\"", i + 1 < all.count, all[i + 1] == "\"" { cell.append("\""); i += 1 } else if c == "\"" { quoted = false } else { cell.append(c) }
            } else if c == "\"", start {
                quoted = true; start = false
            } else if c == "\t" {
                row.append(cell); cell = ""; start = true
            } else if c == "\n" {
                rows.append(row + [cell]); row = []; cell = ""; start = true
            } else {
                cell.append(c); start = false
            }
            i += 1
        }
        if !cell.isEmpty || !row.isEmpty { rows.append(row + [cell]) }
        while rows.last?.allSatisfy(\.isEmpty) == true { rows.removeLast() }
        let width = rows.map { ($0.lastIndex { !$0.isEmpty } ?? -1) + 1 }.max() ?? 0
        return rows.map { Array($0.prefix(width)) + Array(repeating: "", count: max(0, width - $0.count)) }
    }

    /// The same shape as `Spreadsheet.grid`. An amount is a number when the sheet leaves no doubt on how it writes decimals.
    static func grid(_ text: String, box: [Int]?) -> [String: Any] {
        let all = rows(text)
        func bare(_ s: String) -> String { s.replacingOccurrences(of: "\\p{Sc}", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
        let mark = PageTable(header: [], rows: Array(all.prefix(500)).map { $0.map(bare) }).decimalMark
        func value(_ s: String) -> Any {
            if s.isEmpty { return NSNull() }
            let t = bare(s)
            // A phone number or a reference keeps its zeros.
            if t.range(of: "^-?(0|[1-9]\\d{0,14})$", options: .regularExpression) != nil { return Int(t) ?? s }
            return mark.flatMap { PageTable.number(t, decimal: $0) }.flatMap(Double.init) ?? s
        }
        let top = box?[0] ?? 1, left = box?[1] ?? 1, bottom = min(box?[2] ?? all.count, all.count), right = min(box?[3] ?? .max, all.first?.count ?? 0)
        let part = top <= bottom && left <= right ? all[(top - 1)..<bottom].map { $0[(left - 1)..<right].map(value) } : []
        return ["rows": part, "first": Spreadsheet.Cell(row: top, column: left).address, "more": false]
    }

    /// What the user had copied, to give it back.
    @MainActor static func saved(_ board: NSPasteboard) -> [NSPasteboardItem] {
        (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
    }
}
