import XCTest
@testable import TermCore

final class ExtraToolsTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("extras-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: workspace)
    }

    func testSearchResultsComeFromTheRedirectLinks() {
        let html = """
        <div class="result"><h2 class="result__title"><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.swift.org%2Fdocs%2F&amp;rut=abc">Swift <b>Docs</b> home</a></h2>
        <a class="result__url" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.swift.org%2Fdocs%2F&amp;rut=abc"> www.swift.org/docs </a>
        <a class="result__snippet" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.swift.org%2Fdocs%2F&amp;rut=abc">Guides &amp; reference for Swift.</a></div>
        <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fduckduckgo.com%2Fy.js%3Fad_domain%3Dx.com&amp;rut=1">An ad</a>
        <a class='result-link' href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1&amp;rut=2">Example</a>
        <a href="/about">About</a>
        """
        let results = WebSearch.parse(html)
        XCTAssertEqual(results, [
            WebSearch.Result(title: "Swift Docs home", url: "https://www.swift.org/docs/", snippet: "Guides & reference for Swift."),
            WebSearch.Result(title: "Example", url: "https://example.com/a?b=1", snippet: ""),
        ])
        XCTAssertEqual(WebSearch.render(results),
                       "1. Swift Docs home\n   https://www.swift.org/docs/\n   Guides & reference for Swift.\n2. Example\n   https://example.com/a?b=1")
        XCTAssertEqual(WebSearch.parse("<html><body>Unusual traffic</body></html>"), [])
    }

    func testRequestHeadersInBothShapes() {
        let list = ToolCall(id: "", name: "http_request", arguments: #"{"method":"post","url":"https://api.example.com/v1/items","headers":["Accept: application/json","X-Key:  abc ","broken"],"body":"{}"}"#)
        XCTAssertEqual(ExtraTools.headers(of: list).map { $0.0 + "=" + $0.1 }, ["Accept=application/json", "X-Key=abc"])
        let object = ToolCall(id: "", name: "http_request", arguments: #"{"headers":{"B":"2","A":"1"}}"#)
        XCTAssertEqual(ExtraTools.headers(of: object).map { $0.0 + "=" + $0.1 }, ["A=1", "B=2"])
        let tools = ExtraTools(base: ToolBox(workspace: workspace, shell: nil), workspace: workspace, memory: nil)
        XCTAssertEqual(tools.summary(list), "POST https://api.example.com/v1/items")
        XCTAssertEqual(ExtraTools.preview(list), "Accept: application/json\nX-Key: abc\n\n{}")
    }

    func testMemoryNotes() async {
        let memory = MemoryStore(file: workspace.appendingPathComponent("memory.md"))
        let tools = ExtraTools(base: ToolBox(workspace: workspace, shell: nil), workspace: workspace, memory: memory)
        func run(_ name: String, _ arguments: String) async -> ToolResult {
            await tools.run(ToolCall(id: "t", name: name, arguments: arguments)) { _ in }
        }
        let first = await run("remember", #"{"note":"Deploys go through make release"}"#)
        XCTAssertFalse(first.isError, first.text)
        let again = await run("remember", #"{"note":"deploys go through make release"}"#)
        XCTAssertEqual(again.text, "already remembered")
        let second = await run("remember", #"{"note":"Tabs, not spaces"}"#)
        XCTAssertFalse(second.isError, second.text)
        XCTAssertEqual(memory.notes, ["Deploys go through make release", "Tabs, not spaces"])
        let forgot = await run("forget", #"{"note":"tabs"}"#)
        XCTAssertFalse(forgot.isError, forgot.text)
        XCTAssertEqual(memory.load(), "Deploys go through make release")
        let missing = await run("forget", #"{"note":"nothing like this"}"#)
        XCTAssertTrue(missing.isError)
        XCTAssertFalse(tools.needsApproval(ToolCall(id: "", name: "remember", arguments: "{}")))
        XCTAssertTrue(tools.specs.contains { $0.name == "remember" })
    }

    func testWorkspaceFileToolsAndApproval() async throws {
        try Data("x".utf8).write(to: workspace.appendingPathComponent("a.txt"))
        let tools = ExtraTools(base: ToolBox(workspace: workspace, shell: nil), workspace: workspace, memory: nil)
        XCTAssertEqual(tools.specs.map(\.name), ["read_file", "write_file", "edit_file", "list_files", "glob", "grep", "fetch_url",
                                                "web_search", "http_request", "delete_file", "move_file"])
        func run(_ name: String, _ arguments: String) async -> ToolResult {
            await tools.run(ToolCall(id: "t", name: name, arguments: arguments)) { _ in }
        }
        let moved = await run("move_file", #"{"from":"a.txt","to":"dir/b.txt"}"#)
        XCTAssertEqual(moved, ToolResult(text: "moved a.txt to dir/b.txt"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("dir/b.txt").path))
        let folder = await run("delete_file", #"{"path":"dir"}"#)
        XCTAssertTrue(folder.isError, folder.text)
        let deleted = await run("delete_file", #"{"path":"dir","recursive":true}"#)
        XCTAssertEqual(deleted, ToolResult(text: "deleted dir"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("dir").path))
        let outside = await run("delete_file", #"{"path":"../x"}"#)
        XCTAssertTrue(outside.isError)
        // The base tools still answer for themselves.
        let read = await run("read_file", #"{"path":"missing.txt"}"#)
        XCTAssertEqual(read, ToolResult(text: "error: file not found: missing.txt", isError: true))

        for name in ["web_search", "http_request", "delete_file", "move_file"] {
            XCTAssertTrue(tools.needsApproval(ToolCall(id: "", name: name, arguments: "{}")), name)
        }
        XCTAssertFalse(tools.needsApproval(ToolCall(id: "", name: "grep", arguments: "{}")))
        // With an SSH project open, files are the shell's business.
        let onHost = ExtraTools(base: ToolBox(workspace: workspace, shell: nil), workspace: nil, memory: nil)
        XCTAssertFalse(onHost.specs.contains { $0.name == "delete_file" })
        XCTAssertTrue(onHost.specs.contains { $0.name == "web_search" })
    }

    func testModelProbeTimesAnAnswerAndReportsFailures() async {
        let profile = Profile(name: "p", baseURL: "http://x/v1")
        let ok = await ModelProbe.probe("m1", profile: profile, apiKey: "", client: ScriptedClient([[.text("OK")]]))
        XCTAssertTrue(ok.succeeded)
        XCTAssertNotNil(ok.firstToken)
        XCTAssertEqual(ok.model, "m1")

        struct Failing: ChatStreaming {
            func streamChat(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
                AsyncThrowingStream { $0.finish(throwing: APIError(status: 404, message: "no such model")) }
            }
        }
        let bad = await ModelProbe.probe("m2", profile: profile, apiKey: "", client: Failing())
        XCTAssertFalse(bad.succeeded)
        XCTAssertEqual(bad.error, "HTTP 404: no such model")

        var seen: [String] = []
        for await result in ModelProbe.probeAll(["a", "b", "c"], profile: profile, apiKey: "", concurrency: 2, client: Failing()) {
            seen.append(result.model)
        }
        XCTAssertEqual(seen.sorted(), ["a", "b", "c"])
    }
}
