import AppKit

@testable import DiveKit

/// The state of a box around a click, told to Holo.
func toggleChecks() {
    let ref = AXUIElementCreateSystemWide()
    func box(_ name: String, _ on: Bool) -> Toggles.Box { .init(ref: ref, name: name, on: on) }
    check(Toggles.note([]) == nil, "a click that turned no box says nothing")
    check(Toggles.note([box("Return elsewhere", true)])?.contains("“Return elsewhere” is now ON") == true, "a box ticked is told")
    check(Toggles.note([box("Return elsewhere", false)])?.contains("is now OFF") == true, "a box unticked is told")
    check(Toggles.note([box("", true)])?.contains("the box you clicked") == true, "a box without a name")
    check(Toggles.note((0..<9).map { box("\($0)", true) }) == nil, "“select all” names no single box")
    check(
        ["Checkbox \"Je souhaite restituer\"", "The first check box", "Wi-Fi toggle", "Economy radio button"].allSatisfy(Toggles.isNamed),
        "the words of a box")
    check(!["Search button", "Departure field", "Results list"].contains(where: Toggles.isNamed), "other controls are not read as boxes")
    check(
        Toggles.isBox("Checkbox \"Return elsewhere\"")
            && !["12:00 option in the time picker", "Economy filter", "Switch account"].contains(where: Toggles.isBox),
        "only a real box is worth waiting for its state")
    check(!FullPages.open(ProcessInfo.processInfo.processIdentifier), "only a browser is asked for its full pages")
    check(Phrases.inFrench(Agent.unseen(locked: true)).contains("verrouillé"), "a locked Mac is said, not blamed on the permission")
    check(Agent.unseen(locked: false).contains("Screen Recording"), "without a lock, the permission is named")
    func at(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 100, height: 30) }
    check(ScrollArea.isRow([at(0, 10), at(110, 11), at(220, 10)]), "a carousel does not scroll up and down")
    check(!ScrollArea.isRow([at(0, 10), at(0, 40)]) && !ScrollArea.isRow([at(0, 10)]), "a list of rows does")
}
