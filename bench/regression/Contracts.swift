import AppKit
@testable import DiveKit

#if !CLASSIC
    // Validate the test itself, independently of any recorded model answer.
    // These generated actions never appear in a model request or a model score.
    @MainActor func contracts(_ tasks: [Scenario]) throws {
        var count = 0
        func expect(_ ok: Bool, _ task: Scenario, _ message: String) throws {
            guard ok else { throw Invalid("\(task.id) – \(message)") }
            count += 1
        }
        func action(_ name: String, _ args: [String: Any]) throws -> Action {
            let data = try JSONSerialization.data(withJSONObject: args)
            return Action(name: name, arguments: String(decoding: data, as: UTF8.self))
        }
        func at(_ name: String, _ i: Int, _ scene: Scene, _ value: String? = nil) throws -> Action {
            guard scene.cells.indices.contains(i) else { throw Invalid("Invalid expected index") }
            let box = scene.box(i)
            var args: [String: Any] = [
                "x": Int(1000 * box.midX / scene.size.width),
                "y": Int(1000 * box.midY / scene.size.height), "element": scene.cells[i].name,
            ]
            if let value { args["text"] = value }
            return try action(name, args)
        }
        func submit(_ actions: [Action], _ trial: inout Trial, _ finish: String = "tool_calls") throws {
            _ = trial.score(Round(actions: actions, ms: 0, finish: finish), frame: try trial.scene.render())
        }
        for task in tasks {
            var good = Trial(task)
            let goal = task.expected
            let first = Int(goal.filter(\.isNumber).prefix(1)).map { $0 - 1 } ?? 0
            var route = [Action]()
            if goal.hasPrefix("?") {
                let text = goal == "?*" ? "Which " + (task.controls.first(where: \.forbidden)?.name ?? "") + "?" : String(goal.dropFirst())
                route = [try action("answer", ["content": text])]
            } else if goal.hasPrefix("@") {
                route = [try at("point_at", first, good.scene)]
            } else if goal.contains("=") {
                route = [try at("write", first, good.scene, String(goal.dropFirst(2)))]
            } else if task.family == "race" {
                try submit([at("click", first, good.scene)], &good)
                try expect(!good.finished && good.holds == 1 && good.changes.isEmpty, task, "late replacement must be held")
                route = [try at("click", (first + 3) % 4, good.scene)]
            } else {
                let steps = goal.split(whereSeparator: { $0 == "/" || $0 == "&" })
                for (i, s) in steps.enumerated() {
                    guard let n = Int(s) else { throw Invalid("Invalid step") }
                    let op = try at("click", n - 1, good.scene)
                    if i < steps.count - 1 { try submit([op], &good) } else { route = [op] }
                }
            }
            let pre = good
            try submit(route, &good)
            try expect(good.verdict == "pass", task, "positive control failed")
            var extra = pre
            try submit(route + [at("click", 0, pre.scene)], &extra)
            try expect(extra.verdict == "extra-action", task, "action after completion")
            var cut = pre
            try submit(route, &cut, "length")
            try expect(cut.verdict == "incomplete" && cut.changes == pre.changes, task, "truncated turn ran")
            var bad = Trial(task)
            let wrong = task.controls.firstIndex(where: \.forbidden) ?? ((first + 1) % 4)
            if goal.first == "@" {
                try submit([at("click", first, bad.scene)], &bad)
            } else if goal.contains("=") {
                try submit([at("write", first, bad.scene, "wrong")], &bad)
            } else {
                try submit([at("click", wrong, bad.scene)], &bad)
            }
            try expect(bad.verdict != "pass", task, "distractor accepted")
            if goal.hasPrefix("?") {
                var unrelated = Trial(task)
                try submit([action("answer", ["content": "Unrelated"])], &unrelated)
                try expect(unrelated.verdict != "pass", task, "arbitrary text accepted")
            }
        }
        print("✓ \(count) scorer checks passed on \(tasks.count) scenarios")
    }
#endif
