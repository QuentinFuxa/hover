import CoreGraphics
import Foundation

/// What Holo asks for when something moves faster than it can look: a zone, the things in it that it names by pointing at them, and
/// a small program that chooses the keys. The Mac follows the things (`LocalEye`) and runs the program in `ToolSandbox` at each new
/// picture. Holo is called again only when it is over.
struct Reflex: Equatable {
    /// 0 to 1000 of the screenshot.
    var zone: CGRect
    var things: [LocalEye.Name]
    var code: String
    /// Pressed once all is ready, to start what waits for a key.
    var startKey: String?
    var seconds: Double

    static let name = "reflex"
    /// Keys that do nothing by themselves outside of a text or of what is played with them.
    static let keys: Set<String> = ["up", "down", "left", "right", "space", "w", "a", "s", "d"]
    static let startKeys = keys.union(["return"])

    static func key(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        if text == " " { return "space" }
        let name = text.lowercased().trimmingCharacters(in: .whitespaces)
        return ["arrowup": "up", "arrowdown": "down", "arrowleft": "left", "arrowright": "right", "spacebar": "space", "enter": "return"][name] ?? name
    }

    /// What Holo sent, checked. `last` is the reflex that ran before in this task: what is left out is taken from it.
    init(_ args: [String: Any], last: Reflex? = nil) throws {
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init) }
        if let box = MadeTool.object(args["zone"]) {
            guard let x1 = number(box["x1"]), let y1 = number(box["y1"]), let x2 = number(box["x2"]), let y2 = number(box["y2"]) else {
                throw InputError("zone needs x1, y1, x2 and y2.")
            }
            let whole = CGRect(x: 0, y: 0, width: 1000, height: 1000)
            zone = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1)).intersection(whole)
            guard zone.width >= 30, zone.height >= 30 else { throw InputError("The zone is too small: give the whole box where it happens.") }
        } else if let last {
            zone = last.zone
        } else {
            throw InputError("reflex needs the zone.")
        }
        let zone = zone
        let named = (args["things"] as? [Any] ?? []).compactMap { MadeTool.object($0) }
        if named.isEmpty, let last, args["zone"] == nil {
            things = last.things
        } else {
            things = []
            for thing in named.prefix(8) {
                guard let name = thing["name"] as? String, name.range(of: "^[A-Za-z_][A-Za-z0-9_]{0,29}$", options: .regularExpression) != nil else {
                    throw InputError("The name of a thing is one word, e.g. target.")
                }
                guard !Self.taken.contains(name) else { throw InputError("“\(name)” is already something in see: choose another name.") }
                guard let x = number(thing["x"]), let y = number(thing["y"]) else { throw InputError("Point at \(name) with x and y.") }
                guard zone.insetBy(dx: -10, dy: -10).contains(CGPoint(x: x, y: y)) else { throw InputError("\(name) is outside the zone.") }
                things.append(.init(name: name, x: (x - zone.minX) / zone.width * 100, y: (y - zone.minY) / zone.height * 100))
            }
            guard !things.isEmpty else { throw InputError("reflex needs things: point at what the code speaks of.") }
            guard Set(things.map(\.name)).count == things.count else { throw InputError("Two things have the same name.") }
        }
        let written = (args["code"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty || last != nil else { throw InputError("reflex needs code, the body of tick(see, memory).") }
        code = written.isEmpty ? last?.code ?? "" : written
        guard code.utf8.count <= MadeTool.maxCode else { throw InputError("The code is too long: at most \(MadeTool.maxCode) characters.") }
        startKey = Self.key(args["start_key"]).flatMap { ["", "none", "null"].contains($0) ? nil : $0 }
        if let startKey, !Self.startKeys.contains(startKey) {
            throw InputError("start_key is one of \(Self.startKeys.sorted().joined(separator: ", ")). To start with a button, click it first.")
        }
        seconds = min(300, max(3, number(args["seconds"]) ?? 60))
    }

    /// The same program in the same place: Holo copies its last call to go on, with places from another moment.
    func repeats(_ last: Reflex) -> Bool {
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 15 }
        return code.filter { !$0.isWhitespace } == last.code.filter { !$0.isWhitespace }
            && Set(things.map(\.name)) == Set(last.things.map(\.name))
            && near(zone.minX, last.zone.minX) && near(zone.minY, last.zone.minY) && near(zone.maxX, last.zone.maxX) && near(zone.maxY, last.zone.maxY)
    }

    /// The keys that did not start it, tried one after the other. Holo pressed the same one nine times in a row although it
    /// was told each time that it did nothing.
    struct Deaf {
        var keys: [String?] = []
        /// What the screen says.
        var words = ""
        func refuses(_ reflex: Reflex) -> String? {
            guard keys.contains(reflex.startKey) else { return nil }
            let tried = keys.map { $0.map { "“\($0)”" } ?? "no start_key" }.joined(separator: ", ")
            return "Not run: it does not start that way. Already tried: \(tried)." + words + " Use another start_key, or click what starts it."
        }
    }
    /// For Holo, when it pressed keys one look at a time on a screen that goes on by itself: it does not feel its own delay.
    static func byHand(_ calls: [String], ran: Bool) -> String? {
        guard calls.contains(where: ["hotkey", "press_keys"].contains) else { return nil }
        return "The screen went on by itself while you were choosing that key: one key per look always comes too late. Call \(name)"
            + (ran ? ", or \(again) for the same program," : "") + " and let it press the keys, with start_key if a key starts it."
    }
    /// The words of the screen near the zone: the key to start with is most often written there.
    static func words(_ lines: [ScreenText.Line], near zone: CGRect) -> [String] {
        let around = zone.insetBy(dx: -100, dy: -120)
        return Array(
            lines.filter { around.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) && $0.text.count <= 80 && $0.text.filter(\.isLetter).count > 2 }
                .map(\.text).prefix(8))
    }

    /// Names that `see` already has.
    private static let taken: Set<String> = ["t", "all", "route", "steer", "eta", "dodge"]

    // MARK: what Holo is told

    private static let place: [String: Any] = ["type": "integer", "description": "0 to 1000"]
    static let schema = HoloTools.tool(
        name,
        """
        Give Hover a reflex, for what moves by itself on the screen and must be answered in time (something to follow, to line up with, to avoid): you look once every few seconds, a reflex \
        looks 30 times a second. You point at the things and name them; Hover follows them; your small JavaScript program chooses the keys.
        Write the body of tick(see, memory). It runs each time the zone changes. It returns the key to tap ("up", "down", "left", "right", \
        "space", "w", "a", "s", "d"), {hold: "up"} to keep a key down for as long as ticks return it, null for no key, or {wake: "why"} to hand back to you.
        see.NAME, for each name you gave: {x, y, w, h, vx, vy}, or null while it is not visible. x and y are its middle, from 0 to 100 across \
        and down the zone; vx and vy its speed per second.
        see.all("NAME") → every thing that looks like it, the nearest to the named one first.
        see.route(a, b) → the shortest way for a to b around all that is drawn between them, as directions, e.g. ["up", "left"], or null when there is none.
        see.steer(a, b, "vertical") → the key to hold so that a lines up with b, null once it does; or "horizontal".
        see.eta(a, b) → the seconds before a, or the first of those like it, touches b at the present speed, null if none will.
        see.dodge(a, me, "space") → the key when me must get over a or those like it, else null. It learns how long the key takes to act.
        see.t is the time in seconds. memory is an object kept between ticks. Write see. before each name.
        Build on route, steer and dodge: they know the speeds and the delays. Fixed limits of your own, such as x < 40, press too early or too late.
        Examples. Reach the exit: const way = see.route(see.me, see.exit); return way ? {hold: way[0]} : null;
        Stay in line with what moves: return see.steer(see.me, see.target, "horizontal");
        Avoid what comes: return see.dodge(see.obstacle, see.me, "space");
        Things must glide: it does not follow what jumps from one square of a board to the next.
        It ends by itself when nothing moves any more, when the time is up, or when the user speaks or touches the Mac.
        """,
        [
            "zone": [
                "type": "object", "description": "The box of the screen where it happens, and nothing around it",
                "properties": ["x1": place, "y1": place, "x2": place, "y2": place], "required": ["x1", "y1", "x2", "y2"],
            ],
            "things": [
                "type": "array", "description": "The things your code speaks of. Point at the middle of each one on the screenshot",
                "items": [
                    "type": "object",
                    "properties": ["name": ["type": "string", "description": "One word, e.g. me, target, obstacle, exit"], "x": place, "y": place],
                    "required": ["name", "x", "y"],
                ],
            ],
            "code": ["type": "string", "description": "The body of tick(see, memory)"],
            "start_key": [
                "type": "string", "description": "Only when the screen says that a key starts it: this key is pressed once the reflex is ready",
            ],
            "seconds": ["type": "integer", "description": "How long at most, 3 to 300 (default 60)"],
        ], ["zone", "things", "code"])

    /// Offered once a reflex has run.
    static let again = "reflex_again"
    static let againSchema = HoloTools.tool(
        again,
        "Run the last reflex again in the same place: the zone, the things and the code stay the same. To start over after it ended, or to go on when the time was up.",
        [
            "start_key": ["type": "string", "description": "The key that starts it again, if the screen names one: it is pressed once the reflex is ready"],
            "seconds": ["type": "integer", "description": "How long at most, 3 to 300 (default 60)"],
        ], [])

    /// The program as it runs: what `see` offers, Holo's code, and the loop that asks Hover for one look after the other.
    var program: String {
        // Holo may write the whole function instead of its body.
        let whole = code.range(of: #"(function\s+tick\b|\btick\s*=)"#, options: .regularExpression) != nil
        return Self.library + Self.opening + (whole ? code + "\nreturn tick;" : "return (see, memory) => {" + code + "\n};") + "\n})();\n"
            + """
            const __memory = {};
            let __look = hover.look({});
            while (!__look.over) {
                let out = null;
                try { out = __tick(__see(__look), __memory); } catch (e) {
                    // A thing out of sight for a moment is null: not a mistake of the code.
                    if (Object.keys(__look.alike).every(n => __look.things[n])) throw e;
                }
                __look = hover.act({ out: out === undefined ? null : out });
            }
            return "over";
            """
    }

    private static let opening = "\nconst __tick = (() => {\n"
    /// The place of a mistake, in the lines that Holo wrote.
    static func inItsLines(_ message: String) -> String {
        guard let found = message.range(of: #"\(line \d+ of the code\)"#, options: .regularExpression),
            let line = Int(message[found].filter(\.isNumber))
        else { return message }
        let before = (library + opening).filter { $0 == "\n" }.count
        return message.replacingCharacters(in: found, with: line > before ? "(line \(line - before) of the code)" : "")
    }

    static let library = #"""
        const __dirs = { up: [0, -1], right: [1, 0], down: [0, 1], left: [-1, 0] };
        const __jump = { rise: 0.35, at: null };
        const __see = look => {
            const C = look.columns, R = look.rows, see = { t: look.t };
            // The shortest way of a to b on the mesh, for the middle of a: all of a must pass.
            const walk = (a, b) => {
                const cell = (v, n) => Math.min(n - 1, Math.max(0, Math.floor(v / 100 * n)));
                const inside = (p, c, r) => Math.abs((c + 0.5) * 100 / C - p.x) <= p.w / 2 + 30 / C && Math.abs((r + 0.5) * 100 / R - p.y) <= p.h / 2 + 30 / R;
                const wall = (c, r) => c < 0 || r < 0 || c >= C || r >= R || look.taken[r][c] !== '.' && !inside(a, c, r) && !inside(b, c, r);
                const wide = Math.ceil(a.w / 200 * C), high = Math.ceil(a.h / 200 * R), known = new Int8Array(C * R);
                const free = (c, r) => {
                    if (c < 0 || r < 0 || c >= C || r >= R) return false;
                    const k = r * C + c;
                    for (let y = r - high; !known[k] && y <= r + high; y++) for (let x = c - wide; x <= c + wide; x++) if (wall(x, y)) known[k] = 2;
                    known[k] = known[k] || 1;
                    return known[k] === 1;
                };
                const to = [cell(b.x, C), cell(b.y, R)], queue = [[cell(a.x, C), cell(a.y, R), -1, null]], seen = new Uint8Array(C * R);
                seen[queue[0][1] * C + queue[0][0]] = 1;
                for (let i = 0; i < queue.length; i++) {
                    for (const d in __dirs) {
                        const c = queue[i][0] + __dirs[d][0], r = queue[i][1] + __dirs[d][1], there = c === to[0] && r === to[1];
                        if (c < 0 || r < 0 || c >= C || r >= R || seen[r * C + c] || !(there || free(c, r))) continue;
                        seen[r * C + c] = 1;
                        queue.push([c, r, i, d]);
                        if (there) { const way = []; for (let j = queue.length - 1; j; j = queue[j][2]) way.unshift(queue[j][3]); return way; }
                    }
                }
                return null;
            };
            for (const name in look.alike) see[name] = look.things[name] || null;
            see.all = name => look.alike[name] || [];
            see.route = (a, b) => a && b ? walk(a, b) : null;
            see.steer = (a, b, way) => {
                if (!a || !b) return null;
                const v = way !== 'horizontal', d = v ? b.y - a.y : b.x - a.x;
                return Math.abs(d) <= (v ? a.h : a.w) / 4 ? null : { hold: v ? (d > 0 ? 'down' : 'up') : (d > 0 ? 'right' : 'left') };
            };
            // The first of those like a to touch b, and in how many seconds.
            const first = (a, b) => {
                // Two sides close in on each other, one axis at a time; they touch when both have.
                const gap = (p, q, size, vp, vq) => {
                    const far = Math.abs(p - q) - size / 2, v = (vq - vp) * Math.sign(p - q);
                    return far <= 0 ? 0 : v > 0 ? far / v : Infinity;
                };
                let best = { t: Infinity, one: null };
                const own = Object.keys(look.things).find(n => look.things[n] === a);
                for (const one of own ? look.alike[own] : [a]) {
                    const t = Math.max(gap(one.x, b.x, one.w + b.w, one.vx, b.vx), gap(one.y, b.y, one.h + b.h, one.vy, b.vy));
                    if (t < best.t) best = { t, one };
                }
                return best;
            };
            see.eta = (a, b) => {
                const t = a && b ? first(a, b).t : Infinity;
                return isFinite(t) ? t : null;
            };
            see.dodge = (a, me, key) => {
                if (!me) return null;
                const J = __jump;
                if (J.at !== null) {
                    // In the air: how long it takes to the top is learnt for the next time.
                    if (me.y < J.top) { J.top = me.y; J.topAt = look.t; }
                    if (look.t - J.at < 0.12 || me.y < J.from - 1 && look.t - J.at < 2) return null;
                    if (J.from - J.top > 3) J.rise = Math.min(1, Math.max(0.08, J.topAt - J.at));
                    J.at = null;
                }
                if (!a) return null;
                const { t, one } = first(a, me);
                if (!one) return null;
                // At the top when the middle of what comes is right below.
                const half = (one.w + me.w) / 2 / Math.max(1, Math.abs(one.vx - me.vx));
                if (t > Math.max(0.05, J.rise - half)) return null;
                J.at = look.t; J.from = J.top = me.y; J.topAt = look.t;
                return key || 'space';
            };
            return see;
        };
        """#
}

extension LocalEye.Look {
    /// For the program. `names`: also those that are not visible now.
    func json(_ names: [String]) -> [String: Any] {
        func one(_ t: LocalEye.Thing) -> [String: Any] {
            func short(_ v: Double) -> Double { (v * 100).rounded() / 100 }
            return ["x": short(t.x), "y": short(t.y), "w": short(t.w), "h": short(t.h), "vx": short(t.vx), "vy": short(t.vy)]
        }
        return [
            "t": (time * 1000).rounded() / 1000, "columns": columns, "rows": rows, "taken": taken, "things": things.mapValues(one),
            "alike": Dictionary(uniqueKeysWithValues: names.map { ($0, (alike[$0] ?? things[$0].map { [$0] } ?? []).map(one)) }),
        ]
    }
}

/// Runs a reflex: looks, lets the program choose, presses. It knows no screen and no keyboard, so that a self-test can play.
@MainActor final class ReflexRun {
    /// What it works on.
    struct World {
        /// A number that changes with each new picture.
        var revision: () -> UInt64
        /// The zone now. Nil: it may not be looked at.
        var pixels: () -> Pixels?
        var tap: (String) async throws -> Void
        /// Keeps a key down, or lets it go.
        var hold: (String, Bool) throws -> Void
        /// Why it must stop now, for a reason that is not in the picture.
        var stop: () -> String?
        /// The words near the zone.
        var words: () async -> [String] = { [] }
        var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var sleep: (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }
    }

    let reflex: Reflex, eye: LocalEye
    private let world: World
    private var began: TimeInterval = 0
    private var held: String?
    /// The key of the last ticks, and when it was last pressed: the same answer picture after picture is one press.
    private var pressed: (key: String, at: TimeInterval)?
    private var seenRevision: UInt64?
    private var last: LocalEye.Look?
    private var lastMove: TimeInterval = 0, lastTick: TimeInterval = 0
    private var hasMoved = false
    private var tail: [String] = []
    /// Something moved: the zone, the things and the start were right.
    var worked: Bool { hasMoved }

    private(set) var looks = 0, ticks = 0
    private(set) var keys: [String: Int] = [:]
    /// Seconds spent on looking, for the log.
    private(set) var looking = 0.0
    private(set) var why = ""
    /// Nothing ever moved: the start_key was not the right one.
    private(set) var waited = false
    private(set) var screenWords = ""

    init(_ reflex: Reflex, eye: LocalEye, world: World) {
        self.reflex = reflex; self.eye = eye; self.world = world
    }

    /// Nothing moves any more: it is over. Before anything moved it may still be starting.
    static let still = 2.5, slowStart = 3.0

    /// Runs to its end, and says what happened. Throws what Holo must correct in its program.
    func run() async throws -> String {
        defer { letGo() }
        var limits = ToolSandbox.Limits()
        limits.compute = 2
        limits.calls = Int(reflex.seconds) * 100 + 100
        limits.total = reflex.seconds + 30
        began = world.now()
        lastMove = began
        do {
            _ = try await ToolSandbox.run(reflex.program, args: [:], limits: limits) { name, args in
                switch name {
                case "look":
                    // The program is ready: only now does it start.
                    if let key = self.reflex.startKey, self.world.stop() == nil {
                        do { try await self.world.tap(key) } catch { return .value(self.over((error as? InputError)?.message ?? "\(error)")) }
                    }
                    self.began = self.world.now()
                    self.lastMove = self.began
                    return .value(await self.next())
                case "act":
                    self.ticks += 1
                    if let end = await self.act(args["out"]) { return .value(self.over(end)) }
                    return .value(await self.next())
                default: return .refused("There is no hover in a reflex: return the key.")
                }
            }
        } catch {
            guard let error = error as? InputError else { throw error }
            letGo()
            throw InputError(
                Reflex.inItsLines(error.message) + (ticks > 0 ? " It had run \(Self.short(world.now() - began)) s.\n" + story : " No key was pressed."))
        }
        return report
    }

    private func idle() async -> String {
        waited = true
        let words = await world.words()
        if !words.isEmpty { screenWords = " The screen says: " + words.map { "“\($0)”" }.joined(separator: ", ") + "." }
        let tried = reflex.startKey.map { "“\($0)” does not start it" } ?? "it waits for something"
        return "nothing moved: \(tried).\(screenWords) If a key is named there, call reflex_again with that start_key; if it is a button, click it. "
            + "If it was moving, point at the right things"
    }

    private func over(_ reason: String) -> [String: Any] {
        why = reason
        letGo()
        return ["over": true]
    }

    private func letGo() {
        if let held { try? world.hold(held, false) }
        held = nil
    }

    /// The next picture worth a tick.
    private func next() async -> [String: Any] {
        while true {
            if Task.isCancelled { return over("the task was stopped") }
            if let stop = world.stop() { return over(stop) }
            let now = world.now()
            if now - began >= reflex.seconds { return over("the \(Self.short(reflex.seconds)) s are up; it was still going") }
            if now - lastMove > (hasMoved ? Self.still : Self.slowStart) {
                return over(hasMoved ? "nothing has moved for \(Self.still) s" : await idle())
            }
            let revision = world.revision()
            guard revision != seenRevision || last == nil else {
                // The program may count on time too.
                if let last, now - lastTick > 0.1 { return tick(last, now) }
                await world.sleep(0.003)
                continue
            }
            seenRevision = revision
            let started = world.now()
            guard let pixels = world.pixels() else { return over("the screen can no longer be seen") }
            let look = eye.look(pixels, at: started - began)
            looking += world.now() - started
            looks += 1
            if let last, Self.moved(last, look) { hasMoved = true; lastMove = now }
            last = look
            return tick(look, now)
        }
    }

    private func tick(_ look: LocalEye.Look, _ now: TimeInterval) -> [String: Any] {
        lastTick = now
        var look = look
        look.time = now - began
        return look.json(eye.names)
    }

    private static func moved(_ a: LocalEye.Look, _ b: LocalEye.Look) -> Bool {
        for (name, thing) in b.things {
            guard let before = a.things[name] else { return true }
            if hypot(thing.x - before.x, thing.y - before.y) > 0.5 { return true }
        }
        return false
    }

    /// What the program returned. A text ends the run.
    private func act(_ out: Any?) async -> String? {
        var taps: [String] = [], keep: String?
        if let object = out as? [String: Any] {
            if let wake = object["wake"] {
                // “No me: it is over”, on the first picture: it is only not told from the others yet.
                if !hasMoved, eye.names.contains(where: { last?.things[$0] == nil }) { return nil }
                return "the program handed back: \((wake as? String ?? "\(wake)").prefix(200))"
            }
            keep = Reflex.key(object["hold"])
            if let tap = Reflex.key(object["tap"] ?? object["key"]) { taps = [tap] }
        } else if let list = out as? [Any] {
            taps = list.prefix(4).compactMap(Reflex.key)
        } else if let key = Reflex.key(out) {
            taps = [key]
        }
        for key in taps + [keep].compactMap({ $0 }) where !Reflex.keys.contains(key) {
            return "the program returned “\(key.prefix(20))”, which is not one of the keys \(Reflex.keys.sorted().joined(separator: ", "))"
        }
        let now = world.now()
        do {
            if keep != held {
                letGo()
                if let keep {
                    try world.hold(keep, true)
                    held = keep
                    note(keep, "hold ")
                }
            }
            // A choice repeated at each picture while it is being obeyed is one press, tried again if it lasts.
            if taps.count == 1, let pressed, pressed.key == taps[0], now - pressed.at < 0.25 { return nil }
            pressed = nil
            for key in taps where key != held {
                try await world.tap(key)
                note(key, "")
                pressed = (key, now)
            }
        } catch {
            return world.stop() ?? (error as? InputError)?.message ?? "\(error)"
        }
        return nil
    }

    private func note(_ key: String, _ how: String) {
        keys[key, default: 0] += 1
        let places = last?.things.sorted { $0.key < $1.key }.map { "\($0.key) \(Int($0.value.x)),\(Int($0.value.y))" }
        tail = tail.suffix(4) + ["\(Self.short(world.now() - began)) s: \((places ?? []).joined(separator: "; ")) → \(how)\(key)"]
    }

    private static func short(_ s: Double) -> String { String(format: s < 10 ? "%.1f" : "%.0f", s) }

    /// What Holo needs to correct its program.
    private var story: String {
        let count = keys.values.reduce(0, +)
        let which = keys.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        var text = "\(looks) looks, \(count) key presses" + (count > 0 ? " (\(which))" : "") + "."
        let missing = eye.names.filter { last?.things[$0] == nil }
        if !missing.isEmpty { text += " Not visible at the end: \(missing.joined(separator: ", "))." }
        if !tail.isEmpty { text += "\nThe last presses:\n" + tail.joined(separator: "\n") }
        return text
    }

    /// Said when it ended on a program that worked everything out by itself: run again as it is, it fails again.
    private var advice: String {
        guard why.hasPrefix("nothing has moved"),
            reflex.code.range(of: #"see\s*\.\s*(route|steer|dodge)\b"#, options: .regularExpression) == nil
        else { return "" }
        return "\nIf it ended badly, this program is why: do not run it again as it is. Write it with see.dodge (avoid what comes), see.steer "
            + "(line up with something) or see.route (go somewhere), which work out the moment and the way."
    }

    private var report: String {
        "The reflex ran \(Self.short(world.now() - began)) s and ended: \(why). " + story + advice
    }
}
