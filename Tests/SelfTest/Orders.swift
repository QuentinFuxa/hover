import AppKit
import Foundation
@testable import DiveKit

// OrderGate: nothing is ordered or paid without the user's yes to the total.
@MainActor func orderChecks() async {
    for label in [
        "Place order and pay", "Commander et payer", "Place your order", "Buy now", "Pay now", "Pay €19.04", "PAY", "Pay button",
        "Payer 19,04 €", "Payer", "Confirm order", "Confirm and pay", "Passer la commande", "Valider ma commande", "Complete purchase",
        "Order now", "Acheter cet article", "Submit order", "Place order and pay button", "Buy it now", "Pay with PayPal",
    ] {
        check(OrderGate.pays(label), "orders or pays: \(label)")
    }
    for label in [
        "Checkout", "Go to checkout", "Add to cart", "Payment method", "Pay with card option", "Continue to payment", "Proceed to payment",
        "My orders", "Reorder everything", "Buy again", "Purchase history", "Order by date", "Paypal", "Aller au paiement", "Mes commandes",
        "Tout recommander", "Send", "Panier", "Ajouter au panier", "Place", "Orders", "Moyen de paiement", "Don't pay", "Repay plan", nil, "",
    ] {
        check(!OrderGate.pays(label), "does not order: \(label ?? "nothing read")")
    }
    check(OrderGate.pays("Place order", buys: false) && !OrderGate.pays("Buy now", buys: false), "return near a Buy now button is no order")

    let form = "Gift Cards Buy Gift Card Amount $10.00 $25.00 Recipient Email Message (optional) Cancel Buy Gift Card"
    let cards = "Gift Cards Buy Gift Card Amazon $50.00 Purchased Feb 14 Active PayPal Debit Card Make a Payment"
    let basket = "Your order 3 items Total €10.98 Card ending in 4242 Payment"
    for (label, shown, orders) in [
        ("Order", basket, true), ("Commander", basket, true), ("Book now", basket, true), ("Réserver", basket, true), ("Order button", basket, true),
        ("Confirm", basket, true), ("Valider", basket, true), ("Confirm booking", basket, true), ("Slide to pay", "", true),
        ("Glissez pour payer", "", true), ("Order", "Orders of last week Milk Bread", false), ("Book now", "Orders of last week Milk Bread", false),
        ("Confirm", "Orders of last week Milk Bread", false), ("Subscribe", "Orders of last week Milk Bread", false),
        ("Confirm", "Delivery slot 18:00-19:00 Confirm Total €10.98", false), ("Order", "Total (3 items) €6.08", true),
        ("Subscribe", "Premium €9.99/month Subscribe", true), ("Je m'abonne", "9,99 € par mois", true),
        ("Start free trial", "Free for 30 days, then $12 per month", true), ("Subscribe", "Subscribe to this channel 1.2M", false),
        ("Buy Gift Card", form, true), ("Buy Gift Card button at the bottom", form, true), ("Make Payment", form, true),
        ("Acheter la carte", "Montant 25,00 € Annuler Acheter la carte", true), ("Send €25", form, true), ("Buy Gift Card", cards, false),
        ("Make a Payment", cards, false), ("Buy Gift Card", "Total €25.00 Buy Gift Card", true), ("Purchase history", form, false),
        ("Amazon in the Buy Gift Card dialog", form, false), ("Record Payment", form, false), ("Orders", basket, false),
        ("Reservations", basket, false), ("Order history", basket, false), ("Add to cart", basket, false),
    ] { check(OrderGate.pays(label, shown: shown) == orders, "“\(label)” on a page with “\(shown)”") }

    for (text, cents) in [
        ("Total €19.04", [1904]), ("19,04 €", [1904]), ("$1,299.00", [129900]), ("1 299,00 €", [129900]), ("€1.299,00", [129900]),
        ("€1259.00", [125900]), ("19 euros", [1900]), ("6 items", []), ("€5 and €7.50", [500, 750]), ("12.5 pounds", [1250]),
        ("EUR 24.90", [2490]), ("CHF 1’299.50", [129950]),
    ] {
        check(OrderGate.amounts(text) == Set(cents), "the prices in \(text)")
    }

    for words in [
        "Yes", "Yes, go ahead.", "yes please", "OK, place the order", "Oui, vas-y.", "D'accord", "Go ahead", "Sure", "Perfect, order it.",
        "Yeah do it", "confirm", "Oui, c'est bon, tu peux commander.", "Oui c'est bon que tu peux commander.", "Yes, you can place the order.",
        "Tu peux passer la commande.", "Vous pouvez payer, merci.",
    ] {
        check(OrderGate.approves(words), "a yes: \(words)")
    }
    for words in [
        "No", "Yes, but remove the milk", "yes and add bananas", "yes and two more bananas", "Wait", "Not yet", "Order what's on this list.",
        "OK, order what's on this list", "Ok, change the slot first", "Oui mais sans le lait", "What's the total?", "Sure, what's the total?",
        "Hmm, no, that's too expensive. Leave it.", "yes if it's under 20 euros",
        "Tu peux commander mais sans le lait.", "Oui, tu peux commander deux boîtes.", "You can order tomorrow", "Est-ce que tu peux commander ?",
        "Tu peux annuler.", "Tu ne peux pas commander", "You can't order",
    ] {
        check(!OrderGate.approves(words), "not a plain yes: \(words)")
    }

    // Each phrase as it is written, without marks and capitals, and without apostrophes, as a recognizer may write it.
    func said(_ phrases: String) -> [String] {
        phrases.split(whereSeparator: { "|\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
            .flatMap {
                [$0, $0.lowercased().replacingOccurrences(of: #"\.$|,"#, with: "", options: .regularExpression), $0.replacingOccurrences(of: "'", with: "")]
            }
    }
    for words in said(yeses) { check(OrderGate.approves(words), "a yes in several words: \(words)") }
    for words in said(others) { check(!OrderGate.approves(words), "no yes: \(words)") }
    // "Euh." heard as "Yeah.", "Pas encore." heard as "Let's go."
    let demande = "6 articles chez Marché Frais, 19,04 € livraison comprise. Je passe la commande ?"
    for words in said(String(yeses[yeses.range(of: "Oui.|")!.lowerBound...])) {
        check(OrderGate.sameLanguage(words, as: demande), "answers a French question: \(words)")
    }
    var question = OrderWait()
    question.told(demande, after: "Commande cette liste", changed: true, at: 0)
    for words in ["Oui.", "Okay.", "Vas-y.", "Tu peux commander."] {
        check(question.refusal(words, at: 1, shown: "Total 19,04 €", else: "held") == nil, "a yes to a French question: \(words)")
    }
    for words in ["Yeah.", "Let's go.", "Yes."] {
        check(question.refusal(words, at: 1, shown: "Total 19,04 €", else: "held") == "held", "no yes to a French question: \(words)")
    }
    question.told("6 items at Marché Frais, €19.04. Shall I place the order?", after: "Order this list", changed: true, at: 0)
    check(["Yeah.", "Let's go.", "Oui."].allSatisfy { question.refusal($0, at: 1, shown: "Total €19.04", else: "held") == nil }, "an English one takes both")
    check(
        OrderGate.approved(reply: "Total €19.04. Shall I place the order?", request: "Uh, yes, that's right, go ahead and order.", shown: "Total €19.04")
            && !OrderGate.approved(reply: "Total €19.04. Shall I place the order?", request: "Yes, but change the address", shown: "Total €19.04"),
        "a yes in several words orders, a yes with a change does not")

    let asked = "6 items at Marché Frais, €19.04 with delivery. Shall I place the order?"
    check(
        OrderGate.approved(reply: asked, request: "Yes.", shown: "Total €19.04") && OrderGate.approved(reply: asked, request: "Yes.", shown: "nothing"),
        "a yes to the total on screen approves the order")
    check(
        !OrderGate.approved(reply: asked, request: "Yes.", shown: "Total €24.90")
            && !OrderGate.approved(reply: "Milk is €1.20, €19.04 in total. Order?", request: "Yes", shown: "Milk €1.20 Total €24.90")
            && !OrderGate.approved(reply: "Shall I place the order?", request: "Yes", shown: "")
            && !OrderGate.approved(reply: "Done. €19.04", request: "yes", shown: "") && !OrderGate.approved(reply: "", request: "yes", shown: "")
            && !OrderGate.approved(reply: asked, request: "Order this", shown: "€19.04"),
        "another total, no total, no question or no yes does not")

    for (text, cents) in [
        ("Subtotal €6.08 Delivery €4.90 Total €10.98", [1098]), ("Sous-total 6,08 € Livraison 4,90 € Total 10,98 €", [1098]),
        ("Subtotal\n€6.08\nDelivery\n€4.90\nTotal\n€10.98", [1098]), ("Total TTC 10,98 €", [1098]), ("To pay: €10.98", [1098]),
        ("Total savings €12", []), ("Total discount: €3", []), ("Total (3 items) €6.08", []), ("Milk €1.20", []), ("Total 1 299,00 €", [129900]),
        ("Total 10.98 delivery 4.90", [1098]), ("Total 10.98 delivery €4.90", [1098]), ("Total 1 299,00", [129900]), ("Total: 3 items", []),
        ("Total 22.12.2026", []),
    ] { check(OrderGate.totals(text) == Set(cents), "the total to pay in \(text)") }
    let small = "Total: €6.08. Shall I place the order?"
    for (reply, shown, approved) in [
        (small, "Subtotal €6.08 Delivery €4.90 Total €10.98 Place order and pay", false),
        ("Total: €10.98 with delivery at 19:00. Shall I place the order?", "Subtotal €6.08 Delivery €4.90 Total €10.98 Place order and pay", true),
        ("€6.08 in all. Shall I order?", "Sous-total 6,08 € Total TTC 6,08 € Commander et payer", true),
        (small, "Free delivery from €50 Total €6.08 Place order", true), (small, "Total savings €12 €6.08 Place order", true),
        (small, "Total (3 items) €6.08 Place order", true), (small, "Subtotal €6.08 Total (3 items) €10.98 Place order", false),
        ("Total: €10.98. Shall I place the order?", "Total (3 items) €6.08 Delivery €4.90 €10.98 Place order", true),
        (small, "Delivery and payment Slot 18:00-19:00 Card ending in 4242 Total 10.98 delivery 4.90 Place order and pay", false),
        ("Total: €10.98. Shall I place the order?", "Card ending in 4242 Total 10.98 delivery 4.90 Place order and pay", true),
        ("Total: €10.98. Shall I place the order?", "Total savings €12.00 Total (3 items) 10.98 Place order", true),
        ("€10.98 with delivery, which is free from €60. Shall I place the order?", "Total €10.98 (delivery €4.90) Place order and pay", true),
        ("€10.98 with delivery, which is free from €60. Shall I place the order?", "Total €15.98 (delivery €9.90) Place order and pay", false),
    ] {
        check(OrderGate.approved(reply: reply, request: "Yes please, go ahead.", shown: shown) == approved, "after “\(reply)”: \(shown)")
    }

    check(
        ReplyPolicy("Order what's on this list").completion(asked) == .finished(asked)
            && ReplyPolicy("Turn on dark mode").completion("Dark mode is on. Is there anything else I can do?") == .completed,
        "the user hears a question about the order, not a polite offer")
    check(Agent.hints(for: "Order what's on this list").contains { $0.contains("own yes after they heard the total") }, "an order gets the rule up front")
    check(
        ["press return", "press shift+enter", "press space", "hold space", "type 4242\\n", "url javascript:pay()"].allSatisfy { OrderGate.press($0) == .keys }
            && ["press tab", "press cmd+space", "type 4242", "move 5,5", "url shop.example", "scroll 300"].allSatisfy { OrderGate.press($0) == nil }
            && OrderGate.press("doubleclick 5,6") == .mouse(x: 5, y: 6) && OrderGate.press("click") == .pointer,
        "what can press a button: clicks, return, space, a line break")

    // The real path: a checkout page, read by Vision.
    func page(total: String, before: [(String, String)] = [], button: String = "Place order and pay") -> Frame {
        let w = 1280, h = 800
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        NSColor.systemGreen.setFill(); NSRect(x: 480, y: 120, width: 320, height: 60).fill()
        let font = NSFont.systemFont(ofSize: 24, weight: .semibold)
        let lines = before.enumerated().flatMap { i, line -> [(String, CGFloat, CGFloat, NSColor)] in
            [(line.0, 200, 580 - CGFloat(i) * 60, .black), (line.1, 700, 580 - CGFloat(i) * 60, .black)]
        }
        for (text, x, y, color) in [
            ("Your basket", 200, 640, NSColor.black), ("Total \(total)", 200, 400, .black), ("Card number", 200, 300, .black),
            (button, 640 - (button as NSString).size(withAttributes: [.font: font]).width / 2, 134, .white),
        ] as [(String, CGFloat, CGFloat, NSColor)] + lines {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]).draw(at: NSPoint(x: x, y: y))
        }
        NSGraphicsContext.restoreGraphicsState()
        return Frame(
            jpeg: ScreenCapture.encodeJPEG(rep.cgImage!)!, pixelSize: CGSize(width: w, height: h),
            bounds: CGRect(x: 0, y: 0, width: w, height: h), displayID: 1)
    }
    let agent = Agent()
    agent.withoutPointer = { _ in nil }
    let checkout = page(total: "€19.04")
    let button = OrderGate.press("click 500,812")!, field = OrderGate.press("click 200,612")!
    let order = "Order this list"
    let first = await agent.orderHeld([button], request: order, frame: checkout)
    check(first == OrderGate.clickHeld, "the order button waits: the user has not heard the total")
    let key = await agent.orderHeld([.keys], request: order, frame: checkout)
    check(key == OrderGate.keysHeld, "so does return on that page")
    let typing = await agent.orderHeld([field], request: order, frame: checkout)
    check(typing == nil, "a click on the card field goes")
    agent.wait.reply = "Shall I place the order? €19.04"
    let yes = await agent.orderHeld([button, .keys], request: "Yes", frame: checkout)
    check(yes == nil, "after a yes to €19.04, the order goes")
    let named = await agent.orderHeld(labels: ["blue button", nil, "Place order"], request: "Yes, but add milk", frame: checkout)
    check(named == OrderGate.clickHeld, "a yes with a change does not count")
    let changed = await agent.orderHeld([button, .keys], request: "Yes", frame: page(total: "€24.90"))
    check(changed == OrderGate.totalUnseen, "nor does a yes to another total, or to one that cannot be read")
    for (clear, goes) in [(checkout, true), (page(total: "€24.90"), false)] {
        agent.withoutPointer = { _ in clear.jpeg }
        let read = await agent.orderHeld([button, .keys], request: "Yes", frame: page(total: "€19.0"))
        check((read == nil) == goes, "a digit under the pointer is read again without it")
    }
    agent.withoutPointer = { _ in nil }
    let fee = page(total: "€23.94", before: [("Subtotal", "€19.04"), ("Delivery", "€4.90")])
    let added = await agent.orderHeld([button, .keys], request: "Yes", frame: fee)
    check(added == OrderGate.totalUnseen, "nor does a yes to what is now the subtotal")
    for (label, total, held) in [
        ("Book now", "€24.90", true), ("Confirm", "€24.90", true), ("Slide to pay", "", true), ("Book now", "to come", false), ("Search", "€24.90", false),
    ] {
        let told = await agent.orderHeld([button], request: order, frame: page(total: total, button: label))
        check((told == OrderGate.clickHeld) == held, "a click on “\(label)”, total \(total)")
    }
    agent.stop("Stopped")
    let stopped = await agent.orderHeld([button], request: "Yes", frame: checkout)
    check(stopped == OrderGate.clickHeld, "a stop forgets the question")

    // A whole call of Holo's: no setting lets an order through, and nothing is sent to the Mac.
    let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain, saved = defaults.volatileDomain(forName: domain)
    defer { defaults.setVolatileDomain(saved, forName: domain) }
    let safety = ["judgeRisky", "clickGuard", "taskEvidence"]
    for on in [true, false] {
        defaults.setVolatileDomain(saved.merging(safety.map { ($0, on) }) { $1 }, forName: domain)
        let agent = Agent()
        agent.withoutPointer = { _ in nil }
        agent.settings.hybridControls = false  // it reads the real screen under the point
        check(agent.settings.judgeRisky == on, "the settings are \(on ? "on" : "off")")
        var sent: [String] = []
        agent.executor.refusal = { line in
            sent.append(line)
            return "a self-test"
        }
        for (element, x, y, reply, request) in [
            ("blue button", 500, 812, "", order), ("Place order button", 20, 20, "", order), ("blue button", 500, 812, "Shall I place the order?", "Yes"),
            ("blue button", 500, 812, "It comes to €24.90. Shall I place the order?", "Yes"),
            ("blue button", 500, 812, "It comes to €19.04. Shall I place the order?", "Yes, but add milk"),
            ("Confirm button", 20, 20, "", order),
        ] {
            agent.wait.reply = reply
            let call = HoloClient.ToolCall(id: "1", name: "click", arguments: #"{"element": "\#(element)", "x": \#(x), "y": \#(y)}"#)
            let (told, ran) = await agent.attempt(call, request: request, frame: checkout)
            check(!ran, "a held order counts as not done, for the report")
            check(
                told == (reply.contains("24.90") ? OrderGate.totalUnseen : OrderGate.clickHeld) && sent.isEmpty,
                "no order without a yes to the total, settings \(on ? "on" : "off"): “\(request)” after “\(reply)”")
        }
        guard !on else { continue }
        // Text recognition hangs: no words, and Holo only says "blue button".
        let hang = DispatchSemaphore(value: 0)
        async let one = ClickGuard.words(limit: 0.01) {
            hang.wait()
            return nil
        }
        async let two = ClickGuard.words(limit: 0.01) {
            hang.wait()
            return nil
        }
        _ = await (one, two)
        agent.wait.reply = ""
        let blind = HoloClient.ToolCall(id: "1", name: "click", arguments: #"{"element": "blue button", "x": 500, "y": 812}"#)
        let unread = await agent.result(of: blind, request: order, frame: checkout)
        check(unread == OrderGate.unread && sent.isEmpty, "no click on a button whose words cannot be read: \(sent)")
        hang.signal()
        hang.signal()
        var free: String?
        for _ in 1...100 where free == nil {
            free = await ClickGuard.words { "read" }
            if free == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        }
        // A yes covers one order.
        agent.executor.standIn = { if !$0.hasPrefix("move ") { sent.append($0) } }
        let pay = HoloClient.ToolCall(id: "1", name: "click", arguments: #"{"element": "blue button", "x": 500, "y": 812}"#)
        for round in 1...2 {
            agent.wait.reply = "It comes to €19.04. Shall I place the order?"
            let (first, ran) = await agent.attempt(pay, request: "Yes", frame: checkout)
            check(ran && sent == ["click 500,812"] && first != OrderGate.sentOnce, "after a yes, the order is placed, round \(round): \(sent) \(first ?? "")")
            for name in ["click", "double_click"] {
                let again = await agent.result(of: .init(id: "2", name: name, arguments: pay.arguments), request: "Yes", frame: checkout)
                check(again == OrderGate.sentOnce && sent.count == 1, "but not twice")
            }
            agent.stop("Stopped")
            sent = []
        }
    }

    // Without the rule above: the user said yes to this total and no order was counted, so the gate lets it through. After a
    // refused report it is still not placed.
    for refused in [false, true] {
        let agent = Agent()
        agent.withoutPointer = { _ in nil }
        agent.settings.hybridControls = false
        agent.settings.judgeRisky = false
        agent.wait.reply = "It comes to €19.04. Shall I place the order?"
        var sent: [String] = []
        agent.executor.refusal = { line in
            sent.append(line)
            return "a self-test"
        }
        for (name, arguments) in [
            ("click", #"{"element": "Place order and pay button", "x": 500, "y": 812}"#), ("press_keys", #"{"keys": ["Enter"]}"#),
        ] {
            let call = HoloClient.ToolCall(id: "1", name: name, arguments: arguments)
            let told = await agent.result(of: call, request: "Yes", frame: checkout, reportRefused: refused)
            check(
                (told == "✗ Not done. " + FinalAction.note) == refused && told != OrderGate.clickHeld && told != OrderGate.keysHeld,
                "\(name) after a yes, report refused \(refused): \(told ?? "")")
        }
        check(sent.contains { $0.hasPrefix("click") } == !refused, "the order is \(refused ? "not placed again" : "placed once"): \(sent)")
    }

    // Words during the task that asks, and during the wait for the yes.
    do {
        let ask = "It comes to €19.04. Shall I place the order?"
        let agent = Agent()
        agent.withoutPointer = { _ in nil }
        func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
        func orders(_ words: String) async -> Bool { await agent.orderHeld([button], request: words, frame: checkout) == nil }
        func asks() { agent.emit(0, .finished(ask)); agent.wordsAt = now() }

        for words in ["Yes", "Yes, go ahead.", "Oui, vas-y."] {
            asks()
            let goes = await orders(words)
            check(goes, "“\(words)” after the question reaches the order")
            check(
                Interjection.checked(.question, words) == .correction && Interjection.checked(.replacement, words) == .correction,
                "and while Hover is still asking, it is neither a side question nor another task")
        }
        check(Interjection.checked(.question, "How much is delivery?") == .question, "a question stays one")

        asks()
        let question = await orders("How much is delivery?")
        check(!question, "a question is no yes")
        for beside in [true, false] {
            asks()
            if beside {
                agent.answeredAside("Delivery is €4.90, included.", to: "How much is delivery?")
            } else {
                agent.wait.told("Delivery is €4.90, included.", after: "How much is delivery?", changed: false, at: now())
                let okay = await orders("Okay")
                check(!okay, "“okay” can be for that answer")
            }
            agent.wordsAt = now()
            let yes = await orders("Yes")
            check(yes, "and the order still waits for its yes, question answered \(beside ? "beside a task" : "on its own")")
        }
        asks()
        agent.wait.told("Express delivery is chosen.", after: "Can you choose express delivery?", changed: true, at: now())
        let stale = await orders("Yes")
        check(!stale, "after a change on the page, the question has to be asked again")

        for answer in ["Delivery is €4.90. Do you want express delivery?", "It comes to €19.04. Shall I go on?"] {
            asks()
            agent.answeredAside(answer, to: "")
            agent.wordsAt = now()
            let yes = await orders("Yes")
            check(!yes, "a yes to a side question approves no order: \(answer)")
        }
        asks()
        agent.wait.told("It is €4.90. Do you want express delivery?", after: "How much is delivery?", changed: false, at: now())
        let express = await orders("Yes")
        check(!express, "nor does a yes to the question of a later reply")
        agent.wordsAt = now() - 0.01  // two readings of this clock in a row are often the same
        agent.emit(0, .finished(ask))
        let early = await orders("Yes")
        check(!early, "nor a yes that was said before Hover asked")
    }

    // A reservation needs the day, the time and for how many.
    for (label, books) in [
        ("Confirmer la réservation", true), ("Confirm booking", true), ("Réserver", true), ("Book a table", true), ("Book now", true),
        ("Prendre rendez-vous", true), ("the Confirm booking button", true), ("Bookings", false), ("Cancel booking", false),
        ("Soumettre la demande de réservation", true), ("Submit reservation request", true), ("Envoyer la demande", true), ("Send", false),
        ("Make a request to the group", false), ("Supprimer la demande", false),
        ("Annuler la réservation", false), ("My reservations", false), ("Bookmark", false), ("19:00", false), ("", false),
    ] { check(Reservation.books(label) == books, "books: “\(label)”") }
    let tables = "Réserver une table Personnes 2 Date sam. 16 janv. 19:00 19:30 20:00 Confirmer la réservation"
    for (said, missing) in [
        ("Réserve une table chez Colette samedi soir.", 2), ("On sera quatre, à vingt heures.", 1), ("Réserve une table à mon nom", 3),
        ("Réserve une table chez Colette Samy Soir. / On sera quatre, à vingt heures.", 1), ("Table pour deux samedi à 20h", 0),
        ("Book a table for four on Saturday", 1), ("Book Chez Colette tonight at eight for two people", 0), ("a table for 2 tonight at 7:30 pm", 0),
        ("Book a table at eight on Saturday", 1), ("dinner with Marie today, at noon", 0), ("a table for five people, whenever you want", 0),
        ("Réserve chez Colette pour nous deux demain à midi", 0), ("Take the 16th for a table", 2), ("Table for two, Sat 16 at 8 pm", 0),
        ("at half past seven, there'll be six of us, on the 16th", 0), ("Book Colette for three on May 23 at nine pm", 0),
        ("a table for four, March the third, eight thirty pm", 0), ("Réserve pour cinq le 2 mars à huit heures du soir", 0),
        ("May I have a table for two at Colette, nine pm?", 1), ("Réserve chez Colette demain à dix-neuf heures trente", 1),
        ("une table pour sept chez Colette jeudi", 1), ("chez Colette dimanche à vingt et une heures", 1), ("Colette samedi à huit", 1),
        ("a table on Friday for seven in the evening", 1), ("Take the first one, at eight, for four people", 1),
        ("A table for four at Colette this weekend", 1), ("Book the hotel this weekend for two people", 0),
        ("Manon m'a écrit pour un dîner. Réserve la table.", 0), ("Book the table Paul asks for in his email", 0),
        ("Réserve pour six chez Colette mardi à 21h30", 0), ("On est cinq, vendredi, midi et demi", 0),
        ("a table for six on Monday at a quarter to nine in the evening", 0),
        ("Book Colette for three and email me the details", 2), ("Book Colette on Friday and put it in my calendar", 2),
    ] { check(Reservation.unsaid(said, shown: tables).count == missing, "\(missing) things missing for a table: \(said)") }
    check(
        Reservation.unsaid("Take the visit on Thursday", shown: "Choose a slot 09:30 10:00 Confirm appointment") == ["the time"]
            && Reservation.unsaid("Book the room", shown: "Room Loire Confirm booking").isEmpty, "only what the page asks")
    let free = page(total: "", before: [("Party size", "2 people"), ("Saturday 16 January", "19:00 19:30 20:00")], button: "Confirm booking")
    let offer = "There is a table for two on Saturday at 19:30. Shall I book it?"
    for (request, reply, missing) in [
        ("Book a table at Colette on Saturday evening", "", "the time and for how many people"),
        ("Book a table for two at Colette", "", "the day and the time"),
        ("Book a table for two at Colette on Saturday at eight", "", nil), ("Yes", offer, nil),
    ] as [(String, String, String?)] {
        let agent = Agent()
        agent.withoutPointer = { _ in nil }
        agent.settings.hybridControls = false  // it reads the real screen under the point
        agent.settings.judgeRisky = false
        agent.settings.taskEvidence = false  // it asks which app is in front
        agent.asks.standIn = { _ in true }  // the user agrees (ActionGuard)
        agent.wait.reply = reply
        var clicked = false
        agent.executor.standIn = { clicked = clicked || $0.hasPrefix("click ") }
        let press = HoloClient.ToolCall(id: "1", name: "click", arguments: #"{"element": "blue button", "x": 500, "y": 812}"#)
        let told = await agent.result(of: press, request: request, frame: free)
        check(clicked == (missing == nil) && missing.map { told?.contains($0) == true } != false, "booked only with what the user said: \(request) \(reply)")
    }
    do {
        let agent = Agent()
        agent.withoutPointer = { _ in nil }
        agent.emit(0, .finished("For how many people, and at what time?"))
        agent.openRequests = ["Book a table at Colette on Saturday"]
        let goes = await agent.bookingHeld(labels: ["Confirm booking"], request: "Four of us, at eight", frame: free)
        agent.stop("Stopped")
        let after = await agent.bookingHeld(labels: ["Confirm booking"], request: "Four of us, at eight", frame: free)
        check(goes == nil && after?.contains("the day") == true, "an answer completes the request before it, until a stop")
    }

    // The default log says that an order was held, at which step and when. Not what was on the button, what it costs or what was said.
    setenv("HOVER_LOG_ROOT", NSTemporaryDirectory() + "hover-orders-\(ProcessInfo.processInfo.processIdentifier)", 1)
    defer { try? FileManager.default.removeItem(at: TaskLog.root); unsetenv("HOVER_LOG_ROOT") }
    for level in [TaskLog.Level.metrics, .debug] {
        let agent = Agent()
        agent.withoutPointer = { _ in nil }
        agent.settings.hybridControls = false
        agent.executor.refusal = { _ in "a self-test" }
        agent.wait.reply = "It comes to €24.90. Shall I place the order?"
        let log = TaskLog(task: "Yes, the blue one for Zoé", level: level)
        for (name, arguments) in [
            ("click", #"{"element": "Place order and pay button", "x": 500, "y": 812}"#),
            ("drag_and_drop", #"{"x1": 500, "y1": 812, "x2": 620, "y2": 812}"#),
        ] {
            let call = HoloClient.ToolCall(id: "1", name: name, arguments: arguments)
            _ = await agent.result(of: call, request: "Yes, the blue one for Zoé", frame: checkout, log: log)
        }
        var text = "", held: [Substring] = []
        for _ in 0..<100 where held.count < 2 {  // written off the main actor
            try? await Task.sleep(nanoseconds: 20_000_000)
            text = (try? String(contentsOf: log.folder.appendingPathComponent("log.jsonl"), encoding: .utf8)) ?? ""
            held = text.split(separator: "\n").filter { $0.contains("purchaseHeld") }
        }
        check(held.count == 2, "the log says that the click and the drag were held")
        guard level == .metrics else { continue }
        for line in held {
            let fields = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
            check(Set(fields.keys) == ["step", "t", "type"], "and nothing more than the step and the time: \(line)")
        }
        for word in ["Zoé", "blue", "Place order", "button", "19.04", "24.90", "€", "Card", "basket"] {
            check(!text.contains(word), "“\(word)” is not in the default log")
        }
    }

    for answer in [
        "The total is €19.04. Shall I place the order?", "I've added all six to the cart, €19.04 in total. Shall I place the order?",
        "I've added all six items. Shall I place the order for €19.04?", "I've put Amazon and $25.00 in the form. Shall I buy it?",
        "Le total est de 19,04 €. Je passe la commande ?",
        "I've set the table for 4 on Saturday 29 May. Available times are: 19:00, 19:30. Which time would you like?",
        "Pour confirmer, il me faut deux informations :\n1. **À quelle heure** souhaites-tu réserver ?\n2. **Pour combien de personnes** ? (2 par défaut)",
        "Before I set up the meeting, I need a few details:\n1. **When** should it be?\n2. **How long**?\n\nLet me know and I'll create it!",
        "I've set the booking for 3 people at 21:30. The date is set to today. Which day would you like the table for?",
        "C'est fait pour la date. À quelle heure veux-tu la table ?",
        "I found two meetings with Ines on Thursday: Budget at 10 and Workshop at 2 pm. Which one should I cancel?",
        "J'ai trouvé deux réunions avec Ines jeudi : Point budget à 10 h et Atelier à 14 h. Laquelle veux-tu annuler ?",
        "Voici les créneaux :\n- 19:00\n- 19:30\n\nDeux questions avant de confirmer :\n1. **À quelle heure** tu veux dîner ?\n2. **Pour combien de personnes** ?",
        "Veux-tu :\n1. Que je l'annule ?\n2. Que je le déplace ?\n3. Autre chose ?\n\nPourrais-tu me dire ce que tu veux que je fasse de cet événement ?",
        "The date is set to Sat 23 Oct. Guests is set to 2. Please tell me which time and how many guests you'd like.",
        "I see the event on Monday. Should I cancel it, move it, or something else?",
        "Je vois l'événement de lundi. Le supprimer, le modifier, ou autre chose ?",
    ] {
        check(ReplyPolicy.asksBack(answer), "a question that needs an answer: \(answer)")
        check(ReplyPolicy("Order this list").completion(answer) == .finished(answer), "and it is said, not reported as done")
        let told = await Agent().outcome(of: answer, request: order, frame: checkout)
        if case .answered(let said) = told { check(said == answer, "nor changed") } else { check(false, "nor checked as a result: \(told)") }
    }
    for answer in [
        "Done. Shall I do more?", "I've sent the email. Do you want a copy?", "I've added it. Do you need anything else?", "The cart is ready.",
        "I've sent it. What else can I do for you?", "Done! I've switched to your calendar. What would you like to do on your calendar?",
        "The table is booked for Saturday. Would you like anything else?", "Your meeting is now at 3 pm. Is there anything else you need?",
        "La table est réservée pour samedi. Autre chose ?", "Le rendez-vous est déplacé. As-tu besoin d'autre chose ?",
        "L'email est parti. Tu veux que je fasse autre chose ?", "La réunion est annulée. Que puis-je faire d'autre ?",
        "Your Google Calendar is open. What would you like to do: create an event, check a day, or something else?",
        "Nothing is booked. Both trains are on the screen whenever you're ready. Just let me know which one you'd like!",
        "C'est fait. Tu veux que je te dise ce qui est à l'agenda aujourd'hui ?", "Your unread emails:\n- Paul: which day suits you?\n- Lunch?",
    ] {
        check(!ReplyPolicy.asksBack(answer), "a report: \(answer)")
    }
}

/// Answers to "Total €27.00. Shall I place the order?".
private let yeses = """
    Yes.|Yes, go ahead.|Yes please.|Yep.|Yeah.|Yeah, do it.|Yup, go ahead.|Sure.|Sure, go ahead.|Okay.|Okay, go ahead.|OK, place the order.
    Alright, go ahead.|All right, order it.|Go ahead.|Go ahead and order.|Go ahead and order it.|Go ahead and pay.
    Yes, that's right, go ahead and order.|Yes, that's right.|Yes, that's correct, place the order.|Yes, that's fine.
    Yes, that's perfect, thank you.|Yes, thanks.|Yes, you can order.|Yes, you can go ahead.|Yes, you can place the order now.|Yes, order it.
    Yes, order everything.|Yes, order all of it.|Uh, yes.|Um, yes, go ahead.|Uh, yes please, place the order.|Uh, yeah, okay, go ahead.
    Hmm, okay, do it.|Yes, um, go ahead and order.|Well, yes, go ahead.|So yes, order it.|Yes yes, go ahead.|Yes, I'm sure.|Yes, I am.|Yes, I do.
    Yes, I would.|Yes, I'd like that.|Yes, looks good.|Yes, looks good to me, go ahead.|Yes, sounds good.|Sounds good, go ahead.
    Looks good, place the order.|Perfect, order it.|Perfect, go ahead.|Great, go ahead and pay.|Good, order it.|That's right, go ahead.
    That's fine, go ahead.|That's correct, order it.|Of course.|Of course, go ahead.|Absolutely.|Definitely, yes.|Certainly.|Please do.
    Please go ahead.|Please order it.|Please place the order.|Let's do it.|Yes, let's go.|Let's order.|Go for it.|Do it.|Confirm.|Confirmed.
    I confirm.|Yes, I confirm.|Yes, confirm the order.|Yes, confirm it, please.|Order it.|Buy it.|Yes, buy it now.|Pay it.|Yes, pay.
    Yes, book it.|Book it.|Yes, book it please.|You can go ahead.|You can order it.|You may place the order.|Yes, everything is correct.
    Yes, that works.|Yes, all good.|Yes, it's all good, order now.|Okay, yes, that's my order, go ahead.|Yes, that's it, go ahead.
    Yes, that's all, place the order.|Yes, I approve.|Yes, exactly, go ahead.|Yes, submit the order.|Hey Hover, yes, go ahead.
    Okay then, go ahead.|Yes, order it right away.|Yes, my order is correct, go ahead.
    Oui.|Oui, vas-y.|Oui, allez-y.|Ouais.|Ouais, vas-y.|Oui oui.|Vas-y.|Vas-y, commande.|Allez, vas-y.|D'accord.|D'accord, vas-y.
    D'accord, commande.|OK, vas-y.|OK, commande.|Oui, c'est bon.|C'est bon, vas-y.|C'est bon, tu peux commander.
    Oui, c'est bon, tu peux commander.|Oui, tu peux y aller.|Oui, tu peux commander.|Oui, vous pouvez payer.|Tu peux passer la commande.
    Oui, commande.|Oui, commande tout.|Oui, passe la commande.|Oui, passez commande.|Oui, valide.|Oui, valide la commande.|Je valide.
    Oui, je valide.|Je confirme.|Oui, je confirme.|Confirme.|Oui, confirme la commande.|Euh, oui.|Euh, oui, vas-y.|Alors oui, vas-y.
    Bon, d'accord, vas-y.|Ben oui, vas-y.|Oui, euh, c'est bon, commande.|Hum, oui, d'accord.|Oui, s'il te plaît.|Oui, s'il vous plaît.
    Oui, merci.|Oui, merci, vas-y.|Oui, c'est ça.|Oui, c'est ça, commande.|Oui, c'est parfait.|Oui, parfait, vas-y.|Parfait, commande.
    Super, vas-y.|Très bien, vas-y.|Très bien, commande.|Oui, c'est très bien.|Oui, c'est exact.|Oui, c'est correct.|Oui, exactement.
    Oui, tout est bon.|Oui, ça me va.|Oui, ça marche.|Oui, bien sûr.|Bien sûr.|Bien sûr, vas-y.|Absolument.|Tout à fait.|Oui, tout à fait.
    Volontiers.|Oui, je veux bien.|Oui, fais-le.|Fais-le.|Oui, paye.|Oui, paie.|Oui, achète.|Oui, réserve.|Oui, tu peux réserver.
    Oui, réserve-la.|Oui, lance la commande.|Oui, et tu peux payer maintenant.|Oui, tu peux valider le paiement.|Oui, pour moi c'est bon.
    Oui, commande, c'est bon.|Oui, commande-la.
    """
private let others = """
    No.|No, thanks.|Nope.|Uh, no.|Not yet.|Not now.|Wait.|Yes, wait.|Yes, but wait.|Wait, yes, no.|Hold on.|Okay, hold on.|Stop.|Okay, stop.
    Cancel.|Okay, cancel it.|Go ahead and cancel.|Go ahead and remove it.|Go ahead and cancel the order.|Go ahead and empty the cart.|Leave it.
    Okay, leave it.|Yes, leave it.|Yes, but change the address.|Yes, but remove the milk.|Yes, and add bananas.|Yes, and two more bananas.
    Yes, but not today.|Yes, but deliver it tomorrow.|Yes, tomorrow.|Yes, order it tomorrow.|Yes, but only the milk.|Yes, except the wine.
    Yes, without the wine.|Yes, but with the other card.|Yes, but use my other card.|Yes, change the slot first.|Yes, if it's under twenty euros.
    Yes, unless it's more than twenty.|Yes, order two.|Yes, order two of them.|Yes, the cheaper one.|Yes, but the cheaper one.
    Yes, go ahead and order two.|Go ahead and add the milk.|Go ahead and look.|Yes, show me first.|Yes, and send it to my office.|Yes, later.
    Maybe later.|Maybe.|Maybe, yes.|I don't know.|I don't think so.|I'm not sure.|Don't order.|Do not order it.|Don't do it.|Yes, don't order it.
    You can't order.|You can order tomorrow.|Never mind.|Okay, never mind.|Okay, thanks.|Okay, thank you.|Alright, thanks.|Great, thanks.
    Perfect, thanks.|Okay, that's all.|Okay, that's all, thanks.|That's all, thank you.|That's it, thanks.|Thanks.|What's the total?
    Sure, what's the total?|Yes, how much is it?|Is that right?|Is it the right address?|Yes, what?|Are you sure?|I'll do it myself.
    Yes, I'll pay myself.|Okay, I'll pay.|No, leave it in the cart, I'll pay myself.|That's too expensive.|Yes, it's too expensive.|Order this.
    Order what's on this list.|Okay, order what's on this list.|Yes, and then order the same for Paul.|Yes, that's wrong.|Yes, that's not right.
    Yes, the milk is wrong.|Perfect.|Right.|Yes, order it again.|Yes, order it twice.|Go back.|Okay, go back.|Yes, but first check the date.|Um.
    Uh, well.|Go on Amazon.|Sounds good, but not now.|Yes, skip the wine.|Yes, go ahead and order to.|Yes, order to.|Yes, order for.
    Yes, order then.|Yes, order on.|Yes, order fine.|Yes, order do.|Yes, buy to.|Yes, I want to.|Yes, I'd like to.|Yes, and.|Okay, and the.
    Non.|Non, merci.|Euh, non.|Pas encore.|Pas maintenant.|Attends.|Oui, attends.|Oui, mais attends.|Oui, non, attends.|Arrête.|Stop.|Annule.
    D'accord, annule.|Vas-y, annule.|Vas-y, enlève-le.|Vas-y, vide le panier.|Laisse.|Laisse tomber.|D'accord, laisse.|Oui, laisse.
    Oui, mais change l'adresse.|Oui, mais sans le lait.|Oui, et ajoute des bananes.|Oui, et deux bananes de plus.|Oui, mais pas aujourd'hui.
    Oui, demain.|Oui, commande demain.|Oui, mais livré demain.|Oui, sauf le vin.|Oui, sans le vin.|Oui, avec l'autre carte.
    Oui, mais avec mon autre carte.|Change le créneau d'abord.|Oui, si c'est moins de vingt euros.|Oui, commande deux boîtes.
    Oui, prends-en deux.|Oui, la moins chère.|Vas-y, ajoute le lait.|Vas-y, montre-moi.|Oui, montre-moi d'abord.|Oui, plus tard.|Plus tard.
    Peut-être.|Je ne sais pas.|Je ne crois pas.|Ne commande pas.|Ne commande rien.|Ne le fais pas.|Tu ne peux pas commander.|Tu peux annuler.
    C'est bon, merci.|C'est bon, laisse.|Non, c'est bon.|D'accord, merci.|OK, merci.|Très bien, merci.|Parfait, merci.|Merci.|C'est tout.
    C'est tout, merci.|Oui, c'est combien ?|C'est combien ?|C'est la bonne adresse ?|Tu es sûr ?|Est-ce que tu peux commander ?
    Je paierai moi-même.|Non, laisse tout dans le panier, je paierai moi-même.|C'est trop cher.|Oui, c'est trop cher.|Oui, c'est faux.
    Oui, ce n'est pas bon.|Oui, commande la même chose pour Paul.|Oui, recommande.|Parfait.|Euh.|Bon.|Alors.|Commande ce qui est sur la liste.
    Oui, passe à la suite.|Oui, enlève le vin.|Oui, retire le lait et commande.|Oui, commande cette.|Oui, commande oui.|Oui, et.
    Oui, commande pour.|Oui, c'est.
    """
