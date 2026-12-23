import ApplicationServices
import Foundation
@testable import DiveKit

// MARK: background work: the answer to its question, what is said when its app is gone, scrolling, fields
@MainActor func backgroundTurnChecks() {
    let safari = BackgroundTarget(pid: 1, name: "Safari", bundleID: "com.apple.Safari")
    let asked = BackgroundRequest.Question(app: safari, request: "In the background, order two notebooks", text: "Total €10.98. Shall I place the order?")
    for reply in ["yes", "Yes, go ahead", "Oui, vas-y", "no", "Non merci", "the second one", "la bleue", "à 19 heures", "how much is delivery?"] {
        let order = BackgroundRequest(reply, to: asked)
        check(order?.question?.app == safari && order?.text == reply, "the answer to a background question stays in its app: \(reply)")
    }
    for other in [
        "Open Mail", "ouvre Mail", "Send an email to Paul", "can you check my calendar",
        "I would rather look at the prices of the train tickets for next week", "",
    ] {
        check(BackgroundRequest(other, to: asked) == nil, "something new is not an answer: \(other)")
    }
    check(BackgroundRequest("yes", to: nil) == nil, "no background question, no background answer")
    let told = BackgroundRequest.Question(app: safari, request: "In the background, order two notebooks", text: "The order is placed.")
    check(BackgroundRequest("yes", to: told) == nil, "a report is not a question")

    let chrome = BackgroundTarget(pid: 1, name: "Google Chrome", bundleID: "com.google.Chrome")
    check(chrome.whyUnavailable.contains("Chrome works only in front") && chrome.whyUnavailable.contains("Safari"), "Chrome: why, and what to use")
    check(BackgroundTarget(pid: -5, name: "Notes", bundleID: "com.apple.Notes").whyUnavailable.contains("Notes has quit"), "an app that has quit is named")
    check(BackgroundTarget.screenLocked(["CGSSessionScreenIsLocked": NSNumber(value: 1)]), "a locked screen, as macOS says it")
    check(!BackgroundTarget.screenLocked(["kCGSSessionOnConsoleKey": true]) && !BackgroundTarget.screenLocked(nil), "macOS says nothing of an unlocked one")

    // 60 rows of 40 points, 13 of them in view.
    let view = CGRect(x: 0, y: 100, width: 300, height: 520)
    let below = (13..<60).map { CGRect(x: 0, y: 100 + CGFloat($0) * 40, width: 300, height: 40) }
    func moved(_ points: Double) -> CGFloat? { AXTarget.scrollItem(below, view: view, by: points).map { below[$0].midY - view.midY } }
    check(moved(374).map { abs($0 - 374) <= 20 } == true, "a scroll goes as far as asked where the item lands in the middle")
    check(moved(60).map { $0 <= view.height - 40 } == true, "a small scroll never skips an item")
    let above = (1..<20).map { CGRect(x: 0, y: 100 - CGFloat($0) * 40, width: 300, height: 40) }
    check(AXTarget.scrollItem(above, view: view, by: -374).map { abs(view.midY - above[$0].midY - 374) <= 20 } == true, "the same upwards")
    check(AXTarget.scrollItem([], view: view, by: 100) == nil, "nothing past the edge")

    let sizes = ["S", "M", "L", "XL", "Medium long"]
    check(Executor.choice("M", among: sizes) == 1 && Executor.choice("xl", among: sizes) == 3, "a choice by its name")
    check(Executor.choice("medium", among: sizes) == 4, "a choice by a word only it has")
    check(Executor.choice("2", among: ["2 guests", "12 guests", "20 guests"]) == 0, "a number is a whole word")
    check(Executor.choice("guests", among: ["2 guests", "3 guests"]) == nil && Executor.choice("XXL", among: sizes) == nil, "in doubt, no choice")
    check(Executor.shown((1...43).map(String.init)).hasSuffix("“40” and 3 more"), "a long list is cut")

    check(
        BackgroundTarget.above(7, 8, in: [5, 7, 8, 7]) && !BackgroundTarget.above(7, 8, in: [5, 8, 7]) && !BackgroundTarget.above(7, 8, in: [5]),
        "which app's window is on top")

    check(AXRead.enabled(.attributeUnsupported, nil) && AXRead.enabled(.noValue, nil), "a text view that does not say so is not disabled")
    check(!AXRead.enabled(.success, kCFBooleanFalse) && AXRead.enabled(.success, kCFBooleanTrue), "a control that says so is")
    check(!AXRead.enabled(.cannotComplete, nil), "an app that does not answer is not trusted")
}
