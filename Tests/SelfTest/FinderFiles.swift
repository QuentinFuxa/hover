import Foundation
@testable import DiveKit

// MARK: Finder's files through its scripting interface
@MainActor func finderChecks() {
    typealias F = FinderFiles
    func query(_ name: String, _ args: [String: Any]) -> [String: Any]? { try? F.query(name, args) }
    check(query("list_files", [:])?["sort"] as? String == "name" && query("list_files", ["sort": "color"]) == nil, "a list and its order")
    check(query("list_files", ["folder": "~/Documents/"])?["folder"] as? String == "~/Documents", "a folder from home")
    for bad in ["/etc", "a/~/b", ".ssh", "~/.ssh", "/"] { check(query("move_files", ["names": ["a"], "to": bad]) == nil, "not a destination: \(bad)") }
    check(query("move_files", ["names": ["a"], "to": "../Photos"])?["to"] as? String == "../Photos", "the folder next to it")
    check(query("move_files", ["names": [String](), "to": "a"]) == nil && query("trash_files", ["names": [".zshrc"]]) == nil, "names to act on")
    check(query("trash_files", ["names": Array(repeating: "a", count: 201)]) == nil, "too many")
    for bad in ["", "  ", "a/b", "a:b", ".hidden", "a\nb", String(repeating: "é", count: 130)] {
        check(
            query("rename_files", ["renames": [["from": "a", "to": bad]]]) == nil && query("new_folder", ["name": bad]) == nil, "not a name: \(bad.prefix(10))")
    }
    check(query("rename_files", ["renames": [["to": "b"]]]) == nil, "a rename has two ends")

    func asks(_ name: String, _ count: Int) -> String? { F.question(name, ["names": Array(repeating: "a", count: count), "to": "~/Documents/Bills"]) }
    check(asks("trash_files", 1) == "Move 1 item to the Trash", "a deletion is asked")
    check(
        asks("move_files", 5) == nil && asks("move_files", 6) == "Move 6 items to Bills" && asks("rename_files", 6) == "Rename 6 items", "so are many changes")

    check(F.short("/Users/me/Documents/", home: "/Users/me") == "~/Documents" && F.short("/Users/meme/", home: "/Users/me") == "/Users/meme", "short paths")
    let long = F.told(
        "list_files",
        [
            "at": "/tmp/", "total": 200,
            "items": (1...200).map { ["name": "\($0)\n" + String(repeating: "x", count: 200), "kind": "PDF", "size": 1000, "date": 0.0] },
        ])
    check(long.count < F.maxText + 200 && long.contains("more: use match") && long.contains("\n1 xxx"), "a long list is cut between two files, and says so")
    let partly = F.told("trash_files", ["at": "/tmp/", "gone": ["a"], "failed": ["b: locked"]])
    check(partly.contains("Moved 1 item") && partly.contains("Not done: b: locked"), "what failed is told")
    check(F.explain("taken:a.txt").contains("a.txt") && F.explain("odd").contains("refused"), "refusals in words")

    func tools(_ finder: Bool) -> Set<String> {
        Set(HoloTools.schemas(for: "Tidy this", finder: finder).compactMap { ($0["function"] as? [String: Any])?["name"] as? String })
    }
    check(F.tools.isSubset(of: tools(true)) && F.tools.isDisjoint(with: tools(false)), "offered only with Finder in front")
    check(!OutcomeVerifier.mayChangeState("list_files") && F.tools.filter { OutcomeVerifier.mayChangeState($0) }.count == 4, "only listing changes nothing")
    check(!F.tools.contains { BackgroundRequest.permits($0, browser: false) }, "not in the background")
}
