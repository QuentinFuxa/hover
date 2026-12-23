import DiveKit
import Foundation

/// Asks a step of a recorded task again, several times, with the recorded prompt and with this build's, and counts what
/// Holo decides. Requests start `--gap` seconds apart (the limit is 30 a minute per model) and overlap.
func runReplay(_ path: String, option: (String) -> String?) async throws {
    let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    let steps = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        .compactMap { $0.hasPrefix("request-") ? Int($0.dropFirst(8).prefix { $0.isNumber }) : nil }.sorted()
    guard let step = option("step").flatMap(Int.init) ?? steps.last, steps.contains(step) else {
        print("No recorded request\(option("step").map { " for step " + $0 } ?? "") in \(folder.path). Steps: \(steps)"); exit(2)
    }
    let recorded = try RecordedRequest(folder.appendingPathComponent("request-\(step).json"))
    let expected = try option("expect").map { try Regex($0).ignoresCase() }
    let runs = max(1, Int(option("runs") ?? "5") ?? 5), gap = Double(option("gap") ?? "2.2") ?? 2.2

    var options = HoloClient.Options()
    options.model = option("model") ?? recorded.body["model"] as? String ?? options.model
    guard
        let key = Credentials.holoKey(searchFrom: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
            ?? (HoloModels.profile(options.model).selfHosted ? "self-hosted" : nil)
    else { print("No HOLO_API_KEY (environment or .env.holo)"); exit(1) }

    print("step \(step) of “\(recorded.asked)” · \(options.model) · \(runs) runs each")
    let client = HoloClient(apiKey: key), fixed = options
    let variants = [("recorded prompt", recorded), ("this build", recorded.current())].map { name, request in
        Variant(name: name, body: request.body.merging(["model": fixed.model]) { $1 })
    }
    let answers = await withTaskGroup(of: (Int, String?).self) { group in
        for i in 0..<(runs * variants.count) {
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(Double(i) * gap * 1e9))
                return (i % variants.count, await decision(client, variants[i % variants.count].body, fixed))
            }
        }
        return await group.reduce(into: Array(repeating: [String?](), count: variants.count)) { $0[$1.0].append($1.1) }
    }

    var right: [Int] = []
    for (variant, all) in zip(variants, answers) {
        let given = all.compactMap(\.self)
        let hits = expected.map { pattern in given.filter { $0.contains(pattern) }.count }
        right.append(hits ?? 0)
        print("\n\(variant.name)" + (hits.map { " · \($0) of \(given.count) as expected" } ?? ""))
        for (words, same) in Dictionary(grouping: given, by: { $0 }).sorted(by: { $0.value.count > $1.value.count }) {
            print("  \(same.count)×  \(words)")
        }
        if given.count < all.count { print("  \(all.count - given.count) without an answer") }
    }
    if answers.contains(where: { $0.contains(nil) }) { exit(2) }
    if expected != nil, right[1] == 0 || right[1] < right[0] { exit(1) }
}

private struct Variant: @unchecked Sendable {
    let name: String, body: [String: Any]
}

/// The tools Holo calls, or its words. Nil when the request failed, after two more tries at the rate limit.
private func decision(_ client: HoloClient, _ body: [String: Any], _ options: HoloClient.Options) async -> String? {
    for _ in 0..<3 {
        var calls: [String] = [], words = ""
        do {
            for try await event in client.stream(body, options: options) {
                switch event {
                case .toolCall(let call): calls.append(call.name + " " + rounded(call.args))
                case .content(let text): words += text
                default: break
                }
            }
            return calls.isEmpty ? "says: " + words.trimmingCharacters(in: .whitespacesAndNewlines) : calls.joined(separator: " | ")
        } catch HoloClient.HoloError.rateLimited(let wait, _) {
            try? await Task.sleep(nanoseconds: UInt64(min(wait ?? 15, 60) * 1e9))
        } catch {
            print("  \(error.localizedDescription)")
            return nil
        }
    }
    return nil
}

/// Arguments in a fixed order, coordinates (0 to 1000) to the nearest 20: two clicks on one button count as the same.
private func rounded(_ args: [String: Any]) -> String {
    args.sorted { $0.key < $1.key }.map { key, value in
        guard ["x", "y", "x1", "y1", "x2", "y2"].contains(key), let number = (value as? NSNumber)?.doubleValue else { return "\(key)=\(value)" }
        return "\(key)≈\(Int((number / 20).rounded()) * 20)"
    }.joined(separator: " ")
}
