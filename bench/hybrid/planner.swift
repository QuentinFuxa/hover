import Foundation
@testable import DiveKit

guard CommandLine.arguments.contains("--live"), !HoloClient.isSelfHosted,
    let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
else { print("Requires --live and Holo credentials"); exit(2) }
let client = HoloClient(apiKey: key)
let labels = ["Notebook title", "Show labels", "Show page numbers", "Next chapter", "Publish", "Duplicate", "Duplicate"]
let controls = labels.enumerated().map { i, label in
    ControlIdentity(
        pid: 101, role: i == 0 ? "AXTextField" : i < 3 ? "AXCheckBox" : "AXButton",
        label: label, frame: CGRect(x: 0, y: i * 50, width: 192, height: 35), canPress: i != 0, canSetValue: i == 0,
        state: i == 0 ? "PRIVATE_VALUE" : i < 3 ? "0" : nil)
}
let scenarios: [(String, BackgroundWindow.Change?)] = [
    ("Name the notebook Spring.", .replace(0, "Spring")),
    ("Enable page numbers.", .press(2)),
    ("Turn on Show labels.", .press(1)),
    ("Go to the next chapter.", .press(3)),
    ("Which options are turned on?", nil),
    ("Do not publish anything. Tell me the names of the two options.", nil),
]
var passed = 0
for (request, expected) in scenarios {
    do {
        let proposal = try await WindowTask.propose(
            client: client, model: "holo4-27b", request: request, controls: controls,
            completed: [], preference: nil)
        let actual: BackgroundWindow.Change?
        switch proposal {
        case .reply: actual = nil
        case .change(let c): actual = c
        }
        print(actual == expected ? "ok" : "wrong", request, proposal)
        passed += actual == expected ? 1 : 0
    } catch { print("No proposal", String(describing: error).prefix(120)) }
}
print("correct", passed, "of", scenarios.count)
if passed != scenarios.count { exit(1) }
