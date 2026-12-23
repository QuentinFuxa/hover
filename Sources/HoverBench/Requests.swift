import DiveKit
import Foundation

/// --requests CASES.json: Holo's reading of each request against its labels.
@MainActor func runRequests(_ path: String, option: (String) -> String?) async throws {
    struct Case: Codable, Sendable { var lang: String; var text: String; var traits: [String]; var maybe: [String]? }  // maybe: right with and without
    struct Row: Sendable { var item: Case; var got: RequestReading?; var ms: Int }
    let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    guard let key = Credentials.holoKey() else { print("No Holo key"); exit(1) }
    let client = HoloClient(apiKey: key)
    await client.warmUp()
    let pool = ModelPool([option("model") ?? Decide.model])
    var rows: [Row] = []
    for item in cases {
        while pool.pick() == nil { try await Task.sleep(nanoseconds: UInt64((pool.wait() + 0.1) * 1e9)) }
        let start = ProcessInfo.processInfo.systemUptime
        let got = try? await RequestReading.read(item.text, client: client, pool: pool)
        rows.append(Row(item: item, got: got, ms: Int((ProcessInfo.processInfo.systemUptime - start) * 1000)))
        let want = Set(item.traits), said = Set(got?.traits.map(\.rawValue) ?? []).subtracting(item.maybe ?? [])
        let note =
            got == nil ? "NO READING" : (want.subtracting(said).map { "-" + $0 } + said.subtracting(want).map { "+" + $0 }).sorted().joined(separator: " ")
        print(String(format: "%@ %@ %4d ms  %@  %@", note.isEmpty ? "✓" : "✗", item.lang, rows.last!.ms, item.text, note))
    }
    for (name, group) in [("English", rows.filter { $0.item.lang == "en" }), ("other languages", rows.filter { $0.item.lang != "en" })] where !group.isEmpty {
        var found = 0, wanted = 0, extra = 0, right = 0
        for row in group {
            let want = Set(row.item.traits), said = Set(row.got?.traits.map(\.rawValue) ?? []).subtracting(row.item.maybe ?? [])
            found += want.intersection(said).count; wanted += want.count; extra += said.subtracting(want).count
            if want == said, row.got != nil { right += 1 }
        }
        print("\(name): sentences right \(right)/\(group.count) · traits found \(found)/\(wanted) · false \(extra)")
    }
    let ms = rows.map(\.ms).sorted()
    print("median \(ms[ms.count / 2]) ms, p90 \(ms[ms.count * 9 / 10]) ms · no reading \(rows.filter { $0.got == nil }.count)")
}
