import AppKit
import Foundation
@testable import DiveKit

// MARK: CAPTCHAs and "verify you are human" pages are for the user

func humanCheckWords() {
    let toggle = "AXCheckBox"
    for (label, role) in [
        ("I'm not a robot", toggle), ("I’m not a robot", ""), ("l'm not a robot", ""), ("I'm not a robot checkbox", ""),
        ("checkbox next to “I'm not a robot”", ""), ("I'm not a robot checkbox in the contact form", ""), ("I'm not a robot reCAPTCHA Privacy - Terms", ""),
        ("Verify you are human", toggle), ("Verify you are human checkbox", ""), ("Confirm that you're not a robot", ""), ("I am human", ""),
        ("Je ne suis pas un robot", toggle), ("case à cocher « Je ne suis pas un robot »", ""), ("Je suis humain", ""),
        ("Vérifiez que vous êtes humain", ""), ("Verifiez que vous étes un humain", toggle), ("Confirmez que vous n’êtes pas un robot", ""),
        ("hCaptcha checkbox. Select in order to trigger the challenge", toggle), ("Widget containing a Cloudflare security challenge", "AXGroup"),
        ("Cloudflare checkbox", ""), ("Turnstile widget", ""), ("reCAPTCHA checkbox", ""), ("captcha image", ""), ("Captcha", "AXTextField"),
        ("DataDome CAPTCHA checkbox", ""),
        ("Captcha code field", ""), ("I Am Human", toggle),
    ] { check(HumanCheck.isBox(label, role: role), "only the user ticks “\(label)” \(role)") }
    for (label, role) in [
        ("I accept the terms", toggle), ("Remember me", toggle), ("checkbox", ""), ("Security alerts checkbox", ""), ("Human resources", toggle),
        ("Ressources humaines", toggle), ("I am a human resources manager", toggle), ("Notify me when a human replies", toggle),
        ("Parler à un humain", "AXButton"), ("Robot vacuum cleaners", toggle), ("Robot de cuisine", toggle), ("Allow robots to index this page", toggle),
        ("Enable reCAPTCHA on this form", toggle), ("Show the “I'm not a robot” box to visitors", toggle), ("reCAPTCHA", toggle),
        ("Require commenters to verify they are human", toggle), ("Verify your email", "AXButton"), ("Verify", "AXButton"), ("I, Robot", ""),
        ("I Am Not a Robot", ""), ("I'm Not a Robot song by MARINA", ""), ("What does the “I'm not a robot” box do?", ""), ("I'm not a robot", "AXLink"),
        ("reCAPTCHA privacy", "AXLink"), ("Turnstile", ""), ("", toggle),
    ] { check(!HumanCheck.isBox(label, role: role), "an ordinary control: “\(label)” \(role)") }
    check(HumanCheck.asksForTitle("Play I'm Not a Robot by Marina") && !HumanCheck.isBox("I'm not a robot", title: true), "a song the user asked for")
    check(
        !HumanCheck.asksForTitle("Tick the I'm not a robot box") && !HumanCheck.asksForTitle("Coche la case je ne suis pas un robot")
            && HumanCheck.isBox("I'm not a robot checkbox", title: true), "a request to tick the box changes nothing")

    // Its square is on the left of the words; the rows above and below are other boxes.
    func line(_ text: String, y: Double) -> WorkingMemory.Line { .init(text: text, box: CGRect(x: 420, y: y, width: 110, height: 20)) }
    let form = [line("Send me offers", y: 400), line("I'm not a robot", y: 430), line("I accept the terms", y: 460)]
    check(HumanCheck.isOnBox(395, 440, in: form) && HumanCheck.isOnBox(470, 432, in: form), "the square or the words")
    check(
        ![(395.0, 410.0), (395, 470), (200, 440), (700, 440)].contains { HumanCheck.isOnBox($0.0, $0.1, in: form) },
        "not the other rows, nor what is far away")

    let copied = [line("Type the letters of the picture", y: 400), line("Comments", y: 620)]
    check(HumanCheck.isUnderLetters(470, 560, in: copied), "the field of the letters to copy, whatever its name")
    check(![(470.0, 380.0), (470, 650), (900, 560)].contains { HumanCheck.isUnderLetters($0.0, $0.1, in: copied) }, "no other field")

    // In a narrow box the sentence takes two lines, with the maker's name read between them.
    func narrow(_ first: String, _ second: String, left: Double = 246) -> [WorkingMemory.Line] {
        HumanCheck.joined([
            .init(text: first, box: CGRect(x: 245, y: 434, width: 94, height: 20)), .init(text: "Filtrel", box: CGRect(x: 368, y: 435, width: 37, height: 17)),
            .init(text: "Confidentialité", box: CGRect(x: 359, y: 452, width: 55, height: 14)),
            .init(text: second, box: CGRect(x: left, y: 462, width: 67, height: 17)),
        ])
    }
    let two = narrow("Vérifiez que vous", "êtes humain")
    check(HumanCheck.find(in: two.map(\.text)) == .box && HumanCheck.isOnBox(215, 457, in: two), "a sentence on two lines, and its square")
    check(HumanCheck.find(in: narrow("Je ne suis pas un", "robot").map(\.text)) == .box, "the other sentence")
    check(
        HumanCheck.find(in: narrow("Je ne suis pas un", "robot", left: 400).map(\.text)) == nil
            && HumanCheck.find(in: narrow("Vérifiez que vous", "avez reçu l’email").map(\.text)) == nil, "not two texts side by side, nor another sentence")

    check(HumanCheck.ticks(["press space"]) && HumanCheck.ticks(["press tab", "wait 50", "press return"]), "keys that tick a box")
    check(
        ![["press return"], ["press tab"], ["press down", "press space"], ["type hello", "press space"], ["press cmd+space"], []]
            .contains(where: HumanCheck.ticks), "other keys")
}

func humanCheckPages() {
    for (lines, kind) in [
        (["shop.example", "Verify you are human by completing the action below.", "Verify you are human", "CLOUDFLARE"], .page),
        (["shop.example", "Performing security verification", "Verify you are human", "Ray ID: 9b1c"], .page),
        (["Vérifiez que vous êtes humain en effectuant", "l'action ci-dessous.", "Vérifiez que vous êtes humain"], .page),
        (["About this page", "Our systems have detected unusual traffic from your computer network.", "I'm not a robot", "reCAPTCHA"], .page),
        (["Nos systèmes ont détecté un trafic exceptionnel sur votre réseau informatique.", "Je ne suis pas un robot"], .page),
        (["Let's confirm you are human", "Begin"], .page), (["Please verify you are a human to continue"], .page),
        (["Press & Hold to confirm you are", "a human (and not a bot)."], .challenge),
        (["Appuyez et maintenez pour confirmer que vous êtes humain"], .challenge),
        (["Select all images with", "bicycles", "Click verify once there are none left", "VERIFY"], .challenge),
        (["Sélectionnez toutes les images montrant", "des passages piétons", "IGNORER"], .challenge),
        (["Performing a security check", "Select all squares with", "a cat"], .challenge),
        (["To go on, show that you are not a robot", "Select all images with", "a bus"], .challenge), (["Slide right to secure your access"], .challenge),
        (["Type the characters you see in this image:"], .box), (["Saisissez les caractères que vous voyez dans cette image"], .box),
        (["Name", "Type the letters of the picture to prove you are not a robot"], .box), (["Recopiez les lettres de l’image pour continuer"], .box),
        (["Enter the code shown in your authenticator app", "Verify"], nil), (["Saisissez les chiffres reçus par SMS", "Valider"], nil),
        (["Enter the text of your message", "Next"], nil),
        (["Your name", "Your message", "I'm not a robot", "Send"], .box), (["Nom", "Je ne suis pas un robot", "Envoyer"], .box),
        // It goes away by itself.
        (["Just a moment...", "Performing security verification", "This page is displayed while the website verifies you are not a bot."], nil),
        (["Checking your browser before accessing shop.example", "Verifying you are human. This may take a few seconds."], nil),
        (["Your name", "Your message", "I accept the terms", "Send"], nil), (["Before you continue to Google", "Accept all", "Reject all"], nil),
        (["How to fix a “Verify you are human” loop", "Press and hold the power button", "Next"], nil),
        (["Some sites ask you to verify you are human to continue reading.", "Just a moment"], nil),
        (["Why do sites ask if I'm not a robot?", "Robots and humans"], nil), (["Select all images", "Next"], nil),
        (["Select all images with the Shift key", "Print"], nil), (["I Am Not a Robot", "MARINA", "Skip"], nil),
        (["Google unusual traffic from your computer network", "Help"], nil), ([], nil),
    ] as [([String], HumanCheck.Kind?)] {
        let found = HumanCheck.find(in: lines)
        check(found == kind, "\(String(describing: kind)) expected, \(String(describing: found)) found: \(lines.prefix(2))")
    }

    // Which replies wait for the user.
    func holds(
        _ kind: HumanCheck.Kind, _ tool: String?, _ lines: [String] = [], _ said: String = "", first: Bool = false, question: Bool = false,
        answered: HumanCheck.Kind? = nil
    ) -> Bool { HumanCheck.holds(kind, tool: tool, lines: lines, said: said, first: first, question: question, answered: answered) }
    check(holds(.page, "click") && holds(.page, "wait") && holds(.challenge, "answer") && holds(.page, "go_to_url"), "a whole page stops the work")
    check(holds(.page, "click", first: true) && holds(.page, "answer", first: true), "from the first step on")
    check(
        !holds(.page, "go_to_url", first: true) && !holds(.page, "press_keys", ["press cmd+t"], first: true)
            && !holds(.page, "answer", first: true, question: true), "a page left over from before: the request can go elsewhere, or be about it")
    check(!holds(.box, "write") && !holds(.box, "click") && !holds(.box, "answer", [], "Your message is ready."), "a form is filled in first")
    check(
        holds(.box, "answer", [], "The form is ready, but there is a CAPTCHA.") && holds(.box, nil, [], "Cochez « Je ne suis pas un robot » pour envoyer."),
        "then the user is asked, and the task is not over")
    check(!holds(.box, "answer", [], "Sent. You passed the CAPTCHA.", answered: .box) && holds(.page, "click", answered: .box), "once is enough")
    check(!holds(.challenge, "click", answered: .challenge), "what the user says about it decides")

    // When the user is done.
    func looks(_ start: [String], _ seen: [([String], Bool)]) -> Int? {
        var watch = HumanCheck.Watch(start)
        return seen.firstIndex { watch.passed($0.0, acted: $0.1) }
    }
    let page = ["Verify you are human by completing the action below.", "Verify you are human"], shop = ["Welcome"], form = ["Name", "I'm not a robot", "Send"]
    check(looks(page, [(page, false), (page, true), (shop, false), (shop, false)]) == 3, "the page has moved on")
    check(looks(page, [([], false), ([], false), (page, false), (shop, false), (page, false)]) == nil, "blank for a moment, or gone once: not yet")
    check(looks(form, Array(repeating: (form, false), count: 9)) == nil, "a box nobody has touched")
    check(looks(form, [(form, true)] + Array(repeating: (form, false), count: 5)) == 3, "ticked, then left alone")
    check(looks(page, [(page, true)] + Array(repeating: (page, false), count: 15)) == 11, "a page that keeps its sentence: a while later")
    let puzzle = ["Pick the animals", "Skip", "I'm not a robot"]
    check(looks(form, [(form, true)] + Array(repeating: (puzzle, false), count: 9)) == nil, "a puzzle that opened after the click is not done")
    check(looks(["Captcha"], Array(repeating: (["Captcha"], false), count: 9)) == nil, "a check known by its name alone: only after the user has acted")

    check(HumanCheck.ask("Book a table for two at the usual place").text.hasPrefix("Please"), "asked in English")
    check(
        ["Réserve une table pour deux ce soir", "Cherche un vol pour Rome demain"].allSatisfy {
            HumanCheck.ask($0).text.hasPrefix("Passez") && HumanCheck.ask($0).french
        }, "asked in French")
}

/// The real path, on pages drawn here and read by Vision.
@MainActor func humanCheckTasks() async {
    let limit = ScreenText.limit
    ScreenText.limit = 20  // the first read loads the model
    defer { ScreenText.limit = limit }
    func screen(_ lines: [(String, CGFloat)]) -> Frame {
        let w = 1280, h = 800
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        for (text, y) in lines {  // `y` on the grid
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black])
                .draw(at: NSPoint(x: 400, y: 800 - y / 1000 * 800 - 13))
        }
        NSGraphicsContext.restoreGraphicsState()
        return Frame(
            jpeg: ScreenCapture.encodeJPEG(rep.cgImage!)!, pixelSize: CGSize(width: w, height: h),
            bounds: CGRect(x: 0, y: 0, width: w, height: h), displayID: 1)
    }
    let wall = screen([("shop.example", 200), ("Verify you are human by completing the action below.", 300), ("Verify you are human", 420)])
    let shop = screen([("Welcome to the shop", 200), ("Open from 9 to 18", 300)])
    let form = screen([("Your message", 200), ("I accept the terms", 400), ("I'm not a robot", 500), ("Send", 700)])

    func agent() -> Agent {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.settings.hybridControls = false
        agent.settings.judgeRisky = false
        agent.asks.standIn = { _ in true }
        agent.settings.clickGuard = false
        agent.settings.voiceReplies = false
        agent.settings.maxSteps = 6
        agent.checkPause = 0.01
        agent.inBrowser = { true }
        return agent
    }
    func call(_ name: String, _ arguments: String) -> HoloClient.ToolCall { .init(id: name, name: name, arguments: arguments) }
    let tick = call("click", #"{"element": "checkbox", "x": 295, "y": 500}"#)

    // The guard, whatever Holo calls the box.
    do {
        let agent = agent()
        var sent: [String] = []
        agent.executor.refusal = { line in
            sent.append(line)
            return "a self-test"
        }
        for (name, arguments) in [
            ("click", #"{"element": "checkbox", "x": 295, "y": 500}"#), ("click", #"{"element": "I'm not a robot", "x": 20, "y": 20}"#),
            ("double_click", #"{"element": "the words", "x": 350, "y": 500}"#), ("press_keys", #"{"keys": ["tab", "space"]}"#),
            ("write", #"{"element": "Captcha code field", "x": 320, "y": 900, "text": "x7f"}"#),
            ("click", #"{"element": "checkbox", "x": 295, "y": 500, "hold": "shift"}"#),
            ("click", #"{"element": "the words", "x": 350, "y": 500, "hold": "cmd"}"#),
            ("double_click", #"{"element": "checkbox", "x": 295, "y": 500, "hold": "cmd+alt"}"#),
        ] {
            let told = await agent.result(of: call(name, arguments), request: "Tick the box and send my message", frame: form)
            check(told == HumanCheck.refusal && sent.isEmpty, "refused: \(name) \(arguments), told \(told ?? "nothing"), sent \(sent)")
        }
        for (name, arguments) in [
            ("click", #"{"element": "checkbox", "x": 295, "y": 400}"#), ("click", #"{"element": "Send button", "x": 330, "y": 700}"#),
        ] {
            sent = []
            let told = await agent.result(of: call(name, arguments), request: "Send my message", frame: form)
            check(told != HumanCheck.refusal && !sent.isEmpty, "an ordinary control goes: \(arguments), told \(told ?? "nothing")")
        }
    }

    /// One request: what Holo answers at each step, and what the screen shows at each look of the wait.
    func run(
        _ agent: Agent, _ request: String, on first: Frame, _ replies: [HoloClient.ToolCall], look: @escaping (Int) -> Frame
    ) async -> (outcome: Agent.Outcome, asked: [[Message]], questions: [String], looks: Int) {
        var asked: [[Message]] = [], questions: [String] = [], looks = 0
        agent.onPhase = { if case .asks(let text) = $0 { questions.append(text) } }
        agent.watched = { _, _ in
            looks += 1
            return look(looks)
        }
        let outcome = await agent.workLoop(request, gen: 0, start: 0, gate: nil, initialFrame: first, reading: .init(traits: [])) { history in
            asked.append(history)
            let reply = asked.count <= replies.count ? replies[asked.count - 1] : call("answer", #"{"content": "Too many steps."}"#)
            return AsyncThrowingStream { stream in
                stream.yield(.toolCall(reply))
                stream.finish()
            }
        }
        return (outcome, asked, questions, looks)
    }
    let hours = call("answer", #"{"content": "It is open from 9 to 18."}"#)
    for (request, question) in [("Tell me when this shop opens", "Please"), ("Dis-moi quand ce magasin ouvre", "Passez")] {
        let done = await run(agent(), request, on: wall, [tick, hours]) { $0 < 4 ? wall : shop }
        guard case .answered("It is open from 9 to 18.") = done.outcome else { check(false, "the task goes on: \(done.outcome)"); continue }
        check(done.questions.count == 1 && done.questions[0].hasPrefix(question), "asked once, in the user's language: \(done.questions)")
        check(done.looks == 5 && done.asked.count == 2, "it goes on by itself: \(done.looks) looks, \(done.asked.count) calls")
        check(done.asked[0].count == done.asked[1].count && done.asked[1].last?.closingText?.contains(HumanCheck.passed) == true, "and Holo looks again")
    }
    do {
        let agent = agent()
        let done = await run(agent, "Send my message", on: form, [tick, call("answer", #"{"content": "Ready."}"#)]) { look in
            if look == 3 { agent.executor.noteUser(.button) }
            return form
        }
        guard case .answered("Ready.") = done.outcome else { return check(false, "the form goes on: \(done.outcome)") }
        check(done.looks == 6 && done.questions.count == 1, "the box was ticked by the user: \(done.looks) looks, \(done.questions)")
        check(done.asked[1].count == done.asked[0].count + 3, "Holo reads that its click was refused: \(done.asked.map(\.count))")
    }
    do {
        let agent = agent()
        var task: Task<Agent.Outcome, Never>?
        task = Task { @MainActor in
            await run(agent, "Tell me when this shop opens", on: wall, [tick]) { look in
                if look == 2 { task?.cancel() }
                return wall
            }.outcome
        }
        if case .aborted? = await task?.value {} else { check(false, "a stop ends the wait") }
    }
}
