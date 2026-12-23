import Foundation
@testable import DiveKit

// Answers were reports of 100 to 300 words, and some never showed ("Sum up my unread emails"): 22 Dec.
@MainActor func spokenAnswerChecks() async {
    let brief = [
        "How is my next week agenda?", "Give me an overview of the rest of my week.", "Sum up my unread emails.", "Can you summarize this page?",
        "What time does my train to Lyon leave?", "Give me the gist of this policy.", "Comment s'annonce ma semaine prochaine ?",
        "Fais-moi un point sur ma semaine.", "Tu peux me résumer cette page ?", "Est-ce que je suis libre jeudi matin",
        "C'est quoi mon programme de vendredi ?",
        "Où est mon prochain rendez-vous ?", "Quand part mon train ?", "Raconte-moi ce qui s'est passé", "Résumez cette page",
        "Dis-moi à quelle heure part mon train", "Tu peux me dire quand part mon train",
    ]
    for request in brief {
        check(Agent.isAnswerRequest(request) && SpokenAnswer.note(for: request) == SpokenAnswer.brief, "a short answer, and it is shown: \(request)")
    }
    let complete = [
        "Read me everything I have on Thursday, with the times.", "Yes, give me all the details.", "Oui, donne-moi tous les détails.",
        "Read me the whole email about the water, word for word.", "What are the sign-ups for each region?", "Lis-moi le mail de Julien en entier.",
    ]
    for request in complete {
        check(Agent.isAnswerRequest(request) && SpokenAnswer.note(for: request) == SpokenAnswer.complete, "the whole answer, and it is shown: \(request)")
    }
    let actions = [
        "Open my calendar", "Ouvre mon agenda", "Do they have oat milk? If they do, put two in my cart and tell me what it costs.",
        "Tu peux commander ce qu'il y a sur cette liste ?", "Rappelle-moi d'appeler la banque jeudi", "Yes, go ahead.", "Oui, envoie-le.",
        "Puis-tu programmer l'envoi de mon message à Sophie pour ce soir ?",
        "Pourquoi mes chansons passent dans le désordre ? Je veux les écouter dans l'ordre.",
        "Quand je claque des doigts, clique sur envoyer.", "Send Paul the summary", "I'm taking Friday off. Can you put that in my calendar, all day?",
    ]
    for request in actions { check(SpokenAnswer.note(for: request) == nil, "no note on an action: \(request)") }
    // Asking and acting at once: as before, the screen is checked at the end and the note stays out.
    let both = [
        "Read my emails and star the important ones", "Lis mes mails et mets les urgents de côté", "Résume ce rapport et imprime-le pour lundi",
        "Give me an overview of this post and comment 'Great info!'", "Sum up my messages but mute the notifications", "Comment on Paul's doc",
        "Comment on the second paragraph that the numbers look right", "Read the comments on my post and thank people for their support",
        "Sum up the meeting in an email to the team", "Fais-moi un résumé dans un nouveau document", "List my bike for sale on Vinted",
        "Liste-moi les tâches et classe-les par priorité", "Read out my to-do list and check off what is done", "Lis la playlist du matin",
        "Explique-le à Paul", "Donne-moi l'itinéraire pour la gare", "Résume ça à Paul", "Ouvre le mail et explique-le à Paul",
        "Tu peux me résumer ce rapport et l'imprimer",
    ]
    for request in both {
        check(!Agent.isAnswerRequest(request) && SpokenAnswer.note(for: request) == nil, "it may act, so it stays checked: \(request)")
    }
    check(Agent.isAnswerRequest("Comment on fait pour partager ce document"), "the French comment asks")
    check(!Agent.isAnswerRequest("Rappelle-moi d'appeler la banque jeudi") && !Agent.isAnswerRequest("Ouvre mon agenda"), "French actions ask for no text")
    check(
        SpokenAnswer.afterReading("Summarize this page.").contains("as short as before")
            && SpokenAnswer.afterReading("Read me the whole page.").contains("everything"),
        "after the part off the screen, a summary stays short")
    // "Summarize my latest emails" took 11 s: a good answer was ready after 1.4 s, then refused twice to read further down.
    let firstScreen = [
        "Summarize my latest emails.", "Read me the last messages.", "What's new in my inbox?", "What's in my email inbox?",
        "Give me the gist of my recent text messages.", "Um, summarize my, uh, latest emails.", "Summarize my emails in two sentences.",
        "Résume-moi mes derniers mails.", "Dis-moi ce qu'il y a dans ma boîte de réception.", "Quoi de neuf dans mes messages ?",
    ]
    for request in firstScreen {
        check(
            SpokenAnswer.isFirstScreenEnough(request) && SpokenAnswer.note(for: request)?.contains(SpokenAnswer.urgentFirst) == true,
            "the list on the screen is enough, what is urgent first: \(request)")
    }
    for request in ["Summarize my last 5 emails", "Read me my last three messages.", "Lis-moi mes trois derniers mails."] {
        check(
            SpokenAnswer.isFirstScreenEnough(request) && SpokenAnswer.note(for: request)?.contains(SpokenAnswer.urgentFirst) == false,
            "the list on the screen is enough, and these are the ones to read: \(request)")
    }
    let readOn = [
        "Summarize all my emails.", "Summarize my emails, all of them.", "Read me the whole inbox.", "Summarize my entire inbox.",
        "Summarize my messages this week", "Summarize my emails since yesterday", "Summarize my last twenty emails.", "Summarize my last 25 emails",
        "Summarize my unread messages.", "Summarize my important emails", "Summarize my emails from Paul.", "Read me my latest email.",
        "What does my last message say?", "Summarize this conversation.", "Summarize this page", "What does this article say?",
        "Summarize my latest emails about the budget.", "Summarize my latest emails and reply to Paul.", "Archive my latest emails.",
        "Résume-moi tous mes messages", "Résume mes 12 derniers mails", "Lis-moi mon dernier mail.", "Résume-moi mes mails d'aujourd'hui.",
    ]
    for request in readOn {
        check(
            !SpokenAnswer.isFirstScreenEnough(request) && SpokenAnswer.note(for: request)?.contains(SpokenAnswer.urgentFirst) != true,
            "the rest is read first: \(request)")
    }
    for request in [
        "Summarize my latest messages.", "What did my chats say today?", "Read me my last three messages.", "Résume mes conversations.",
        "Quoi de neuf dans mes messages ?",
    ] {
        check(SpokenAnswer.note(for: request)?.hasSuffix(SpokenAnswer.wholeList) == true, "messages already read count too: \(request)")
    }
    let otherwise = [
        "Summarize my unread messages.", "Read me my new messages.", "Lis-moi mes nouveaux messages.", "Résume mes messages non lus.",
        "Summarize my latest emails.", "Sum up my email messages.", "Résume les messages de ma boîte mail.", "What do the messages in my inbox say?",
        "What does this message say?", "How is my week?", "Read me all my messages.",
    ]
    for request in otherwise {
        check(SpokenAnswer.note(for: request)?.contains(SpokenAnswer.wholeList) == false, "no word about the filter: \(request)")
    }
    // "Do you want the rest?", "yes": the items below the screen came in 6 of 40 runs, and without a question at the end the app showed nothing.
    func said(_ request: String, _ reply: String) -> [Message] {
        [
            .user("The user says: \(request)\n(Notes: be brief)"),
            .assistant("", calls: [.init(id: "a", name: "answer", arguments: "{\"content\":\"\(reply)\"}")]), .tool("a", "ok"),
        ]
    }
    let latest = "Summarize my latest emails.", offer = "Paul needs the contract by 5 pm. Do you want the rest?", mails = "Résume-moi mes derniers mails."
    let goesOn = [
        ("Yes.", latest, offer), ("Yes please, the rest", latest, offer), ("Go on", "What's in my inbox?", "Paul wrote. Shall I continue?"),
        ("Oui, lis-moi la suite.", mails, "Paul a écrit. Tu veux que je continue ?"),
        ("Vas-y", "Résume mes messages.", "Paul a écrit. Je te lis les autres ?"),
        ("Oui, les autres aussi", "Résume ma boîte de réception.", "Paul a écrit. Tu veux que je détaille le reste ?"),
    ]
    for (yes, request, reply) in goesOn { check(SpokenAnswer.asksForRest(yes, after: said(request, reply)), "the rest is asked for: \(yes), after \(reply)") }
    let not = [
        ("No, thanks.", latest, offer), ("Yes, and reply to Paul", latest, offer), ("What about tomorrow?", latest, offer),
        ("Yes.", latest, "Do you want me to archive the others?"),
        ("Yes.", latest, "Paul needs the contract by 5 pm."), ("Yes.", latest, "Do you want me to open Paul's email?"),
        ("Yes.", "Send this email to Paul.", "Sent. Shall I go on with the others?"),
        ("Yes.", "How is my week?", "Two meetings. Do you want the rest?"), ("Oui.", mails, "Paul a écrit. Tu veux que je réponde aux autres ?"),
    ]
    for (yes, request, reply) in not { check(!SpokenAnswer.asksForRest(yes, after: said(request, reply)), "not a yes to the rest: \(yes), after \(reply)") }
    check(!SpokenAnswer.asksForRest("Yes.", after: []), "nothing was offered")
    // The rest of a page or a week is shown too, without the note about lists.
    check(SpokenAnswer.offered("Yes.", after: said("How is my week?", "Two meetings. Do you want the rest?")) == "How is my week?", "the rest of a week")
    check(SpokenAnswer.offered("Yes.", after: said(latest, "Do you want me to archive the others?")) == nil, "an action is no rest of an answer")
    var policy = ReplyPolicy("Yes.")
    let more = "Marie needs your signature today."
    check(policy.completion(more) == .completed, "a yes alone asks for no text")
    policy.showAnswer()
    check(policy.completion(more) == .finished(more), "the rest is shown")
}
