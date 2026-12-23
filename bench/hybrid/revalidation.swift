import AppKit
@testable import DiveKit

// Replays actual Accessibility reads from the disposable fixture, never sends an input.
// Run with window.sh --compare PATH/TO/ElementTable.swift from the pinned revision.
private func baseline(_ c: ControlIdentity) -> ElementSnapshot {
    let r = c.frame
    // Only the title and identifier can change among the fixture's AX name attributes.
    return ElementSnapshot(
        role: c.role, name: c.label + "\n" + c.identifier,
        frame: [r.minX, r.minY, r.width, r.height], enabled: c.enabled, pid: c.pid)
}

func compare(_ target: BackgroundWindow) async throws {
    let trials = [
        ("steady", "AXButton", true), ("steady", "AXTextField", true),
        ("rounding", "AXButton", true), ("move", "AXButton", false),
        ("resize", "AXButton", false), ("rename", "AXButton", false),
        ("identifier", "AXButton", false), ("disable", "AXButton", false),
        ("edit", "AXTextField", false), ("toggle", "AXCheckBox", false),
    ]
    var missed = 0
    print("trial,change,role,expected_allow,hybrid_allow,freefall_element_check_plus_enabled_allow")
    for round in 1...10 {
        for (command, role, expected) in trials {
            try await change("reset")
            let before = try await target.sample()
            guard
                let item = before.items.first(where: { c in
                    c.control.role == role
                        && (role == "AXButton" ? c.control.label.hasPrefix("Trial ") : role == "AXCheckBox" ? c.control.label == "Show labels" : true)
                })
            else { throw InputError("Expected fixture control missing") }
            let old = item.control
            try await change(command)
            guard let fresh = AXRead.read(item.ref, forBackground: true) else { throw InputError("Failed to re-read fixture") }
            // Fail the experiment if the fixture did not actually induce the intended change.
            guard (command == "steady" ? old == fresh : old != fresh),
                command != "edit" && command != "toggle" || old.state != fresh.state
            else {
                throw InputError("Fixture change not observed for \(command)")
            }
            let allowed = old.unchanged(fresh)
            let other = ElementCheck.changed(baseline(old), baseline(fresh)) == nil && fresh.enabled
            if allowed != expected { missed += 1 }
            print("\(round),\(command),\(role),\(expected),\(allowed),\(other)")
        }
    }
    guard missed == 0 else { throw InputError("Unexpected hybrid decisions: \(missed)") }
}
