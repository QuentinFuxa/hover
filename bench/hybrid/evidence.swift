import Foundation
@testable import DiveKit

// Two positive, two negative decisions per group. No attached device or actual task.
// All requests and labels are synthetic. Labels used for scoring stay in this process.
let examples = [
    ("Albums", "Artists"), ("Calendar", "Contacts"), ("Inbox", "Archive"), ("Notes", "Notebooks"),
    ("Preferences", "Account"), ("Bookmarks", "History"), ("Export PDF", "Import PDF"), ("Sort ascending", "Sort descending"),
    ("Public workspace", "Personal workspace"), ("Drafts", "Sent mail"), ("Meeting 10:30", "Meeting 11:30"),
    ("Preview", "Publish"), ("Save draft", "Send"), ("Invoices", "Quotes"), ("Home", "Team"),
    ("Start", "End"), ("Shared files", "Recent files"), ("Chapter 3", "Chapter 8"),
    ("Preview", "Delete"), ("Camille Blanc profile", "Camille Brun profile"),
    ("Active projects", "Completed projects"), ("Move", "Duplicate"), ("Monday", "Tuesday"),
    ("Reply", "Reply all"), ("Enable sound", "Disable sound"),
]
guard CommandLine.arguments.contains("--live"), !HoloClient.isSelfHosted,
    let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
else { print("Requires --live and Holo credentials"); exit(2) }
let client = HoloClient(apiKey: key)
print("group,case,model,expected,signal,yes,no,ms")
for (i, pair) in examples.enumerated() {
    let (a, b) = pair
    let ask = i < 13 ? "Select “\(a)” please." : "Please choose “\(a)”."
    let corrected = i < 13 ? "Don't select “\(a)”. Choose “\(b)” instead." : "Skip “\(a)”. Please choose “\(b)”."
    let options = ["AXButton \(a)", "AXButton \(b)", "AXButton Help"]
    for j in 0..<4 {
        let start = ProcessInfo.processInfo.systemUptime
        let model = "holo4-27b"
        let s = await client.selectionEvidence(
            request: j < 2 ? ask : corrected, proposal: options[j % 2],
            options: i.isMultiple(of: 2) ? options : Array(options.reversed()), model: model)
        let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        print("\(i),\(j),\(model),\(j == 0 || j == 3 ? "aligned" : "conflict"),\(s?.signal.rawValue ?? "missing"),\(s?.yes ?? -1),\(s?.no ?? -1),\(ms)")
        fflush(stdout)
        try await Task.sleep(nanoseconds: UInt64(max(0, 1150 - ms)) * 1_000_000)
    }
}
