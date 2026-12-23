import Foundation

/// Going to a time in a video or a recording. Players hide their controls, so the bar is often not on the screenshot:
/// Holo guessed where it was and clicked that point again and again.
enum Seek {
    /// Added to a request that names a time to go to (`Agent.hints`).
    static let hint =
        "To go to a time in a video or a recording: players hide their controls. If you do not see the progress bar, move_to the middle of the video and look again; never guess where the bar is. Then click on the bar at its left end + (time ÷ duration) × its width, and read the new time. If it is far off, click again further along the bar. If it is less than a minute off, press the left or right arrow key once for every 5 seconds, then read the time again. Answer only when the time shown is within a few seconds of the one asked."

    private static let number =
        #"(?:\d{1,3}|(?:(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|une?|deux|trois|quatre|cinq|sept|huit|neuf|dix|onze|douze|treize|quatorze|quinze|seize|vingt|trente|quarante|cinquante)(?: et)?\b ?){1,3})"#
    private static let unit = #"(?:h|hours?|heures?|m|mn|mins?|minutes?|s|secs?|seconds?|secondes?)(?![a-z])"#
    /// 3:33, 1:05:20, 2 minute 30, 2m30s, 1 h 05, three minutes thirty-three, minute 12.
    private static let time =
        #"(?:\d{1,2}:\d\d(?::\d\d)?|minute \#(number)|(?:\#(number) ?\#(unit) ?(?:and |et )?)+(?:\#(number))?)"#
    private static let media = "(?:the|this|la|le|cette|ce) (?:video|movie|film|clip|episode|podcast|song|recording|chanson)"
    /// The verbs, up to the time: "jump ahead to", "move the video to", "avance jusqu'à".
    private static let verbs = [
        #"(?:go|get|jump|skip|seek|scrub|forward|rewind|take me|bring me)(?: it| \#(media))?(?: back| forward| ahead| straight)? to"#,
        #"(?:move|set|put) \#(media) to"#, #"(?:play|start|resume)(?: it| \#(media))? from"#, #"start \#(media) at"#,
        #"(?:va|vas|aller|avancer?|avancez|reculer?|sauter?|passer?|reviens|revenir|retourner?|rembobiner?|mets|mettre|reprends)(?: moi| toi| \#(media))?(?: jusqu)? (?:a|au)"#,
    ]
    /// What may follow the time: "go to 10 minute mail" and "go to 3:30 pm" name something else.
    private static let after = #"(?= *$| (?:mark|point|in|into|of|on|and|then|please|dans|de|du|sur|et|puis|s il)\b)"#
    private static let place = #"\b(?:\#(verbs.joined(separator: "|")))(?: about| around| exactly| the| la)? \#(time)\#(after)"#
    /// Words of a calendar, an alarm or the time of day.
    private static let hours =
        #"\b(calendar|calendrier|agenda|schedule|planning|alarme?|reveil|clock|timer|reminder|rappel|today|tomorrow|week|demain|(mon|tues|wednes|thurs|fri|satur|sun)day|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|(1\d|2[0-4]) ?(h|heures))\b"#

    /// "Go to 3:33", "skip to two minute 30", "avance à 1 h 05": a place in a video, not an hour of the day.
    static func asks(_ request: String) -> Bool {
        let t = plain(request)
        return matches(t, place) && !matches(t, hours)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    /// The words of `s`, lower case and without accents; the colons of a time stay.
    private static func plain(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: #"[^a-z0-9:]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The bar of a player, whose time is where it is clicked: the same click again gives the same time. Not the buttons
    /// beside it, nor the sliders of a settings page: those stay visible, and this advice made tasks fail there.
    static func isBar(_ element: String) -> Bool {
        let t = plain(element)
        let bar =
            #"\b((video|progress|seek|scrub|playback|player|time) ?bar|(video|progress|seek|playback) slider|timeline|scrubber"#
            + #"|(barre|curseur) de (progression|lecture))\b"#
        let beside =
            #"\b(button|icon|arrow|next|previous|prev|plus|minus|increase|decrease|step|stepper|scroll|tab|link|bouton|fleche"#
            + #"|suivant|precedent)\b"#
        return matches(t, bar) && !matches(t, beside)
    }

    /// A bar, or another control of a player (play, mute, full screen).
    static func isControl(_ element: String) -> Bool {
        isBar(element) || matches(plain(element), #"\b(player|play|pause|playback|mute|unmute|captions|subtitles|lecteur|lecture)\b"#)
    }

    /// For Holo, after a click on `element` that did not do what was expected.
    static func advice(_ element: String) -> String {
        (isBar(element) ? "Read the time it shows now. " : "")
            + "If it did not react, it is not at that point, or the player hides its controls: move_to the middle of the video, look again, and click it only where you see it."
    }

    static func unmoved(_ click: PointerAction) -> String {
        "The screen around \(Int(click.x1)),\(Int(click.y1)) barely changed. " + advice(click.element)
    }

    /// Nothing moved on the row of a bar just clicked, whatever plays above or below it.
    static func still(_ before: Frame, _ after: Frame, at p: PointerAction) -> Bool {
        let row = FrameDiff.region(around: p.x1, p.y1).intersection(CGRect(x: 0, y: p.y1 - 12, width: 1000, height: 24))
        return FrameDiff.change(before, after, region: row).map { $0 < 2.5 } ?? false
    }
}
