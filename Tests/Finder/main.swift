import AppKit
@testable import DiveKit

// The Finder tools in the real Finder, on a new folder that is removed at the end.
// Run: Tests/Finder/run.sh

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "✓" : "✗", what); if !ok { failures += 1 } }

@discardableResult func script(_ text: String) -> String {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", "with timeout of 20 seconds\ntell application \"Finder\"\n\(text)\nend tell\nend timeout"]
    p.standardOutput = out
    try? p.run()
    p.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

let fm = FileManager.default
let tag = "hover-finder-test-\(UUID().uuidString.prefix(8))"
let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(tag)
let evil = "\"]; app.quit(); \\ ' \u{1F600} é.txt"
try fm.createDirectory(at: root.appendingPathComponent("Photos/2024"), withIntermediateDirectories: true)
for name in ["a.txt", "report.pdf", "b.txt", ".hidden", evil, "\(tag).txt"] { try Data("hello".utf8).write(to: root.appendingPathComponent(name)) }
try Data("other".utf8).write(to: root.appendingPathComponent("Photos/b.txt"))
try Data(count: 50_000).write(to: root.appendingPathComponent("big.bin"))
func at(_ path: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(path).path) }

guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { print("✗ Finder is not running"); exit(1) }
let target = AppScript.Target(bundleID: "com.apple.finder", name: "Finder", pid: app.processIdentifier)
@MainActor func open(_ path: String) async throws -> String {
    script("make new Finder window to (POSIX file \"\(root.appendingPathComponent(path).path)\" as alias)")
    try await Task.sleep(for: .seconds(1))
    return script("id of front Finder window")
}
var windows = [try await open("")]

@MainActor func tell(_ name: String, _ args: [String: Any], confirm: Bool? = nil, during: (() -> Void)? = nil) async -> (told: String, asked: String?) {
    let agent = Agent()
    agent.finderInFront = { target }
    var asked: String?
    agent.executor.onConfirm = { text, _ in
        asked = text; during?(); return confirm ?? false
    }
    let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    let json = String(decoding: try! JSONSerialization.data(withJSONObject: args), as: UTF8.self)
    let told = await agent.result(of: .init(id: "1", name: name, arguments: json), request: "Tidy this folder", frame: frame)
    return (told ?? "nothing", asked)
}

var r = await tell("list_files", [:])
check(
    r.told.contains("\(tag): 7 items") && r.told.contains(evil) && r.told.contains("\nPhotos\tfolder") && !r.told.contains(".hidden"), "list: \(r.told)")
r = await tell("list_files", ["sort": "size", "match": "B"])
check(r.told.contains(": 2 items") && r.told.contains("modified\nbig.bin"), "largest first, by name: \(r.told)")
r = await tell("list_files", ["folder": "Photos"])
check(r.told.contains("/Photos: 2 items"), "a folder inside: \(r.told)")

r = await tell("move_files", ["names": ["a.txt", evil], "to": "Photos/2024"])
check(at("Photos/2024/a.txt") && at("Photos/2024/\(evil)") && !at("a.txt") && r.told.contains("Moved 2 items") && r.asked == nil, "move: \(r)")
r = await tell("move_files", ["names": ["report", "b.txt"], "to": "Photos"])
let other = try String(contentsOf: root.appendingPathComponent("Photos/b.txt"), encoding: .utf8)
check(at("report.pdf") && at("b.txt") && other == "other" && r.told.contains("Already used there: b.txt"), "never replaces, and does nothing: \(r.told)")
r = await tell("move_files", ["names": ["nope.txt", "b.txt"], "to": "Photos"])
check(at("b.txt") && r.told.contains("Not in the folder in front: nope.txt"), "a wrong name: \(r.told)")
r = await tell("move_files", ["names": ["b.txt"], "to": "Nowhere"])
check(r.told.contains("no folder “Nowhere”"), "a wrong folder: \(r.told)")
r = await tell("move_files", ["names": ["b.txt"], "to": "~/Library"])
check(at("b.txt") && r.told.contains("changes nothing there"), "not into Library: \(r.told)")

r = await tell("rename_files", ["renames": [["from": "report", "to": "Invoice 2026"], ["from": "b.txt", "to": "notes.md"]]])
check(at("Invoice 2026.pdf") && at("notes.md") && !at("b.txt"), "rename, the extension stays: \(r.told)")
r = await tell("rename_files", ["renames": [["from": "notes.md", "to": "big.bin"]]])
check(at("notes.md") && r.told.contains("Already used there: big.bin"), "a taken name: \(r.told)")
r = await tell("new_folder", ["name": "Été 2026"])
check(at("Été 2026") && r.told.hasPrefix("Made"), "new folder: \(r.told)")
r = await tell("new_folder", ["name": "été 2026"])
check(r.told.contains("Already used"), "once only: \(r.told)")

r = await tell("move_files", ["names": ["notes.md"], "to": "été 2026"])
check(at("Été 2026/notes.md") && r.told.contains("Moved 1 item"), "into a folder with accents: \(r.told)")
r = await tell("rename_files", ["renames": [["from": "big.bin", "to": "Données.bin"]]])
check(at("Données.bin") && r.told.contains("Renamed 1 item"), "accents: \(r.told)")
r = await tell("rename_files", ["renames": [["from": "données", "to": "DONNÉES"]]])
check(r.told.contains("Renamed 1 item") && r.told.contains("DONNÉES.bin"), "only the case changes: \(r.told)")

for i in 1...40 { try Data().write(to: root.appendingPathComponent("IMG_\(i).png")) }
let many = (1...40).map { ["from": "IMG_\($0).png", "to": "Trip \($0)"] }
r = await tell("rename_files", ["renames": many], confirm: false)
check(at("IMG_1.png") && r.asked == "Rename 40 items" && r.told.contains("cancelled"), "many wait for the user: \(r)")
let start = ContinuousClock.now
r = await tell("rename_files", ["renames": many], confirm: true)
check((1...40).allSatisfy { at("Trip \($0).png") } && r.told.contains("Renamed 40 items"), "40 renames in \(ContinuousClock.now - start): \(r.told.prefix(80))")

r = await tell("trash_files", ["names": [tag]], confirm: false)
check(at("\(tag).txt") && r.asked == "Move 1 item to the Trash?" && r.told.contains("cancelled"), "a cancelled deletion: \(r)")
r = await tell("trash_files", ["names": [tag]], confirm: true)
check(!at("\(tag).txt") && r.told.contains("Moved 1 item"), "to the Trash: \(r.told)")
script("move item \"\(tag).txt\" of trash to (POSIX file \"\(root.path)\" as alias)")
check(at("\(tag).txt"), "and back from it")

// Another folder comes to the front while the question waits.
try Data("keep".utf8).write(to: root.appendingPathComponent("Photos/\(tag).txt"))
r = await tell(
    "trash_files", ["names": ["\(tag).txt"]], confirm: true,
    during: {
        script("make new Finder window to (POSIX file \"\(root.path)/Photos\" as alias)")
        Thread.sleep(forTimeInterval: 1)
    })
windows.append(script("id of front Finder window"))
check(at("\(tag).txt") && at("Photos/\(tag).txt") && r.told.contains("another folder now"), "another folder in front, nothing done: \(r.told)")
r = await tell("list_files", [:])
check(r.told.contains("/Photos: 3 items"), "the front window is the one read: \(r.told)")
r = await tell("move_files", ["names": ["2024"], "to": ".."])
check(at("2024/a.txt"), "to the folder above: \(r.told)")

// A big folder.
try fm.createDirectory(at: root.appendingPathComponent("Big"), withIntermediateDirectories: true)
for i in 1...2000 { try Data().write(to: root.appendingPathComponent("Big/file \(i).txt")) }
let look = ContinuousClock.now
r = await tell("list_files", ["folder": "../Big"])
check(
    r.told.contains("/Big: 2000 items") && r.told.contains("1800 more") && r.told.contains("\nfile 2.txt"),
    "2000 files in \(ContinuousClock.now - look): \(r.told.suffix(60))")

for id in windows { script("close Finder window id \(id)") }
try fm.removeItem(at: root)
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
