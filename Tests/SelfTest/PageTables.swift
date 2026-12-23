import AppKit
@testable import DiveKit

// MARK: copy_table — a page's table as rows and columns
@MainActor func pageTableChecks() {
    typealias Row = PageTable.Row
    // The page of EPEX SPOT: two tables in one, and the hours in a list beside them.
    let rows = [
        Row(cells: [""], top: 0, bottom: 30), Row(cells: ["Index", "Price (€/MWh)"], top: 30, bottom: 80),
        Row(cells: ["Baseload", "147.05"], top: 80, bottom: 125),
        Row(cells: [""], top: 125, bottom: 155), Row(cells: ["Buy Volume (MWh)", "Price (€/MWh)"], top: 155, bottom: 205),
        Row(cells: ["3,424.9", "178.89"], top: 205, bottom: 250), Row(cells: ["3,432.2", "-6.10"], top: 250, bottom: 295),
    ]
    let hours = [PageTable.Label(text: "00 - 01", middle: 227), PageTable.Label(text: "01 - 02", middle: 272)]
    let tables = PageTable.split(rows, labels: [hours])
    check(tables.count == 2 && tables[0].header == ["Index", "Price (€/MWh)"], "an empty row separates two tables; labels stay with the rows at their height")
    check(tables.last?.rows == [["00 - 01", "3,424.9", "178.89"], ["01 - 02", "3,432.2", "-6.10"]], "the hours beside the table name its rows")
    let far = [hours[0], PageTable.Label(text: "01 - 02", middle: nil)]
    check(PageTable.split(rows, labels: [far]).last?.rows.last?.first == "01 - 02", "an hour scrolled out of view still names its row")
    check(PageTable.split(rows, labels: [[hours[0]]]).last?.header.count == 2, "a list that misses rows is not their names")
    let menu = [PageTable.Label(text: "Home", middle: 227), PageTable.Label(text: "Data", middle: 240)]
    check(PageTable.split(rows, labels: [menu]).last?.header.count == 2, "nor is a menu that is not level with them")

    let price = PageTable.choose(tables, columns: ["price"])
    check(price?.text == "\tPrice (€/MWh)\n00 - 01\t178.89\n01 - 02\t-6.10", "one column asked, with the names of its rows")
    check(PageTable.choose(tables, columns: ["Hours", "Price"]) == price, "the hours beside the table can be asked by name")
    check(PageTable.choose(tables, columns: ["Price", "Gas"]) == nil, "a column that is not there is never replaced by another")
    check(PageTable.choose(tables, columns: [])?.rows.count == 2, "no columns asked: the largest table, whole")

    check(PageTable.cell("a\tb\n c") == "a b c", "a cell stays one cell")
    check(
        ["=IMPORTDATA(\"http://x\")", "+A1", "@SUM(A1)", "-A1+2"].allSatisfy { PageTable.cell($0).hasPrefix("'") }, "a page cannot put a formula in the sheet")
    check(["-6.10", "+1,2 %", "-€5.00", "-", "12 - 13"].allSatisfy { PageTable.cell($0) == $0 }, "signed numbers stay numbers")

    // Nord Pool in French, pasted in an English sheet: the prices were texts.
    let french = PageTable(header: ["Period", "FR (EUR)"], rows: [["00:00 - 00:15", "178,89"], ["00:15 - 00:30", "1 186,10"]])
    check(french.decimalMark == "," && PageTable.number("1.186,10", decimal: ",") == "1186.10", "a comma for decimals is read")
    check(french.html.contains("&quot;3&quot;:178.89}") && french.html.contains(">178,89</td>"), "the sheet gets a number, and shows what the page shows")
    check(!french.html.contains(":3,&quot;3&quot;:00") && french.html.contains("<td>00:00 - 00:15</td>"), "a period is not a number")
    check(PageTable(header: ["a"], rows: [["1,234"]]).decimalMark == nil, "a number that can be read two ways stays as it is")
    check(PageTable(header: ["a"], rows: [["3,424.9"], ["12.05"]]).decimalMark == ".", "a point for decimals is read")
    check(PageTable(header: ["a"], rows: [["1.5"], ["1,5"]]).decimalMark == nil, "a page that mixes both stays as it is")
    check(["12/05", "007", "5 %", "€5", ""].allSatisfy { PageTable.number($0, decimal: ".") == nil }, "dates, codes and units stay texts")
    check(PageTable(header: ["<b>"], rows: [["\"=A1"]]).html.contains("&lt;b&gt;"), "a page's text brings no code")

    let epex = "https://www.epexspot.com/en/market-results?market_area=AT&delivery_date=2026-12-23&technology="
    check(PageTable.address(URL(string: epex)) == epex, "the address keeps its www and its values")
    check(PageTable.address(URL(string: "https://me:pw@a.com/x?session_id=1&b=2#k")) == "https://a.com/x", "but not what may be a session or a password")

    let state = "https://a.eu/prices?appState=%7B%22area%22%3A%22BZN%7C10YFR-RTE------C%22%2C%22from%22%3A%222026-12-22%22%2C%22to%22%3A%222026-12-22%22%7D"
    check(PageTable.address(URL(string: state))?.contains("2026-12-22") == true, "settings with a date in them can be read")
    for key in ["a=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9", "a=%7B%22day%22%3A%222026-12-22%22%2C%22token%22%3A%22abc123def%22%7D", "sid=1&auth=x"] {
        check(PageTable.address(URL(string: "https://a.eu/x?" + key)) == "https://a.eu/x", "a key never leaves: \(key.prefix(12))")
    }
    check(Agent.addressNote(URL(string: epex))?.contains("market_area=AT") == true, "Holo sees the whole address")
    check(Agent.addressNote(URL(string: "https://a.com/x?token=abc")) == nil && Agent.addressNote(nil) == nil, "never one with a key in it")

    let page = PageTable.Page(tables: tables, heading: "Day-Ahead > AT", address: epex)
    let report = PageTable.report(page, columns: ["Price"])
    check(report.table != nil && report.text.contains("Day-Ahead > AT") && report.text.contains("market_area=AT"), "Holo is told which page it copied")
    var cut = page; cut.cut = true
    check(PageTable.report(cut, columns: []).table == nil, "half a table is not copied")
    check(PageTable.report(page, columns: ["Gas"]).text.contains("Buy Volume"), "a wrong column: Holo is told the real ones")

    func tools(_ r: String) -> Set<String> { Set(HoloTools.schemas(for: r).compactMap { (($0["function"] as? [String: Any])?["name"] as? String) }) }
    for request in [
        "Find tomorrow's prices for France and copy them into a new Google Sheet", "Mets ce tableau dans une feuille de calcul", "Put this table in Excel",
    ] {
        check(tools(request).contains("copy_table") && Agent.hints(for: request).joined().contains("copy_table"), "copy_table is offered: \(request)")
    }
    check(!tools("Play 2048").contains("copy_table"), "copy_table stays out of other requests")

    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    let clipboard = Clipboard(pb)
    clipboard.fill(price?.text ?? "")
    check(clipboard.verdict(asked: false) == .paste, "Hover may paste the table it copied")
}
