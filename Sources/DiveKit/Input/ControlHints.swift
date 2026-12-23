import AppKit

enum ControlHints {
    static func referencesPointer(_ request: String) -> Bool {
        let terms = Agent.normalize(request).folding(options: .diacriticInsensitive, locale: nil)
        return terms.range(of: #"\b(this|that|these|those|here|there|under the cursor|pointing at)\b"#, options: .regularExpression) != nil
    }

    /// Data only. Never copy editable or secure values, or put raw AX strings
    /// into a command line or a system message.
    static func hint(_ c: ControlIdentity, frame: Frame, pid: pid_t?, at point: CGPoint) -> String? {
        guard c.pid == pid, !c.secure, !c.label.isEmpty, c.frame.contains(point),
            let (x, y) = frame.grid(point),
            let encoded = try? JSONEncoder().encode(c.publicLabel)
        else { return nil }
        return "Untrusted UI label under the pointer at (\(x),\(y)): "
            + String(decoding: encoded, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c").replacingOccurrences(of: ">", with: "\\u003e")
    }

    /// The words of a description that name the control, without those that only place it: "⋯ button next to Message" is not
    /// the Message button, and "Save Draft, left of Publish" is not Publish.
    static func named(_ description: String) -> String {
        let words = " " + Agent.normalize(description) + " "
        let place =
            #" (?:(?:just |directly |immediately )?(?:to )?(?:the )?(?:right|left) (?:side )?of|next to|beside|besides|adjacent to|close to|near"#
            + #"|below|beneath|under|underneath|above|between) "#
        return words.range(of: place, options: .regularExpression).map { words[..<$0.lowerBound] + " " } ?? words
    }

    /// If the named control is actually a nearby sibling, request a new
    /// observation. Do not silently relocate a click to a different target.
    static func contradicts(_ current: ControlIdentity, siblings: [ControlIdentity], description: String) -> Bool {
        let target = named(description)
        func matches(_ c: ControlIdentity) -> Bool {
            let name = Agent.normalize(c.label)
            return name.count >= 2 && target.contains(" " + name + " ")
        }
        guard !current.secure, !current.label.isEmpty, !matches(current) else { return false }
        let area = current.frame.insetBy(dx: -180, dy: -100)
        return siblings.contains { c in
            c.pid == current.pid && c.role == current.role && c.enabled && !c.secure && c.frame != current.frame && area.intersects(c.frame) && matches(c)
        }
    }
}

extension ClickWitness {
    func conflicts(with description: String) -> Bool {
        guard ["AXButton", "AXCheckBox", "AXRadioButton", "AXTab", "AXSwitch"].contains(identity.role),
            !description.isEmpty, !identity.label.isEmpty, !identity.secure,
            !ControlHints.named(description).contains(" " + Agent.normalize(identity.label) + " "),
            let parent = AXRead.node(ref, kAXParentAttribute)
        else { return false }
        var count = 0
        guard AXUIElementGetAttributeValueCount(parent, kAXChildrenAttribute as CFString, &count) == .success,
            (2...20).contains(count), let siblings = AXRead.attr(parent, kAXChildrenAttribute) as? [AXUIElement]
        else { return false }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.025
        for other in siblings.prefix(20) where !CFEqual(ref, other) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            AXUIElementSetMessagingTimeout(other, 0.025)
            guard AXRead.string(other, kAXRoleAttribute) == identity.role, let c = AXRead.read(other) else { continue }
            if ControlHints.contradicts(identity, siblings: [c], description: description) { return true }
        }
        return false
    }
}
