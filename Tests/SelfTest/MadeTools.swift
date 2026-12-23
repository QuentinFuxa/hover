import Foundation
@testable import DiveKit

// MARK: tools Holo makes, and the sandbox that runs them
@MainActor func madeToolChecks() async {
    typealias Box = ToolSandbox
    func run(
        _ code: String, _ args: [String: Any] = [:], limits: Box.Limits = .init(),
        answer: @MainActor (String, [String: Any]) async -> Box.Reply = { _, _ in .refused("no") }
    ) async
        -> (value: Any?, error: String)
    {
        do { return (try await Box.run(code, args: args, limits: limits, answer: answer), "") } catch {
            return (nil, (error as? InputError)?.message ?? "\(error)")
        }
    }

    // Computing
    let sum = await run("return args.rows.reduce((a, r) => a + r[1], 0)", ["rows": [["a", 1.5], ["b", 2]]])
    check(sum.value as? Double == 3.5, "arguments in, a number out: \(sum)")
    let list = await run("const m = {}; for (const w of args.w) m[w] = (m[w] || 0) + 1; return m", ["w": ["é", "b", "é"]])
    check((list.value as? [String: Int]) == ["é": 2, "b": 1], "an object out: \(list)")
    check(await run("const a = 1").error.contains("return"), "code without return is told so")
    check(await run("return nope()").error.contains("nope"), "a mistake is told")
    check(!(await run("return (")).error.isEmpty, "code that cannot be read is told")
    check(await run("await new Promise(() => {}); return 1").error.contains("did not finish"), "a promise nobody keeps does not hang")

    // Calls to Hover
    var asked: [String] = []
    let reply: @MainActor (String, [String: Any]) async -> Box.Reply = { name, args in
        asked.append("\(name) \(args["id"] ?? "")")
        return name == "bad"
            ? .refused("not that") : name == "stop" ? .stop("the user spoke") : name == "none" ? .value(NSNull()) : .value(["n": args["id"] ?? 0])
    }
    let loop = await run("let t = 0; for (const id of [1, 2, 3]) t += (await hover.get({id})).n; return t + hover.get({id: 4}).n", answer: reply)
    check(loop.value as? Int == 10 && asked == ["get 1", "get 2", "get 3", "get 4"], "calls in order, with and without await: \(loop) \(asked)")
    check(await run("try { hover.bad({}) } catch (e) { return e.message }", answer: reply).value as? String == "not that", "a refusal can be caught")
    check(await run("return hover.none() === null", answer: reply).value as? Bool == true, "nothing is null")
    check(await run("try { hover.stop() } catch (e) {} return 1", answer: reply).error == "the user spoke", "a stop cannot be caught")

    // Shut in
    let names = await run(
        "return ['fetch','require','process','XMLHttpRequest','document','window','ObjC','$','setTimeout','WebAssembly','__call','__done','__code'].filter(n => typeof globalThis[n] !== 'undefined')"
    )
    check((names.value as? [String]).map { Set($0).isSubset(of: ["WebAssembly"]) } == true, "nothing of the Mac or the network is there: \(names)")
    check(await run("return new Function('return typeof __call')()").value as? String == "undefined", "nor the way it is called")
    var few = Box.Limits()
    few.compute = 1; few.calls = 5; few.memory = 200 << 20
    let started = ProcessInfo.processInfo.systemUptime
    check(await run("while (true) {}", limits: few).error.contains("does not end"), "a loop without end is stopped")
    check(ProcessInfo.processInfo.systemUptime - started < 4, "in time")
    check(await run("while (true) hover.none()", limits: few, answer: reply).error.contains("more than 5 calls"), "and so are calls without end")
    let greedy = await run("const a = []; while (true) a.push(new Array(1e6).fill(1.5))", limits: few)
    check(!greedy.error.isEmpty, "memory is bounded: \(greedy)")
    let stopped = Task { @MainActor in await run("while (true) {}") }
    try? await Task.sleep(for: .milliseconds(200))
    stopped.cancel()
    check(await stopped.value.value == nil, "a stop of the task ends it")

    // What Holo sends
    func tool(_ args: [String: Any]) -> MadeTool? { try? MadeTool(args) }
    let made = tool(["name": "sum_rows", "description": "Adds", "code": "return 1", "parameters": ["month": "1 to 12"]])
    check(made?.parameters == ["month": "1 to 12"], "a tool")
    check(
        tool(["name": "sum_rows", "code": "return 1", "parameters": ["type": "object", "properties": ["a": ["type": "string", "description": "A"]]]])?
            .parameters == ["a": "A"],
        "a schema for its arguments")
    for name in ["click", "answer", "create_tool", "find", "Sum", "a b", "x", ""] {
        check(tool(["name": name, "code": "return 1"]) == nil, "not a name: \(name)")
    }
    check(tool(["name": "sum_rows", "code": " "]) == nil, "no code")
    check(MadeTool.offered.isDisjoint(with: ["create_tool", "answer", "look_at_display"]), "code cannot make tools or answer")
    check(!OutcomeVerifier.mayChangeState("fetch_url") && OutcomeVerifier.mayChangeState("click_element"), "what changes the screen")
    check(!MadeTool.own.contains { BackgroundRequest.permits($0, browser: true) }, "not in the background")

    typealias T = MadeTool
    check(T.copiesList(code: "return args.p.reduce((a, b) => a + b, 0)", args: ["p": [1.5, 2, 3, 4]]), "a list given as an argument")
    check(T.copiesList(code: "const p = [9.1, 12.9, 29.4, 3]; return p.length", args: [:]), "a list in the code")
    check(T.copiesList(code: "const p = [{n: 'a', v: 1}, {n: 'b', v: 2}, {n: 'c', v: 3}]; return 1", args: [:]), "of objects")
    check(T.copiesList(code: "const p = [['a', 1], ['b', 2], ['c', 3], ['d', 4]]; return 1", args: [:]), "of rows")
    check(!T.copiesList(code: "return args.principal * args.rate", args: ["principal": 250000, "rate": 3.75, "years": 20]), "a few numbers are no list")
    check(
        !T.copiesList(code: "const r = hover.read_page({}); const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri']; return r.length", args: [:]), "it reads the page")

    // Kept ones
    let file = ToolBox.file
    ToolBox.file = FileManager.default.temporaryDirectory.appendingPathComponent("hover-tools-\(UUID().uuidString)/Tools.json")
    defer { try? FileManager.default.removeItem(at: ToolBox.file.deletingLastPathComponent()); ToolBox.file = file }
    if let made {
        try? ToolBox.keep(made); try? ToolBox.keep(made)
        check(ToolBox.tools == [made], "kept once")
        let mode = (try? FileManager.default.attributesOfItem(atPath: ToolBox.file.path))?[.posixPermissions] as? Int
        check(mode == 0o600, "for this user only")
        try? ToolBox.remove(made.name)
        check(ToolBox.tools.isEmpty, "and deleted")
    }

    // Addresses
    typealias W = WebFetch
    for bad in ["file:///etc/passwd", "ftp://a.com", "https://u:p@a.com", "https://a.com:8080/", "a.com", "javascript:1", ""] {
        check((try? W.url(bad)) == nil, "not read: \(bad)")
    }
    check((try? W.url("https://www.Example.com/a?b=1"))?.host == "example.com", "a site's name")
    for ip in [
        "127.0.0.1", "10.1.2.3", "172.20.0.1", "192.168.1.1", "169.254.169.254", "100.64.0.1", "0.0.0.0", "224.0.0.1", "::1", "fe80::1%en0", "fd00::1",
        "::ffff:10.0.0.1", "2002:a00:1::", "x",
    ] {
        check(!W.isPublic(ip), "private: \(ip)")
    }
    for ip in ["93.184.216.34", "172.32.0.1", "2606:4700::1111"] { check(W.isPublic(ip), "public: \(ip)") }
    check(W.named("example.com", in: "Read www.example.com/prices please") && W.named("www.example.com", in: "on example.com."), "a site the user named")
    for said in ["example.com.evil.net", "notexample.com", "my-example.com", "example"] { check(!W.named("example.com", in: said), "not named by \(said)") }
    for private_ in ["http://localhost/", "http://127.0.0.1/", "http://169.254.169.254/latest/meta-data"] {
        do { _ = try await W.get(private_); check(false, "read \(private_)") } catch {
            check("\(error)".contains("private network"), "refused before any request: \(error)")
        }
    }
    let text = W.text(
        ofHTML:
            "<head><title>x</title></head><script>var a='<p>no</p>'</script><h1>Caf&eacute; &amp; co</h1><!-- <p>no</p> --><table><tr><td>A</td><td>1&nbsp;&#8364;</td></tr></table>&amp;lt;"
    )
    check(text == "Café & co\nA\t1 €\n&lt;", "the words of a page: \(text)")

    // Google Sheets
    typealias G = GoogleSheet
    check(
        G.isSheet(URL(string: "https://docs.google.com/spreadsheets/d/1x/edit#gid=0"))
            && G.isSheet(URL(string: "https://docs.google.com/spreadsheets/u/1/d/1x/edit")), "a sheet")
    for other in [
        "https://docs.google.com/document/d/1x/edit", "https://docs.google.com.evil.net/spreadsheets/d/1x", "https://docs.google.com/spreadsheets/u/0/",
    ] {
        check(!G.isSheet(URL(string: other)), "not a sheet: \(other)")
    }
    check(
        G.rows("a\t\"b\nc \"\"d\"\"\"\t\r\n1\t5\" pipe\t\n\t\t\n") == [["a", "b\nc \"d\""], ["1", "5\" pipe"]], "rows of a copy: \(G.rows("a\t\"b\nc\"\n"))")
    let sheet = G.grid("Item\tPrice\tRef\nTea\t1 234,50 €\t007\nMug\t12\t\n", box: nil), sheetRows = sheet["rows"] as? [[Any]] ?? []
    check(
        sheetRows.count == 3 && sheetRows[1][1] as? Double == 1234.5 && sheetRows[1][2] as? String == "007" && sheetRows[2][1] as? Int == 12
            && sheetRows[2][2] is NSNull, "amounts are numbers: \(sheet)")
    check((G.grid("A\n1,234\n", box: nil)["rows"] as? [[Any]])?[1][0] as? String == "1,234", "a doubt stays a text")
    let cut = G.grid("a\tb\tc\nd\te\tf\n", box: [2, 2, 9, 9])
    check((cut["rows"] as? [[String]]) == [["e", "f"]] && cut["first"] as? String == "B2", "a range: \(cut)")
    check((G.grid("", box: nil)["rows"] as? [Any])?.isEmpty == true && (G.grid("a\n", box: [5, 5, 6, 6])["rows"] as? [Any])?.isEmpty == true, "nothing there")

    check(G.isCells(html: "<google-sheets-html-origin><style></style><span>Tea</span>") && G.isCells(html: "<table><tr><td>Tea</td></tr></table>"), "cells")
    check(!G.isCells(html: nil) && !G.isCells(html: "<p>Ask Gemini</p>"), "a copy of something else")

    // The spreadsheet for code
    let grid = Spreadsheet.grid(["box": [2, 1, 9, 3], "cells": [["a": "A2", "v": "Rent"], ["a": "B2", "v": 900], ["a": "B4", "v": 3]]])
    let rows = grid["rows"] as? [[Any]] ?? []
    check(
        rows.count == 3 && rows[0].count == 2 && rows[0][1] as? Int == 900 && rows[1][0] is NSNull && grid["first"] as? String == "A2",
        "rows with their empty cells: \(grid)")
    check((Spreadsheet.grid(["box": [1, 1, 1, 1]])["rows"] as? [[Any]])?.isEmpty == true, "an empty sheet")
}
