import CoreGraphics
import Foundation

/// A drawing to reproduce (a system sketched on paper and held up to the camera, a whiteboard, an
/// image), as boxes with their exact text and arrows between them; then drawn on Excalidraw in one
/// paste instead of shape by shape with the mouse (slow, and Holo lost track of its tools).
///
/// - `read`: Holo transcribes a sharp image (the camera, or the screen at full resolution) into
///   nodes and edges, with positions on a 0–1000 grid of the drawing.
/// - `excalidrawClipboard`: Excalidraw's own clipboard format (rectangles, ellipses, diamonds with
///   bound text; arrows bound to their boxes), pasted with cmd+v on the canvas.
public struct Diagram: Sendable, Equatable {
    public struct Node: Sendable, Equatable { public var id: String, text: String, shape: String, x: Double, y: Double, w: Double, h: Double }
    public struct Edge: Sendable, Equatable { public var from: String, to: String, text: String, dashed: Bool, both: Bool }
    public var nodes: [Node]
    public var edges: [Edge]
    public var title: String?

    public var summary: String {
        let names = nodes.filter { $0.shape != "text" }.map(\.text).filter { !$0.isEmpty }.prefix(8).joined(separator: ", ")
        return "\(nodes.count) boxes or texts and \(edges.count) arrows" + (names.isEmpty ? "" : ": " + names)
    }

    // MARK: reading

    static let tool: [String: Any] = [
        "type": "function",
        "function": [
            "name": "diagram",
            "description": "The diagram in the image: every box, shape or free text with its exact words, and every arrow or line between them.",
            "parameters": [
                "type": "object",
                "properties": [
                    "title": ["type": "string", "description": "The diagram's title, if one is written"],
                    "nodes": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "id": ["type": "string", "description": "Short unique id, e.g. n1"],
                                "text": ["type": "string", "description": "The exact words written in it, as written (keep the case and spelling)"],
                                "shape": [
                                    "type": "string", "enum": ["rectangle", "ellipse", "diamond", "text"],
                                    "description": "rectangle for a box, ellipse for a circle or oval, diamond for a decision, text for words with no shape",
                                ],
                                "x": ["type": "integer", "description": "Left edge, 0-1000 across the drawing"],
                                "y": ["type": "integer", "description": "Top edge, 0-1000 down the drawing"],
                                "w": ["type": "integer", "description": "Width, 0-1000"],
                                "h": ["type": "integer", "description": "Height, 0-1000"],
                            ], "required": ["id", "text", "shape", "x", "y", "w", "h"],
                        ],
                    ],
                    "edges": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "from": ["type": "string", "description": "id of the node the arrow starts from"],
                                "to": ["type": "string", "description": "id of the node the arrow points to"],
                                "text": ["type": "string", "description": "Words written on the arrow, if any"],
                                "dashed": ["type": "boolean"], "both": ["type": "boolean", "description": "Arrowheads at both ends"],
                            ], "required": ["from", "to"],
                        ],
                    ],
                ],
                "required": ["nodes", "edges"],
            ],
        ],
    ]

    /// Holo transcribes the image three times in parallel (~1.7 s, like one) and the most complete
    /// reading wins: one reading alone sometimes dropped every arrow or their words.
    public static func read(_ jpeg: Data, client: HoloClient, model: String, hint: String? = nil, tries: Int = 4) async throws -> Diagram {
        let readings: [Diagram] = await withTaskGroup(of: Diagram?.self) { group in
            // Different readings (identical requests get identical answers): one strict, others freer, one focused on arrows.
            for k in 0..<max(1, tries) {
                group.addTask { try? await readOnce(jpeg, client: client, model: model, hint: hint, variant: k) }
            }
            var all: [Diagram] = []
            for await d in group { if let d { all.append(d) } }
            return all
        }
        guard var best = readings.max(by: { $0.completeness < $1.completeness }) else {
            throw NSError(domain: "Hover", code: 1, userInfo: [NSLocalizedDescriptionKey: "Holo could not read a diagram in the image."])
        }
        best.borrowWords(from: readings)
        return best
    }

    /// Words another reading saw on the same arrow (same boxes, by their text), or a title, fill the gaps.
    mutating func borrowWords(from others: [Diagram]) {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let mine = Dictionary(nodes.map { ($0.id, key($0.text)) }, uniquingKeysWith: { a, _ in a })
        for i in edges.indices where edges[i].text.isEmpty {
            let want = (mine[edges[i].from] ?? "", mine[edges[i].to] ?? "")
            for o in others {
                let theirs = Dictionary(o.nodes.map { ($0.id, key($0.text)) }, uniquingKeysWith: { a, _ in a })
                if let e = o.edges.first(where: { !$0.text.isEmpty && (theirs[$0.from] ?? "", theirs[$0.to] ?? "") == want }) {
                    edges[i].text = e.text; break
                }
            }
        }
        if title == nil { title = others.compactMap(\.title).first }
    }

    /// How much of a drawing a reading caught: boxes, arrows, words on arrows, a title.
    var completeness: Int {
        nodes.count * 3 + edges.count * 3 + edges.filter { !$0.text.isEmpty }.count + nodes.filter { !$0.text.isEmpty }.count + (title == nil ? 0 : 1)
    }

    static func readOnce(_ jpeg: Data, client: HoloClient, model: String, hint: String?, variant: Int = 0) async throws -> Diagram {
        var options = HoloClient.Options()
        options.model = model
        options.thinking = false
        options.maxTokens = 3000
        options.temperature = variant == 0 ? 0 : 0.6
        let focus =
            variant % 2 == 1 ? " Look closely at every arrow: most arrows have a word or two written next to them; put those words in the arrow's text." : ""
        let text =
            "Transcribe this hand-drawn or printed diagram exactly: each box or shape with the exact words in it, free texts "
            + "(a title, notes), and each arrow or line: which box it starts from, which it points to, and the words written along it "
            + "(put them in the arrow's text, not as free texts). Keep the layout: positions on a 0-1000 grid. "
            + "Answer with the diagram tool." + focus + (hint.map { " The user says: \($0)" } ?? "")
        let messages: [Message] = [
            .system("You read diagrams from photos and screenshots and transcribe them faithfully."),
            .user([.jpeg(jpeg), .text(text)]),
        ]
        for try await event in client.stream(messages: messages, tools: [tool], options: options) {
            if case .toolCall(let call) = event, call.name == "diagram", let d = parse(call.args) { return d }
        }
        throw NSError(domain: "Hover", code: 1, userInfo: [NSLocalizedDescriptionKey: "Holo could not read a diagram in the image."])
    }

    public static func parse(_ args: [String: Any]) -> Diagram? {
        func num(_ v: Any?) -> Double? {
            if let d = v as? Double { return d }; if let i = v as? Int { return Double(i) }
            if let s = v as? String { return Double(s) }; return nil
        }
        let nodes: [Node] = (args["nodes"] as? [[String: Any]] ?? []).enumerated().compactMap { i, n in
            let text = (n["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let shape = ["rectangle", "ellipse", "diamond", "text"].contains(n["shape"] as? String ?? "") ? n["shape"] as! String : "rectangle"
            guard let x = num(n["x"]), let y = num(n["y"]) else { return nil }
            return Node(
                id: (n["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "n\(i + 1)", text: text, shape: shape,
                x: x, y: y, w: max(20, num(n["w"]) ?? 160), h: max(14, num(n["h"]) ?? 70))
        }
        guard !nodes.isEmpty else { return nil }
        let ids = Set(nodes.map(\.id))
        let edges: [Edge] = (args["edges"] as? [[String: Any]] ?? []).compactMap { e in
            guard let f = e["from"] as? String, let t = e["to"] as? String, ids.contains(f), ids.contains(t), f != t else { return nil }
            return Edge(
                from: f, to: t, text: (e["text"] as? String ?? "").trimmingCharacters(in: .whitespaces),
                dashed: e["dashed"] as? Bool ?? false, both: e["both"] as? Bool ?? false)
        }
        return Diagram(nodes: nodes, edges: edges, title: (args["title"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Boxes almost on one row (or column) are put exactly on it, and boxes of a row get one size:
    /// a hand drawing read a few units off still draws straight arrows.
    static func tidy(_ nodes: [Node], tolerance: Double = 60) -> [Node] {
        var out = nodes
        let boxes = out.indices.filter { out[$0].shape != "text" }
        // Rows: centres within `tolerance` share one centre line; columns likewise.
        func centreY(_ i: Int) -> Double { out[i].y + out[i].h / 2 }
        func centreX(_ i: Int) -> Double { out[i].x + out[i].w / 2 }
        func groups(_ centre: (Int) -> Double) -> [[Int]] {
            var gs: [[Int]] = []
            for i in boxes {
                let c = centre(i)
                if let g = gs.firstIndex(where: { g in g.contains { abs(centre($0) - c) < tolerance } }) { gs[g].append(i) } else { gs.append([i]) }
            }
            return gs.filter { $0.count > 1 }
        }
        for g in groups(centreY) {
            let h: Double = g.map { out[$0].h }.max() ?? 0
            let c: Double = g.map { centreY($0) }.reduce(0, +) / Double(g.count)
            for i in g { out[i].h = h; out[i].y = c - h / 2 }
        }
        for g in groups(centreX) {
            let w: Double = g.map { out[$0].w }.max() ?? 0
            let c: Double = g.map { centreX($0) }.reduce(0, +) / Double(g.count)
            for i in g { out[i].w = w; out[i].x = c - w / 2 }
        }
        return out
    }

    // MARK: drawing by hand (Excalidraw)

    /// One gesture on the Excalidraw canvas, in global screen points.
    public enum Stroke: Sendable {
        case tool(String)  // the tool's key: r, o, d, a, t
        case drag(CGPoint, CGPoint)  // a shape or an arrow, corner to corner / end to end
        case label(String)  // Enter on the selected shape, the text, Escape
        case text(CGPoint, String)  // free text: click, type, Escape
        case arrowLabel(CGPoint, String)  // double-click the arrow's middle, the text, Escape
    }

    /// The drawing as a person would make it: boxes in reading order, each with its words, then the
    /// arrows with theirs; laid out to fit `region` (the empty canvas), keeping the drawing's proportions.
    public func handPlan(in region: CGRect) -> [(caption: String, strokes: [Stroke])] {
        let tidy = Self.tidy(nodes)
        func clean(_ t: String) -> String { t.replacingOccurrences(of: "\n", with: " ") }
        func minSize(_ n: Node) -> CGSize {
            let len = Double(clean(n.text).count)
            return n.shape == "text" ? CGSize(width: len * 11, height: 28) : CGSize(width: len * 11 + 44, height: 60)
        }
        let bx0 = tidy.map(\.x).min() ?? 0, by0 = tidy.map(\.y).min() ?? 0
        let bx1 = tidy.map { $0.x + $0.w }.max() ?? 1000, by1 = tidy.map { $0.y + $0.h }.max() ?? 1000
        let k = min(region.width / max(1, bx1 - bx0), region.height / max(1, by1 - by0), 1.6)
        let ox = region.minX + (region.width - (bx1 - bx0) * k) / 2, oy = region.minY + (region.height - (by1 - by0) * k) / 2
        var rects: [String: (CGRect, String)] = [:]
        var plan: [(String, [Stroke])] = []
        for n in tidy.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
            let m = minSize(n)
            var r = CGRect(x: ox + (n.x - bx0) * k, y: oy + (n.y - by0) * k, width: max(n.w * k, m.width), height: max(n.h * k, m.height))
            if n.shape == "diamond" { r = r.insetBy(dx: -r.width * 0.12, dy: -r.height * 0.12) }  // a diamond's text needs room
            rects[n.id] = (r, n.shape)
            let text = clean(n.text)
            if n.shape == "text" {
                guard !text.isEmpty else { continue }
                plan.append((text, [.tool("t"), .text(CGPoint(x: r.minX, y: r.midY), text)]))
            } else {
                let key = ["ellipse": "o", "diamond": "d"][n.shape] ?? "r"
                plan.append(
                    (
                        text.isEmpty ? n.shape : text,
                        [.tool(key), .drag(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY))]
                            + (text.isEmpty ? [] : [.label(text)])
                    ))
            }
        }
        // An arrow starts and ends just inside its boxes, so Excalidraw binds it to both.
        func end(_ id: String, toward p: CGPoint) -> CGPoint? {
            guard let (r, shape) = rects[id] else { return nil }
            let dx = p.x - r.midX, dy = p.y - r.midY
            guard dx != 0 || dy != 0 else { return CGPoint(x: r.midX, y: r.midY) }
            let inset = 10.0
            let sx = dx == 0 ? Double.infinity : (r.width / 2 - inset) / abs(dx), sy = dy == 0 ? Double.infinity : (r.height / 2 - inset) / abs(dy)
            let s = min(sx, sy) * (shape == "rectangle" ? 1 : 0.7)
            return CGPoint(x: r.midX + dx * s, y: r.midY + dy * s)
        }
        for e in edges {
            guard let a = rects[e.from]?.0, let b = rects[e.to]?.0,
                let p0 = end(e.from, toward: CGPoint(x: b.midX, y: b.midY)), let p1 = end(e.to, toward: CGPoint(x: a.midX, y: a.midY))
            else { continue }
            var strokes: [Stroke] = [.tool("a"), .drag(p0, p1)]
            if !e.text.isEmpty { strokes.append(.arrowLabel(CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2), clean(e.text))) }
            plan.append((e.text.isEmpty ? "arrow" : e.text, strokes))
        }
        return plan
    }

    // MARK: drawing (Excalidraw)

    /// Excalidraw's clipboard JSON for the diagram, laid out on a canvas `width` units wide.
    public func excalidrawClipboard(width: Double = 1400) -> String {
        var rng = SystemRandomNumberGenerator()
        func seed() -> Int { Int.random(in: 1...2_000_000_000, using: &rng) }
        let now = Int(Date().timeIntervalSince1970 * 1000)
        let k = width / 1000
        func base(_ type: String, _ id: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [String: Any] {
            [
                "type": type, "id": id, "x": x, "y": y, "width": w, "height": h, "angle": 0, "strokeColor": "#1e1e1e",
                "backgroundColor": "transparent", "fillStyle": "solid", "strokeWidth": 2, "strokeStyle": "solid", "roughness": 1,
                "opacity": 100, "groupIds": [String](), "frameId": NSNull(), "seed": seed(), "version": 1, "versionNonce": seed(),
                "isDeleted": false, "boundElements": [[String: Any]](), "updated": now, "link": NSNull(), "locked": false,
            ]
        }
        let fontSize = 20.0
        func textSize(_ s: String, _ size: Double) -> (Double, Double) {
            let lines = s.components(separatedBy: "\n")
            return (Double(lines.map(\.count).max() ?? 1) * size * 0.56 + 4, Double(lines.count) * size * 1.25)
        }
        func textElement(_ id: String, _ text: String, cx: Double, cy: Double, container: String?, size: Double = fontSize) -> [String: Any] {
            let (w, h) = textSize(text, size)
            var t = base("text", id, cx - w / 2, cy - h / 2, w, h)
            t["text"] = text; t["originalText"] = text; t["fontSize"] = size; t["fontFamily"] = 5
            t["textAlign"] = "center"; t["verticalAlign"] = "middle"; t["containerId"] = container ?? NSNull()
            t["lineHeight"] = 1.25; t["autoResize"] = true
            return t
        }
        var elements: [[String: Any]] = []
        var boxes: [String: (x: Double, y: Double, w: Double, h: Double)] = [:]
        var bound: [String: [[String: Any]]] = [:]
        for n in Self.tidy(nodes) {
            let (tw, th) = textSize(n.text, fontSize)
            let w = max(n.w * k, n.shape == "text" ? tw : tw + 40), h = max(n.h * k, n.shape == "text" ? th : th + 30)
            let x = n.x * k, y = n.y * k
            boxes[n.id] = (x, y, w, h)
            if n.shape == "text" {
                elements.append(textElement(n.id, n.text, cx: x + w / 2, cy: y + h / 2, container: nil))
            } else {
                var e = base(n.shape, n.id, x, y, w, h)
                if n.shape == "rectangle" { e["roundness"] = ["type": 3] } else { e["roundness"] = ["type": 2] }
                elements.append(e)
                if !n.text.isEmpty {
                    let tid = n.id + "-text"
                    elements.append(textElement(tid, n.text, cx: x + w / 2, cy: y + h / 2, container: n.id))
                    bound[n.id, default: []].append(["type": "text", "id": tid])
                }
            }
        }
        // Arrows from the edge of one box to the edge of the other, bound to both.
        func edgePoint(_ b: (x: Double, y: Double, w: Double, h: Double), toward p: (Double, Double), gap: Double = 6) -> (Double, Double) {
            let cx = b.x + b.w / 2, cy = b.y + b.h / 2
            let dx = p.0 - cx, dy = p.1 - cy
            guard dx != 0 || dy != 0 else { return (cx, cy) }
            let sx = dx == 0 ? Double.infinity : (b.w / 2 + gap) / abs(dx), sy = dy == 0 ? Double.infinity : (b.h / 2 + gap) / abs(dy)
            let s = min(sx, sy)
            return (cx + dx * s, cy + dy * s)
        }
        for (i, e) in edges.enumerated() {
            guard let a = boxes[e.from], let b = boxes[e.to] else { continue }
            let ca = (a.x + a.w / 2, a.y + a.h / 2), cb = (b.x + b.w / 2, b.y + b.h / 2)
            let p0 = edgePoint(a, toward: cb), p1 = edgePoint(b, toward: ca)
            let id = "edge\(i + 1)"
            var arrow = base("arrow", id, p0.0, p0.1, abs(p1.0 - p0.0), abs(p1.1 - p0.1))
            arrow["points"] = [[0.0, 0.0], [p1.0 - p0.0, p1.1 - p0.1]]
            arrow["startBinding"] = ["elementId": e.from, "focus": 0, "gap": 6]
            arrow["endBinding"] = ["elementId": e.to, "focus": 0, "gap": 6]
            arrow["startArrowhead"] = e.both ? "arrow" : NSNull()
            arrow["endArrowhead"] = "arrow"
            arrow["lastCommittedPoint"] = NSNull()
            arrow["roundness"] = ["type": 2]
            arrow["elbowed"] = false
            if e.dashed { arrow["strokeStyle"] = "dashed" }
            if !e.text.isEmpty {
                let tid = id + "-text"
                arrow["boundElements"] = [["type": "text", "id": tid]]
                elements.append(arrow)
                elements.append(textElement(tid, e.text, cx: (p0.0 + p1.0) / 2, cy: (p0.1 + p1.1) / 2, container: id, size: 16))
            } else {
                elements.append(arrow)
            }
            bound[e.from, default: []].append(["type": "arrow", "id": id])
            bound[e.to, default: []].append(["type": "arrow", "id": id])
        }
        if let title, !title.isEmpty, !nodes.contains(where: { $0.text == title }) {
            let minX = boxes.values.map(\.x).min() ?? 0, minY = boxes.values.map(\.y).min() ?? 0
            var t = textElement("title", title, cx: minX + 160, cy: minY - 50, container: nil, size: 28)
            t["textAlign"] = "left"
            elements.append(t)
        }
        for i in elements.indices {
            if let id = elements[i]["id"] as? String, let b = bound[id] {
                elements[i]["boundElements"] = (elements[i]["boundElements"] as? [[String: Any]] ?? []) + b
            }
        }
        let payload: [String: Any] = ["type": "excalidraw/clipboard", "elements": elements, "files": [String: Any]()]
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
