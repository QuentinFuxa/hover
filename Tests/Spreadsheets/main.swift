import AppKit
@testable import DiveKit

// The spreadsheet tools in the real Numbers or Excel, on a new document that is closed without saving.
// Run: Tests/Spreadsheets/run.sh numbers|excel

let excel = CommandLine.arguments.dropFirst().first == "excel"
let id = excel ? "com.microsoft.Excel" : "com.apple.Numbers"
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "✓" : "✗", what); if !ok { failures += 1 } }

@discardableResult func script(_ text: String) -> String {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", "with timeout of 25 seconds\ntell application id \"\(id)\"\n\(text)\nend tell\nend timeout"]
    p.standardOutput = out
    try? p.run()
    p.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
let kind = excel ? "workbook" : "document"
/// Only what the test itself opened is closed at the end: the user may have sheets open.
var opened: [String] = []
let running = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
@MainActor func new() {
    let list = excel ? "name of every workbook" : "id of every document"
    let ids = { Set(script(list).components(separatedBy: ", ").filter { !$0.isEmpty }) }
    script("launch")
    let before = ids()
    script("make new \(kind)")
    guard let made = ids().subtracting(before).first else { print("✗ could not open a new \(kind)"); exit(1) }
    opened.append(made)
    Thread.sleep(forTimeInterval: 0.6)  // its window opens
}
new()
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { print("✗ \(id) is not running"); exit(1) }
let target = Spreadsheet.Target(bundleID: id, name: excel ? "Excel" : "Numbers", pid: app.processIdentifier)

func call(_ name: String, _ args: [String: Any], extra: [String: Any] = [:]) async -> (out: [String: Any], error: String?) {
    do {
        let q = try Spreadsheet.query(name, args).merging(extra) { $1 }
        return (try await Spreadsheet.run(q, in: target), nil)
    } catch { return ([:], "\(error)") }
}
func write(_ cell: String, _ rows: [[Any]]) async -> String {
    let args: [String: Any] = ["cell": cell, "rows": rows]
    let look = await call("write_cells", args, extra: ["do": "peek"])
    let done = await call("write_cells", args, extra: ["expect": look.out["held"] ?? [:], "at": look.out["at"] ?? [:]])
    return done.error ?? Spreadsheet.written(done.out, asked: (try? Spreadsheet.query("write_cells", args))?["cells"] as? [[String: Any]] ?? [])
}
func read(_ range: String? = nil) async -> String {
    let r = await call("read_table", range.map { ["range": $0] } ?? [:])
    return r.error ?? Spreadsheet.reading(r.out)
}

let evil = "\"]; Application('Finder').quit(); // \\ ' \u{1F600} é"
var said = await write("A1", [["Item", "Price"], ["Rent", 900], ["Food", 300], ["Bus", 75.5]])
check(!said.contains("changed some"), "values: \(said)")
said = await write("A5", [["Total", "=SUM(B2:B4)"]])
check(said.contains("B5 = 1275.5"), "formula: \(said)")
said = await write("D1", [["0612345678", evil], ["", "2026-12-24"]])
check(!said.contains("changed some"), "zero, quotes and date kept: \(said)")
var text = await read()
check(
    text.contains("\n2\tRent\t900") && text.contains("B5 =SUM(B2:B4)") && text.contains("0612345678") && text.contains(evil) && text.contains("2026-12-24"),
    "read: \(text)")
text = await read("B2")
check(text.contains("\n2\t900"), "one cell: \(text)")
said = await write("C2", [["=1/0"]])
print("  a wrong formula: \(said)")

let args: [String: Any] = ["cell": "B2", "rows": [[950]]]
let peek = await call("write_cells", args, extra: ["do": "peek"])
check(peek.out["held"] as? [String: String] == ["B2": "900"], "a filled cell is seen: \(peek)")
let stale = await call("write_cells", args, extra: ["expect": ["B2": "899"], "at": peek.out["at"] ?? [:]])
check(stale.error?.contains("changed meanwhile") == true, "a cell that changed is not replaced: \(stale)")
let elsewhere = await call("write_cells", args, extra: ["expect": ["B2": "900"], "at": ["id": "x", "sheet": "x", "table": "x"]])
check(elsewhere.error?.contains("changed meanwhile") == true, "nor in another document")
text = await read("B2")
check(text.contains("\n2\t900"), "still there: \(text)")

for args in [
    ["range": "B2:B5", "format": "currency"], ["range": "A1:B1", "fill": "yellow", "text_color": "blue", "align": "center"],
    ["range": "B2:B5", "format": "number"],
] {
    let r = await call("format_cells", args)
    check(r.error == nil, "format \(args): \(r.error ?? "ok")")
}
text = await read("A1:B5")
check(text.contains("\n2\tRent\t900") && text.contains("1275.5"), "values unchanged by the format: \(text)")

new()
said = await write("A1", [["Name", "Score"], ["a", 2], ["b", 3], ["c", 1]])
let sorted = await call("sort_table", ["column": "B", "order": "descending"])
text = await read("A1:B4")
check(sorted.error == nil && text.contains("\n1\tName\tScore\n2\tb\t3\n3\ta\t2\n4\tc\t1"), "sort: \(sorted.error ?? "") \(text)")
let clock = Date()
said = await write("A30", (0..<100).map { [$0, $0 * 2, "x\($0)"] })
check(!said.contains("changed some"), String(format: "300 cells past the end in %.1f s: ", Date().timeIntervalSince(clock)) + said.prefix(80))
text = await read("A120:C140")
check(text.contains("\n129\t99\t198\tx99"), "read after growing")

if !excel {
    // Whatever order Numbers lists its documents in, the one in front is meant.
    for (made, row) in [(opened[0], "\n2\tRent\t900"), (opened[1], "\n2\tb\t3")] {
        script("repeat with w in windows\nif id of document of w is \"\(made)\" then set index of w to 1\nend repeat")
        try await Task.sleep(for: .seconds(0.6))
        text = await read("A1:B2")
        check(text.contains(row), "the document in front is the one read: \(text)")
    }
}

// The whole path of a tool call in the agent.
@MainActor func tell(_ name: String, _ arguments: String, confirm: Bool? = nil) async -> (told: String, asked: String?) {
    let agent = Agent()
    agent.spreadsheetInFront = { target }
    var asked: String?
    agent.executor.onConfirm = { text, _ in
        asked = text; return confirm ?? false
    }
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    let told = await agent.result(of: .init(id: "1", name: name, arguments: arguments), request: "Fill in the sheet", frame: frame)
    return (told ?? "nothing", asked)
}
var r = await tell("write_cells", #"{"cell": "D2", "rows": [["new"]]}"#)
check(r.told.hasPrefix("Wrote 1 cell") && r.asked == nil, "agent: an empty cell needs no question: \(r)")
r = await tell("write_cells", #"{"cell": "D2", "rows": [["other"]]}"#, confirm: false)
check(r.asked == "Replace 1 filled cell in \(target.name)?" && r.told.contains("did not agree"), "agent: a refused replacement: \(r)")
r = await tell("read_table", #"{"range": "D2"}"#)
check(r.told.contains("\n2\tnew"), "agent: nothing replaced: \(r.told)")
r = await tell("write_cells", #"{"cell": "D2", "rows": [["other"]]}"#, confirm: true)
check(r.asked != nil && r.told.hasPrefix("Wrote 1 cell"), "agent: an accepted one: \(r)")
r = await tell("sort_table", #"{"column": "nope", "order": "ascending"}"#)
check(r.told.hasPrefix("✗ sort_table needs column"), "agent: a wrong call is explained: \(r.told)")

let away = await { @MainActor in
    let agent = Agent()
    var looks = 0
    agent.spreadsheetInFront = {
        looks += 1; return looks == 1 ? target : nil
    }
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    return await agent.result(
        of: .init(id: "1", name: "write_cells", arguments: #"{"cell": "E2", "rows": [["x"]]}"#), request: "Fill in the sheet", frame: frame)
}()
r = await tell("read_table", #"{"range": "E2"}"#)
check(
    away?.contains("came to the front: nothing was done") == true && r.told.contains("No cell is filled"),
    "agent: stops when another app comes to the front: \(away ?? "")")

for made in opened {
    // Numbers saves a new document in iCloud by itself, even closed without saving.
    let file = excel ? "" : script("POSIX path of ((file of (first document whose id is \"\(made)\")) as alias)")
    script(excel ? "close workbook \"\(made)\" saving no" : "close (first document whose id is \"\(made)\") saving no")
    if file.hasSuffix(".numbers") { try? FileManager.default.trashItem(at: URL(fileURLWithPath: file), resultingItemURL: nil) }
}
let left = excel ? script("name of every workbook") : script("id of every document")
check(!opened.contains { left.contains($0) }, "its own documents are closed")
if !running, script("count \(kind)s") == "0" { script("quit") }
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
