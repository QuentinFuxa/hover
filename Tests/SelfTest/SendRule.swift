import Foundation
@testable import DiveKit

/// A message leaves only when the user wants it to: not when it was to be prepared, not before its time.
@MainActor func sendRuleChecks() async {
    enum Wish { case now, later, prepared }
    for (request, wish): (String, Wish) in [
        ("Draft an email to Paul saying the budget is ready. I'll check it first.", .prepared), ("Draft a reply to Emma, say yes.", .prepared),
        ("Write to Karim that the laptop works, but let me read it before it goes.", .prepared),
        ("Send Paul an email about Friday, but don't send it yet, I want to read it.", .prepared),
        ("Put the chart in an email to Thomas.", .prepared), ("Get an email ready for Nadia, say I agree with the plan.", .prepared),
        ("Start an email to Emma, say thanks for the update, and leave it open for me.", .prepared),
        ("Put see you on Friday in a new email to Lucas, no need to send it.", .prepared),
        ("Mets la capture dans un mail à Hugo, je l'enverrai moi-même.", .prepared), ("Dis, commence un mail pour Julie.", .prepared),
        ("Prépare une réponse à Julien, je la relirai ce soir.", .prepared), ("Écris à Paul que c'est bon, mais ne l'envoie pas.", .prepared),
        ("Write to Paul that the budget is approved, and send it tomorrow at nine.", .later),
        ("Tell Karim by email that the laptop works. Schedule it for Monday at eight.", .later),
        ("Reply to Marie that it's fine, have it go out Monday at 8.", .later), ("Can you send it tomorrow at 8?", .later),
        ("Écris à Léa que la réunion est confirmée, et envoie-le demain à neuf heures.", .later),
        ("Programme un mail à Nadia pour demain huit heures : je suis d'accord.", .later),
        ("Write to Paul that the budget is approved, but hold it until tomorrow at three.", .later),
        ("Email Emma that it's done but don't send it before Monday.", .later),
        ("Écris à Léa que c'est bon, mais ne l'envoie pas avant demain.", .later),
        // A time, a draft or a check in what the message says holds nothing back.
        ("Send Léa an email: lunch tomorrow at twelve.", .now), ("Send tomorrow's agenda to Paul.", .now), ("Tell Paul I'll send it later.", .now),
        ("Tell Emma by email that I'll send the contract tomorrow.", .now), ("Tell Emma to send it tomorrow.", .now),
        ("Reply to Lucas: send it tomorrow please.", .now), ("Email Hugo to ask if he can send it on Monday.", .now),
        ("Tell Paul to hold the room until Friday.", .now), ("Email Hugo: hold it until Friday please.", .now),
        ("Tell Lucas not to send the invoice yet.", .now), ("Tell Paul: don't send it, I found a mistake.", .now),
        ("Tell Paul thanks, I'll check it tonight.", .now), ("Reply to Emma: thanks. I'll look at it tomorrow.", .now),
        ("Write to Nadia that I'll do it myself.", .now), ("Tell Hugo to let me see it before Friday.", .now),
        ("Did my email to Sofia go out? If not, send it now.", .now), ("Reply to Marie that the draft can wait and send it.", .now),
        ("Put the chart in an email to Thomas and send it.", .now), ("Reply to Emma that Tuesday works.", .now),
        ("Envoie un mail à Paul : la réunion est lundi à neuf heures.", .now), ("Dis à Hugo que je l'enverrai demain.", .now),
        ("Dis à Lucas de ne pas envoyer la facture.", .now), ("Réponds à Emma que je le relirai ce soir.", .now),
        // A refusal for the other case holds nothing back.
        ("If Jade wrote today, reply that the room is booked, send it. Otherwise don't send anything, just let me know.", .now),
        ("Si Manon m'a écrit, réponds que c'est décalé à jeudi et envoie. Sinon n'envoie rien, dis-le-moi.", .now),
        ("If Paul already answered, don't send anything, otherwise reply that I'm fine with it.", .now),
        ("If Emma wrote, reply yes but don't send it yet. Otherwise don't send anything.", .prepared),
        ("If Emma wrote, draft a reply, say yes. Otherwise don't send anything.", .prepared),
        ("Did my email to Sofia go out? If not, don't send it again, just tell me.", .prepared),
        ("Prepare an email to Paul but don't send it, otherwise he will answer tonight.", .prepared),
        ("Prépare le mail pour Paul mais ne l'envoie pas, sinon il va me répondre tout de suite.", .prepared),
        ("If you find his address, write to Paul that it's fine but don't send it, otherwise he'll answer tonight.", .prepared),
    ] {
        let read: Wish = SendRule.sendsLater(request) ? .later : SendRule.onlyPrepares(request) ? .prepared : .now
        check(read == wish, "when a message leaves: \(request) → \(read)")
    }
    for (request, said, waits) in [
        ("Prepare a reply to Emma", "Perfect. Okay, send it.", false), ("Email Paul the recap", "Wait, don't send it.", true),
        ("Email Paul the recap and send it tomorrow at 8", "Actually, send it now", false),
        ("Prepare a reply to Emma", "Send it. No, don't send it yet.", true),
        ("Put the chart in an email to Paul", "Good, add here it is, and send it", false),
        ("If Jade wrote, reply yes and send it. Otherwise don't send anything.", "Wait, don't send it.", true),
    ] { check((SendRule.held(request, said: said) != nil) == waits, "their last words count: \(request) / \(said)") }
    check(
        SendRule.held("Yes, put it in the email", reply: "It is ready. Should I send it?") == nil
            && SendRule.held("Oui, vas-y", reply: "Dois-je l'envoyer ?") == nil, "a yes to “should I send it?” sends")
    for (name, sends) in [
        ("Send button", true), ("Send button (blue circle with arrow)", true), ("Envoyer", true), ("paper plane icon", true),
        ("Small arrow next to Send", false), ("Schedule send", false), ("Sent folder", false), ("Message field", false),
    ] { check(SendRule.sends(name, words: nil) == sends, "a click on \(name)") }
    check(SendRule.sends("Small arrow next to Send", words: nil, control: ["Send"]), "the control that macOS reports settles it")
    check(!SendRule.sends("Small arrow next to Send", words: nil, control: ["More send options"]), "and lets the menu open")

    // What Holo is told. Nothing reaches the Mac.
    let agent = Agent()
    agent.withoutPointer = { _ in nil }
    agent.settings.hybridControls = false
    agent.settings.judgeRisky = false
    agent.asks.standIn = { _ in true }  // the user agrees to every question (ActionGuard)
    agent.executor.refusal = { _ in "a self-test" }
    agent.windowInFront = { "Google Chrome Inbox - Mail" }
    let screen = Frame(jpeg: Data(), pixelSize: CGSize(width: 1000, height: 1000), bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), displayID: 0)
    let draft = "Write to Karim that the laptop works, but don't send it."
    func told(_ name: String, _ arguments: String, _ request: String) async -> String {
        await agent.result(of: .init(id: "1", name: name, arguments: arguments), request: request, frame: screen) ?? ""
    }
    let send = #"{"element": "Send button", "x": 500, "y": 500}"#
    let prepared = await told("click", send, draft), delayed = await told("click", send, "Email Karim that it works, and send it tomorrow at 9")
    check(prepared.contains("to prepare this message") && delayed.contains("leave later"), "neither leaves with a click: \(prepared) \(delayed)")
    let wanted = await told("click", send, "Email Karim that it works")
    check(!wanted.contains("Not clicked"), "one they asked for does: \(wanted)")
    let keys = await told("hotkey", #"{"keys": "cmd+enter"}"#, draft)
    check(keys.hasPrefix("✗ Not pressed"), "command-return waits in a mail window: \(keys)")
    let written = await told("write", #"{"element": "Message Karim", "x": 500, "y": 900, "text": "It works", "submit": true}"#, draft)
    check(written.hasPrefix("✗ Not typed"), "and so does a message written with submit: \(written)")
    agent.windowInFront = { "Google Calendar" }
    let invited = await told("click", send, draft)
    check(!invited.contains("Not clicked"), "a calendar's Send is an invitation: \(invited)")
}
