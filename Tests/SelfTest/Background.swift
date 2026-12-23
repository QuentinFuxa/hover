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
            "Mets ce fichier dans la fenêtre actuelle en fond", "Write “a title” in the background",
        ] {
            check(BackgroundRequest(words)?.text == words, "background request retained for resume: \(words)")
        }
        for words in [
            "Open a new tab", "Search for a new background", "Change the background color",
            "Type “in the background”", "Search for 'in the background'", "Tape « en fond » ici", "Type the words in the background",
            "What is in the background of this picture?", "What's running in the background?",
            "Play some music in the background", "Mets du jazz en fond", "Mets cette photo en fond d’écran",
            "Do not run in the background", "Don't look this up in the background", "Pas en arrière-plan",
            "Ouvre Notes mais pas en fond", "Open Notes\n(Before this, the user had asked: \"\(search)\")",
        ] {
            check(BackgroundRequest(words) == nil, "no implicit mode switch: \(words)")
        }
        func route(_ text: String, _ arguments: String, tool: String = "background_target") throws -> BackgroundRequest.Route {
            guard let request = BackgroundRequest(text) else { throw BackgroundRequest.unclear }
            return try request.parse(.init(id: "1", name: tool, arguments: arguments))
        }
        let web = try route(search, #"{"target":"web","app":"","report":true}"#)
        check(
            web.destination == .web && ReplyPolicy(search, requestedReport: web.report).completion("Result") == .finished("Result"),
            "background research surfaces the result")
        let action = "Open Notes in the background"
        let named = try route(action, #"{"target":"app","app":"Notes","report":false}"#)
        check(
            named.destination == .app("Notes") && ReplyPolicy(action, requestedReport: named.report).completion("Done") == .completed,
            "simple actions stay silent")
        let current = try route("Read this window in the background", #"{"target":"current","app":"","report":true}"#)
        check(current.destination == .current, "reference to current window")
        for invalid in [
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
        for tool in ["open_app", "copy_part", "copy_region", "look_at_display", "drag_and_drop", "point_at", "move_to", "draw_diagram", "pixel_art", "unknown"]
        {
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
