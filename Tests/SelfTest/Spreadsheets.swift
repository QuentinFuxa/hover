import Foundation
@testable import DiveKit

// MARK: Numbers and Excel through their scripting interface
@MainActor func spreadsheetChecks() async {
    typealias S = Spreadsheet
    check(S.Cell("$ab$12") == S.Cell(row: 12, column: 28) && S.letters(28) == "AB" && S.letters(26) == "Z" && S.letters(703) == "AAA", "addresses")
    for bad in ["", "A", "12", "A0", "A1B", "ZZZZ1", "XFE1", "A1048577", "É1", "A1'];x"] { check(S.Cell(bad) == nil, "not a cell: \(bad)") }
    check(S.box("D10:B2").map { $0 == [2, 2, 10, 4] } == true && S.box("B2").map { $0 == [2, 2, 2, 2] } == true, "ranges")
    check(S.box("A1:B2:C3") == nil && S.box("B2:") == nil, "not ranges")

    func query(_ name: String, _ args: [String: Any]) -> [String: Any]? { try? S.query(name, args) }
    let write = query("write_cells", ["cell": "B2", "rows": [["Rent", 900, NSNull(), "=SUM(B2:B3)"], ["12.5", "0612345678", "007 bis"]]])
    let cells = write?["cells"] as? [[String: Any]] ?? []
    check(cells.compactMap { $0["a"] as? String } == ["B2", "C2", "E2", "B3", "C3", "D3"], "null leaves its cell alone")
    check(cells.count == 6 && cells[3]["v"] as? Double == 12.5 && cells[3]["text"] == nil, "a number sent as text is a number")
    check(
        cells.count == 6 && cells[4]["text"] as? Bool == true && cells[4]["v"] as? String == "0612345678" && cells[5]["text"] == nil,
        "a phone number keeps its zero")
    check(query("write_cells", ["cell": "B2", "rows": Array(repeating: [1, 2], count: 201)]) == nil, "too many cells")
    check(query("write_cells", ["cell": "XFD1", "rows": [[1, 2]]]) == nil, "past the edge")
    check(
        query("write_cells", ["cell": "B2", "rows": [[["a"]]]]) == nil && query("write_cells", ["cell": "B2", "rows": [[NSNull()]]]) == nil, "nothing to write")
    check(query("format_cells", ["range": "B2:B4"]) == nil && query("format_cells", ["range": "B2", "fill": "mauve"]) == nil, "a format to apply")
    check(query("format_cells", ["range": "B2", "format": "percent"])?["format"] as? String == "percent", "a format")
    check(
        query("sort_table", ["column": "B", "order": "up"]) == nil && query("sort_table", ["column": "B2", "order": "ascending"]) == nil,
        "a sort needs its column and order")

    let at = ["document": "Budget", "sheet": "Sheet 1", "table": "Table 1"]
    let read = S.reading([
        "at": at, "rows": 300, "columns": 7, "box": [1, 1, 200, 7], "moreRows": true,
        "cells": [["a": "A1", "v": "Item", "f": NSNull()], ["a": "B3", "v": 12, "f": "=SUM(B1:B2)"], ["a": "A3", "v": "a\tb", "f": NSNull()]],
    ])
    check(
        read.contains("Budget › Sheet 1 › Table 1: 300 rows, 7 columns") && read.contains("\n3\ta b\t12") && read.contains("B3 =SUM(B1:B2)"),
        "a table as text: \(read)")
    check(read.contains("from row 201"), "Holo knows there is more")
    let long = S.reading([
        "at": at, "rows": 200, "columns": 1, "box": [1, 1, 200, 1],
        "cells": (1...200).map { ["a": "A\($0)", "v": String(repeating: "x", count: 100), "f": NSNull()] },
    ])
    check(long.count < S.maxText + 300 && long.contains("There is more: call read_table from row "), "a long table is cut between two rows, and says so")
    let wrote = S.written(
        ["at": at, "cells": [["a": "A1", "v": "2026-02-01"], ["a": "A2", "v": 42, "f": "=SUM(B1:B2)"], ["a": "A3", "v": 3]]],
        asked: [["a": "A1", "v": "1/2"], ["a": "A2", "v": "=SUM(B1:B2)"], ["a": "A3", "v": 3.0]])
    check(
        wrote.contains("A2 = 42") && wrote.contains("A1 holds “2026-02-01” (you wrote “1/2”)") && !wrote.contains("A3 holds"),
        "what the app changed is told: \(wrote)")

    func tools(_ sheet: Bool) -> Set<String> {
        Set(HoloTools.schemas(for: "Add a total", spreadsheet: sheet).compactMap { ($0["function"] as? [String: Any])?["name"] as? String })
    }
    check(S.tools.isSubset(of: tools(true)) && S.tools.isDisjoint(with: tools(false)), "offered only with a spreadsheet in front")
    check(!OutcomeVerifier.mayChangeState("read_table") && OutcomeVerifier.mayChangeState("write_cells"), "only reading changes nothing")
    check(!S.tools.contains { BackgroundRequest.permits($0, browser: false) }, "not in the background")
}
