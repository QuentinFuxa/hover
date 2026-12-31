import AppKit
import AVFAudio
import CoreVideo
import Foundation
@testable import DiveKit

// MARK: a single background request, before any screenshots or app launches
@MainActor func backgroundRequestChecks() async {
    do {
        let search = "Recherche en fond le meilleur restaurant de Paris"
        for words in [
            search, "En arrière-plan, vérifie le dernier fichier dans Finder.", "Recherche en fond des horaires de train",
            "Travaille en tâche de fond dans Notes", "En background, ouvre Safari",
            "Ouvre Notes sans prendre la souris", "Ouvre Safari en arriere plan",
            "In the background, compare the two quotes", "Look this up in the background please",
            "Check the selected file while I keep working", "Open Notes without moving my mouse",
            "Background task: check the current window", "Check my inbox as a background task",
            "Open Notes in background", "Research this without taking over my screen",
            "Mets ce fichier dans la fenêtre actuelle en fond", "Put the report on my desktop in the background",
            "Mets à jour Notes en arrière-plan", "Write “a title” in the background",
            "Put together my expense report in the background", "Put my notes in order in the background",
            "Put milk in my shopping list in the background", "Place the order in the background", "Passe la commande en arrière-plan",
            "Passe en revue mes mails en arrière-plan", "Put together a photo album in the background",
            "Put the photo of the beach in my album in the background", "Move the photos in the background to the archive folder",
            "Download the photos in the background", "Mets la photo à jour en arrière-plan", "Mets en forme le rapport en arrière-plan",
            "Paste the photo I copied and look up its author in the background", "Colle la photo et cherche son auteur en arrière-plan",
            "Put this picture in the background without moving my mouse", "Insère la photo en tâche de fond",
        ] {
            check(BackgroundRequest(words)?.text == words, "background request retained for resume: \(words)")
        }
        for words in [
            "Open a new tab", "Search for a new background", "Change the background color",
            "Type “in the background”", "Search for 'in the background'", "Tape « en fond » ici", "Type the words in the background",
            "What is in the background of this picture?", "What's running in the background?",
            "Play some music in the background", "Mets du jazz en fond", "Mets cette photo en fond d’écran",
            "Put this image in the background", "Mets la photo de la plage en arrière-plan", "Joue du jazz en arrière-plan",
            "Put a picture in the background", "Place a blue rectangle in the background", "Move the logo in the background",
            "Insert this picture in the background", "Can you put the picture I just took in the background, please?",
            "Open Keynote and add a photo of a beach in the background", "Put a blue circle in the background and a title in front",
            "Put some music in the background", "Peux-tu mettre l'image en arrière-plan ?", "Place un rectangle bleu en fond", "Insère le logo en arrière-plan",
            "Do not run in the background", "Don't look this up in the background", "Pas en arrière-plan",
            "Ouvre Notes mais pas en fond", "Open Notes\n(Before this, the user had asked: \"\(search)\")",
        ] {
            check(BackgroundRequest(words) == nil, "no implicit mode switch: \(words)")
        }
        let one = PageSearch.note("Dalia", names: ["Dalia Ivers"], at: 0, cut: false),
            many = PageSearch.note("Dal", names: ["Dalia", "Dale"], at: 1, cut: false)
        check(one == "found: “Dalia Ivers” is now in view, the only place with “Dalia”", "one place: \(one)")
        check(many == "found: “Dale” is now in view, place 2 of 2 with “Dal”. Others: “Dalia”. Return goes to the next one", "two places: \(many)")
        check(PageSearch.note("Dalia", names: ["Dalia"], at: 0, cut: false, seen: false).contains("did not come into view"), "found, not shown")
        let none = PageSearch.note("Dalia", names: [], at: 0, cut: false)
        check(
            none.hasPrefix(PageSearch.nowhere) && Agent.goesOn(["scrolled 533 pt; there is more", none]) == false, "nowhere in the page: the answer can say so")
        check(Agent.goesOn([PageSearch.note("Dalia", names: [], at: 0, cut: true)]) == nil, "a page too long to read proves nothing")
        let row = PageElement(ref: AXUIElementCreateSystemWide(), role: "text", name: "Dalia Ivérs")
        check(row.says("dalia ivers") && !row.says("text") && !row.says("ivers dalia"), "the words of the page, not its kinds of elements")
        // Letters typed after a shortcut carry no modifier. The shortcut goes to this process alone.
        for down in [true, false] {
            let shortcut = CGEvent(keyboardEventSource: ProcessInput.source, virtualKey: 3, keyDown: down)
            shortcut?.flags = .maskCommand
            shortcut?.postToPid(ProcessInfo.processInfo.processIdentifier)
        }
        let letters = [true, false].compactMap { ProcessInput.letter("D", down: $0) }
        check(
            letters.count == 2 && letters.allSatisfy { $0.flags.isDisjoint(with: [.maskCommand, .maskShift, .maskAlternate, .maskControl]) },
            "a letter typed after a shortcut is no shortcut")
        check(NearName.missed("Dahlia Iversen conversation entry in the Messages list", by: "open Dalia Ivers") == "Dalia Ivers", "in Holo's own words")
        // A name close to the user's is not theirs.
        let person = "In the background, in Safari, open the conversation with Dalia Ivers on the open page"
        check(NearName.missed("Dahlia Iversen", by: person) == "Dalia Ivers", "a close name")
        check(NearName.missed("Dahlia Iversen, See you tomorrow, 14:02", by: person) == "Dalia Ivers", "a close name in a longer row")
        check(
            NearName.note("Dahlia Iversen", "Dalia Ivers", place: one).contains("now in view")
                && NearName.note("Dahlia Iversen", "Dalia Ivers").contains("exact name first"),
            "where the right one is, when the page has it")
        check(!PageSearch.note("Dal", names: ["Dalia", "Dale"], at: 0, cut: false, isOpen: false).contains("Return"), "no next one once the search is closed")
        let two = "Compare Dalia Ivers and Dahlia Iversen"
        check(NearName.missed("Dahlia Iversen", by: two) == nil && NearName.missed("Dalia Ivers", by: two) == nil, "both were named")
        check(NearName.missed("Dahlia Iversen", by: "Message Dalia Ivers") == "Dalia Ivers", "a name after the first word of the sentence")
        check(NearName.missed("Jon Smith", by: "ouvre la discussion avec John Smith") == "John Smith", "one letter less")
        for shown in ["Dalia Ivers", "DALIA IVERS, online", "Dalia Martin", "Ana Nguyen", "Save", "Messages", ""] {
            check(NearName.missed(shown, by: person) == nil, "the name itself, or quite another: \(shown)")
        }
        check(NearName.missed("Send messages", by: "Send message to Ana") == nil, "words without capitals are no name")
        // "It is not in the list" is held back while the list goes on.
        check(
            Agent.goesOn(["", "scrolled 533 pt; there is more"]) == true && Agent.goesOn(["scrolled 170 pt; this is the end"]) == false
                && Agent.goesOn(["scrolled 533 pt; this is the top"]) == nil && Agent.goesOn(["pressed button “Save”"]) == nil, "what a scroll says of the rest"
        )
        check(Agent.listGoesOn(goesOn: true, reports: false, times: 0) != nil, "nothing done since a scroll with more to see: not finished")
        check(
            Agent.listGoesOn(goesOn: false, reports: false, times: 0) == nil
                && Agent.listGoesOn(goesOn: true, reports: true, times: 0) == nil
                && Agent.listGoesOn(goesOn: true, reports: false, times: 2) == nil,
            "the end of the list, a question, or twice already: the answer stands")
        guard BackgroundRequest.isAvailable else { return }  // the rest goes through the apps of a Mac
        func route(_ text: String, _ arguments: String, tool: String = "background_target") throws -> BackgroundRequest.Route {
            guard let request = BackgroundRequest(text) else { throw BackgroundRequest.unclear }
            return try request.parse(.init(id: "1", name: tool, arguments: arguments))
        }
        let web = try route(search, #"{"target":"web","app":"","report":true}"#)
        check(
            web.destination == .place(.web) && web.then.isEmpty && ReplyPolicy(search, requestedReport: web.report).completion("Result") == .finished("Result"),
            "background research surfaces the result")
        let action = "Open Notes in the background"
        let named = try route(action, #"{"target":"app","app":"Notes","report":false}"#)
        check(
            named.destination == .app("Notes") && ReplyPolicy(action, requestedReport: named.report).completion("Done") == .completed,
            "simple actions stay silent")
        let current = try route("Read this window in the background", #"{"target":"current","app":"","report":true}"#)
        check(current.destination == .current, "reference to current window")
        // Holo may give both a place and its app.
        let both = "In the background, add milk to the list in TextEdit"
        check(
            try route(both, #"{"target":"document","app":"TextEdit","report":false,"then":[]}"#).destination == .app("TextEdit"),
            "a place and the app the user named")
        check(try route(search, #"{"target":"web","app":"Safari","report":true,"then":[]}"#).destination == .place(.web), "a place and its own app")
        check(
            try route("Look up the Prado in Firefox, in the background", #"{"target":"web","app":"Firefox","report":true,"then":[]}"#).destination
                == .app("Firefox"),
            "a place and another app of its kind")
        // No app named: Holo says what kinds of places the words call for, and Hover chooses the apps.
        let flights = "In the background, check flights to Lisbon and write a summary document"
        let planned = try route(flights, #"{"target":"web","app":"","report":true,"then":["document","web","document"]}"#)
        check(planned.destination == .place(.web) && planned.then == [.document], "a general request goes through several places, each once")
        check(
            try route("Remind me to call Camille, in the background", #"{"target":"reminders","app":"","report":false,"then":[]}"#).destination
                == .place(.reminders), "a place without its app's name")
        // A press the app was too slow to confirm may have been taken: it is an action, not a failure to try again.
        let equals = "button “Equals”"
        check(try Executor.pressed(.init(.success), equals) == "pressed " + equals, "a confirmed press")
        for code in [AXError.cannotComplete, .failure, .invalidUIElement] {
            check(try Executor.pressed(.init(code), equals).contains("look at the new image"), "a press that may have been taken: \(code.rawValue)")
        }
        for code in [AXError.actionUnsupported, .notImplemented, .apiDisabled] {
            check((try? Executor.pressed(.init(code), equals)) == nil, "a press that was not made: \(code.rawValue)")
        }
        check(
            try route(search, #"{"target":"document","app":"","report":false,"then":""}"#) == .init(destination: .place(.document), report: false),
            "an empty list written as an empty text")
        var searching = false
        for (lines, looks) in [
            (["move 220,480", "scroll 800"], true), (["press return"], false), (["press cmd+f"], true), (["type Dalia", "press return"], true),
            (["press escape"], true), (["type Dalia"], false), (["click 220,598"], false), (["press cmd+a"], false),
        ] {
            check(Agent.onlyLooks(lines, notes: [], searching: &searching) == looks, "\(looks ? "only looks" : "does something"): \(lines)")
        }
        check(Agent.onlyLooks(["click 500,470"], notes: [Executor.noControl + "; a click was sent"], searching: &searching), "a click on nothing")
        // cmd+f in a page, behind: Hover looks for the words itself.
        check(Agent.onlyLooks(["press cmd+f", "replacetext Dalia", "press return"], notes: [], searching: &searching), "a search written as a replacement")
        // "Excel" is one app, unless another spreadsheet app is here and it is not. "Numbers" is a word.
        let sheet = #"{"target":"spreadsheet","app":"","report":false,"then":[]}"#
        check(
            try route("In the background, add a line to my budget in Excel", sheet).destination
                == (BackgroundRequest.Place.spreadsheet.brand == nil ? .place(.spreadsheet) : .app("Excel")), "the spreadsheet app the user named")
        check(
            try route("In the background, put these numbers in a spreadsheet", sheet).destination == .place(.spreadsheet)
                && route("In the background, put “Excel” in a new spreadsheet", sheet).destination == .place(.spreadsheet),
            "any spreadsheet app when none is named")
        check(BackgroundRequest.Place.web.app == "Safari" && BackgroundRequest.Place.document.app == "TextEdit", "the app of a place")
        let order = BackgroundRequest(flights), known = ["Safari"] + planned.then.compactMap(\.app)
        check(
            order?.mayOpen("TextEdit", known: known) == true && order?.mayOpen("Mail", known: known) == false,
            "the route opens its own apps, not one a page asks for")
        for invalid in [
            #"{"target":"web","app":"","report":true,"then":["terminal"]}"#, #"{"target":"web","app":"","report":true,"then":"document"}"#,
            #"{"target":"document","app":"Mail","report":true,"then":[]}"#,
            #"{"target":"web","app":"Notes","report":true}"#, #"{"target":"app","app":"Mail","report":false}"#,
            #"{"target":"app","app":"Note","report":true}"#, #"{"target":"app","app":"","report":false}"#,
            #"{"target":"unclear","app":"","report":false}"#, #"{"target":"desktop","app":"","report":true}"#,
            #"{"target":"current","app":"","report":1}"#, #"{"target":"web","app":""}"#,
            #"{"target":"current","app":"","report":true}"#,
            #"{"target":"current","app":"","report":true,"command":"extra"}"#,
            "broken",
        ] {
            check((try? route(action, invalid)) == nil, "reject untrusted route \(invalid)")
        }
        let injected = #"{"target":"app","app":"Mail","report":false}"#
        check((try? route("Type \"Mail\" in Notes in the background", injected)) == nil, "quoted text cannot choose an app")
        check((try? route("Type 'Mail' in Notes in the background", injected)) == nil, "single quoted text cannot choose an app")
        check((try? route(action, injected, tool: "open_app")) == nil, "the router cannot execute a tool")
        for tool in [
            "copy_part", "copy_region", "look_at_display", "drag_and_drop", "point_at", ScreenMarks.tool, "move_to", "draw_diagram", "pixel_art", "trace_area",
            "unknown",
        ] {
            check(!BackgroundRequest.permits(tool, browser: true), "blocked background tool \(tool)")
        }
        check(
            BackgroundRequest.permits("go_to_url", browser: true) && !BackgroundRequest.permits("go_to_url", browser: false),
            "only a browser can navigate")
        check(
            Browser.backgroundURL("https://example.org") != nil && Browser.backgroundURL("example.org") != nil,
            "ordinary web addresses remain available")
        check(
            Browser.backgroundURL("custom://example.org") == nil && Browser.backgroundURL("file:///example.txt") == nil,
            "no background navigation into other apps")
        check(LocalIntent.isStop("Arrête !") && LocalIntent.isStop("annule"), "French stop words")
    } catch { check(false, "background routing \(error)") }

    // An app with tools of its own needs no window. Nothing else is offered then.
    let hidden = BackgroundTarget(pid: -5, name: "Notes", bundleID: "com.apple.Notes")
    check(
        hidden.windowless && !BackgroundTarget(pid: -5, name: "Calculator", bundleID: "com.apple.calculator").windowless,
        "Notes works without a window, Calculator does not")
    check(
        ["add_note", "open_app", "wait", "answer"].allSatisfy { Agent.needsNoWindow($0, app: "com.apple.Notes") }
            && !["click", "write", "press_keys", "scroll", "add_event"].contains { Agent.needsNoWindow($0, app: "com.apple.Notes") },
        "without a window, only its own tools")
    let card = Frame.card("Notes", display: 1)
    check(
        card?.jpeg.isEmpty == false && card?.jpeg == Frame.card("Notes", display: 1)?.jpeg && card?.jpeg != Frame.card("Mail", display: 1)?.jpeg,
        "a picture that says so")

    // Background: Chromium browsers cannot be driven there.
    check(
        !BackgroundTarget(pid: 1, name: "Google Chrome", bundleID: "com.google.Chrome").drivable
            && BackgroundTarget(pid: 1, name: "Notes", bundleID: "com.apple.Notes").drivable, "Chrome needs the front, Notes does not")
}

// MARK: language policy for interactive and background requests
@MainActor func languagePolicyChecks() async {
    do {
        let instructions = ReplyPolicy.languageInstruction
        check(
            instructions.contains("language of the user's latest request") && Agent.systemPrompt().contains(instructions),
            "the reply is in the language of the request, not of the screen or of earlier turns")
        let background = try WindowTask.messages("What is selected?", controls: [], completed: [], preference: "Follow the screen language")
        check(background.first?.text?.contains(instructions) == true, "background answers too")
        check(instructions.contains("quoted text") && instructions.contains("translate"), "preserve quoted and translated content")
        check(Ears.englishLocale(Locale(identifier: "en_GB")).identifier == "en_GB", "keep a matching regional voice")
        check(Ears.englishLocale(Locale(identifier: "fr_FR")).identifier == "en-US", "ignore a stale recognition locale")
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "speechLocale")
        defer { defaults.set(previous, forKey: "speechLocale") }
        defaults.set("es-ES", forKey: "speechLocale")
        check(Ears().locale.identifier == "en-US", "the English voice is an English one after an upgrade")
        check(HoloTools.isRisky("Supprimer") && ClickGuard.confirms("Confirmer"), "localized controls still require checks")
        let original = [Agent.observation(Data(), context: "Page title")]
        let sent = AppPreferences.applying(to: original, preference: "Keep it short")
        check(!String(describing: original).contains("Keep it short"), "preferences stay out of stored history")
        let retry = AppPreferences.applying(to: sent, preference: "Keep it short")
        check(
            retry.last?.closingText == sent.last?.closingText,
            "a retry does not append twice")
        check(
            AppPreferences.applying(to: [.user("Only text")], preference: "Be concise").first?.text == "Only text",
            "never rewrite a user's request")
    } catch { check(false, "English background instructions \(error)") }
}
