import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import TermCore

/// Fails the first requests with the given errors, then replays scripted streams.
final class FlowFlakyClient: ChatStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var failures: [Error]
    private var scripts: [[StreamEvent]]
    private(set) var requests: [ChatRequest] = []

    init(failures: [Error], _ scripts: [[StreamEvent]]) {
        self.failures = failures
        self.scripts = scripts
    }

    func streamChat(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        lock.lock()
        requests.append(request)
        let failure: Error? = failures.isEmpty ? nil : failures.removeFirst()
        let events: [StreamEvent] = failure != nil || scripts.isEmpty ? [] : scripts.removeFirst()
        lock.unlock()
        return AsyncThrowingStream { continuation in
            if let failure {
                continuation.finish(throwing: failure)
                return
            }
            events.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}

/// Messages the user "sends" during a run, handed out one batch per inbox check.
actor FlowOutbox {
    var batches: [[ChatMessage]]
    var checks = 0
    init(_ batches: [[ChatMessage]]) { self.batches = batches }
    func next() -> [ChatMessage] {
        checks += 1
        return batches.isEmpty ? [] : batches.removeFirst()
    }
}

actor FlowLog {
    var values: [String] = []
    func add(_ value: String) { values.append(value) }
}

final class AgentFlowTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("termflow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: workspace)
    }

    private func call(_ name: String, _ arguments: String) -> ToolCall {
        ToolCall(id: "", name: name, arguments: arguments)
    }

    // MARK: Approval rules

    func testCommandRulesCoverOneCommand() throws {
        let rule = try XCTUnwrap(ApprovalRule.suggested(for: call("ssh_exec", #"{"command":"git status --short"}"#)))
        XCTAssertEqual(rule, ApprovalRule(kind: .command, value: "git status"))
        XCTAssertEqual(rule.title, "Always allow git status commands")
        XCTAssertTrue(rule.matches(call("ssh_exec", #"{"command":"git status"}"#)))
        XCTAssertTrue(rule.matches(call("ssh_exec", #"{"command":"  git status -sb "}"#)))
        XCTAssertFalse(rule.matches(call("ssh_exec", #"{"command":"git statusx"}"#)))
        XCTAssertFalse(rule.matches(call("ssh_exec", #"{"command":"git push"}"#)))
        XCTAssertFalse(rule.matches(call("ssh_exec", #"{"command":"git status; rm -rf ~"}"#)))
        XCTAssertFalse(rule.matches(call("ssh_exec", #"{"command":"git status && reboot"}"#)))
        XCTAssertFalse(rule.matches(call("ssh_exec", #"{"command":"git status $(whoami)"}"#)))
        XCTAssertFalse(rule.matches(call("write_file", #"{"path":"git status"}"#)))

        XCTAssertEqual(ApprovalRule.suggested(for: call("ssh_exec", #"{"command":"ls -la /srv"}"#))?.value, "ls")
        XCTAssertEqual(ApprovalRule.suggested(for: call("ssh_exec", #"{"command":"npm -v"}"#))?.value, "npm")
        for broad in ["sudo reboot", "rm -rf build", "bash -c 'x'", "FOO=1 make", "ls | wc -l", ""] {
            let json = String(decoding: try JSONSerialization.data(withJSONObject: ["command": broad]), as: UTF8.self)
            XCTAssertNil(ApprovalRule.suggested(for: call("ssh_exec", json)), broad)
        }
    }

    func testEditWebAndConnectorRules() throws {
        let edits = try XCTUnwrap(ApprovalRule.suggested(for: call("edit_file", #"{"path":"src/a.swift"}"#),
                                                         projectDirectory: "~/app/"))
        XCTAssertEqual(edits, ApprovalRule(kind: .edits, value: "~/app/"))
        XCTAssertEqual(edits.title, "Always allow edits in ~/app/")
        XCTAssertTrue(edits.matches(call("write_file", #"{"path":"src/b.swift","content":""}"#)))
        XCTAssertTrue(edits.matches(call("edit_file", #"{"path":"~/app/config.py"}"#)))
        XCTAssertFalse(edits.matches(call("edit_file", #"{"path":"~/application/x"}"#)))
        XCTAssertFalse(edits.matches(call("write_file", #"{"path":"/etc/hosts"}"#)))
        XCTAssertFalse(edits.matches(call("write_file", #"{"path":"../other/x"}"#)))
        XCTAssertFalse(edits.matches(call("ssh_exec", #"{"command":"ls"}"#)))

        let device = try XCTUnwrap(ApprovalRule.suggested(for: call("write_file", #"{"path":"/notes.md"}"#)))
        XCTAssertEqual(device.title, "Always allow file edits")
        XCTAssertTrue(device.matches(call("write_file", #"{"path":"/dir/a.txt"}"#)))

        let web = try XCTUnwrap(ApprovalRule.suggested(for: call("fetch_url", #"{"url":"https://Docs.Swift.org/a"}"#)))
        XCTAssertEqual(web, ApprovalRule(kind: .web, value: "docs.swift.org"))
        XCTAssertTrue(web.matches(call("fetch_url", #"{"url":"https://docs.swift.org/b?c=1"}"#)))
        XCTAssertFalse(web.matches(call("fetch_url", #"{"url":"https://docs.swift.org.evil.com/"}"#)))
        XCTAssertNil(ApprovalRule.suggested(for: call("fetch_url", #"{"url":"not a url"}"#)))

        let tool = try XCTUnwrap(ApprovalRule.suggested(for: call("mcp_github_create_issue", "{}")))
        XCTAssertEqual(tool, ApprovalRule(kind: .tool, value: "mcp_github_create_issue"))
        XCTAssertTrue(tool.matches(call("mcp_github_create_issue", #"{"title":"x"}"#)))
        XCTAssertFalse(tool.matches(call("mcp_github_close_issue", "{}")))
        XCTAssertFalse(ApprovalRule(kind: .tool, value: "ssh_exec").matches(call("ssh_exec", #"{"command":"ls"}"#)))

        let encoded = try JSONEncoder().encode([edits, web, tool])
        XCTAssertEqual(try JSONDecoder().decode([ApprovalRule].self, from: encoded), [edits, web, tool])
    }

    // MARK: Redirect

    func testRedirectReachesTheModelAndSkipsTheRestOfTheRound() async throws {
        let client = ScriptedClient([
            [.toolCallDelta(index: 0, id: "c1", name: "write_file", arguments: #"{"path":"a.txt","content":"x"}"#),
             .toolCallDelta(index: 1, id: "c2", name: "write_file", arguments: #"{"path":"b.txt","content":"y"}"#)],
            [.text("ok, using tabs")],
        ])
        let recorder = Recorder()
        let asked = FlowLog()
        try await Agent(client: client, tools: ToolBox(workspace: workspace, shell: nil)).run(
            request: ChatRequest(baseURL: "http://x", apiKey: "", model: "m", messages: [ChatMessage(role: .user, content: "go")]),
            approve: { call, _ in
                await asked.add(call.id)
                return .redirect("use tabs, not spaces")
            },
            emit: { await recorder.record($0) })

        let askedFor = await asked.values
        XCTAssertEqual(askedFor, ["c1"])
        let finished = await recorder.finished
        XCTAssertEqual(finished.map { $0.denied }, [true, true])
        let messages = await recorder.messages
        XCTAssertEqual(messages.map(\.role), [.assistant, .tool, .tool, .assistant])
        XCTAssertEqual(messages[1].content, "The user declined to run this tool call and said: use tabs, not spaces")
        XCTAssertTrue(messages[2].content.hasPrefix("Skipped"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("a.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("b.txt").path))
        XCTAssertEqual(ApprovalDecision.redirect("a"), .redirect("a"))
        XCTAssertNotEqual(ApprovalDecision.redirect("a"), .deny)
    }

    // MARK: Queue

    func testQueuedMessageJoinsAfterTheToolRound() async throws {
        let client = ScriptedClient([
            [.toolCallDelta(index: 0, id: "c1", name: "list_files", arguments: "{}")],
            [.text("done, and also x")],
        ])
        let outbox = FlowOutbox([[ChatMessage(role: .user, content: "also do x")]])
        let recorder = Recorder()
        try await Agent(client: client, tools: ToolBox(workspace: workspace, shell: nil)).run(
            request: ChatRequest(baseURL: "http://x", apiKey: "", model: "m", messages: [ChatMessage(role: .user, content: "go")]),
            approve: { _, _ in .allow },
            emit: { await recorder.record($0) },
            inbox: { await outbox.next() })

        XCTAssertEqual(client.requests.count, 2)
        XCTAssertEqual(client.requests[1].messages.map(\.role), [.user, .assistant, .tool, .user])
        XCTAssertEqual(client.requests[1].messages.last?.content, "also do x")
        let messages = await recorder.messages
        XCTAssertEqual(messages.map(\.role), [.assistant, .tool, .user, .assistant])
    }

    func testQueuedMessageKeepsAFinishedRunGoing() async throws {
        let client = ScriptedClient([[.text("first")], [.text("second")]])
        let outbox = FlowOutbox([[ChatMessage(role: .user, content: "one more thing")]])
        let recorder = Recorder()
        try await Agent(client: client, tools: ToolBox(workspace: workspace, shell: nil)).run(
            request: ChatRequest(baseURL: "http://x", apiKey: "", model: "m", messages: [ChatMessage(role: .user, content: "q")]),
            approve: { _, _ in .allow },
            emit: { await recorder.record($0) },
            inbox: { await outbox.next() })

        XCTAssertEqual(client.requests.count, 2)
        XCTAssertEqual(client.requests[1].messages.map(\.content), ["q", "first", "one more thing"])
        let messages = await recorder.messages
        XCTAssertEqual(messages.map(\.content), ["first", "one more thing", "second"])
        let checks = await outbox.checks
        XCTAssertEqual(checks, 2)
    }

    // MARK: Retries

    func testTransientFailuresAreRetried() async throws {
        let client = FlowFlakyClient(failures: [APIError(status: 529, message: "Overloaded"), URLError(.timedOut)],
                                     [[.text("made it")]])
        let retries = FlowLog()
        let recorder = Recorder()
        try await Agent(client: client, tools: ToolBox(workspace: workspace, shell: nil), retryDelays: [0, 0, 0]).run(
            request: ChatRequest(baseURL: "http://x", apiKey: "", model: "m", messages: [ChatMessage(role: .user, content: "q")]),
            approve: { _, _ in .allow },
            emit: { event in
                if case .retrying(let attempt, _, let reason) = event { await retries.add("\(attempt) \(reason)") }
                await recorder.record(event)
            })
        let seen = await retries.values
        XCTAssertEqual(seen, ["1 overloaded", "2 connection problem"])
        XCTAssertEqual(client.requests.count, 3)
        let messages = await recorder.messages
        XCTAssertEqual(messages.map(\.content), ["made it"])
    }

    func testPermanentFailuresAndExhaustedRetriesThrow() async {
        let unauthorized = FlowFlakyClient(failures: [APIError(status: 401, message: "bad key")], [[.text("never")]])
        do {
            try await Agent(client: unauthorized, tools: ToolBox(workspace: workspace, shell: nil), retryDelays: [0, 0]).run(
                request: ChatRequest(baseURL: "http://x", apiKey: "", model: "m", messages: []),
                approve: { _, _ in .allow }, emit: { _ in })
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, APIError(status: 401, message: "bad key"))
        }
        XCTAssertEqual(unauthorized.requests.count, 1)

        let busy = APIError(status: 429, message: "slow down")
        let flaky = FlowFlakyClient(failures: [busy, busy, busy], [[.text("never")]])
        do {
            try await Agent(client: flaky, tools: ToolBox(workspace: workspace, shell: nil), retryDelays: [0, 0]).run(
                request: ChatRequest(baseURL: "http://x", apiKey: "", model: "m", messages: []),
                approve: { _, _ in .allow }, emit: { _ in })
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, busy)
        }
        XCTAssertEqual(flaky.requests.count, 3)

        XCTAssertTrue(Retry.isTransient(StreamError(message: "overloaded_error: Overloaded")))
        XCTAssertFalse(Retry.isTransient(StreamError(message: "invalid_request_error: bad")))
        XCTAssertTrue(Retry.isTransient(URLError(.networkConnectionLost)))
        XCTAssertFalse(Retry.isTransient(URLError(.badURL)))
        XCTAssertFalse(Retry.isTransient(APIError(status: 400, message: "x")))
    }

    // MARK: Prompt caching

    func testAnthropicRequestsMarkCacheBreakpoints() throws {
        var request = ChatRequest(
            baseURL: "https://api.anthropic.com/v1", apiKey: "k", model: "claude-x",
            messages: [ChatMessage(role: .system, content: "be brief"), ChatMessage(role: .user, content: "hi")],
            tools: ToolBox(workspace: workspace, shell: nil).specs, format: .anthropic, promptCaching: true)
        var body = try XCTUnwrap(JSONSerialization.jsonObject(with: AnthropicClient.body(for: request)) as? [String: Any])
        let system = try XCTUnwrap(body["system"] as? [[String: Any]])
        XCTAssertEqual(system.first?["text"] as? String, "be brief")
        XCTAssertEqual((system.first?["cache_control"] as? [String: Any])?["type"] as? String, "ephemeral")
        let tools = try XCTUnwrap(body["tools"] as? [[String: Any]])
        XCTAssertNotNil(tools.last?["cache_control"])
        XCTAssertNil(tools.first?["cache_control"])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        XCTAssertNotNil(content.last?["cache_control"])

        request.promptCaching = false
        body = try XCTUnwrap(JSONSerialization.jsonObject(with: AnthropicClient.body(for: request)) as? [String: Any])
        XCTAssertEqual(body["system"] as? String, "be brief")
        XCTAssertNil((body["tools"] as? [[String: Any]])?.last?["cache_control"])
    }

    func testOpenRouterClaudeRequestsMarkCacheBreakpoints() throws {
        var request = ChatRequest(
            baseURL: "https://openrouter.ai/api/v1", apiKey: "k", model: "anthropic/claude-sonnet-4.5",
            messages: [ChatMessage(role: .system, content: "sys"), ChatMessage(role: .user, content: "a"),
                       ChatMessage(role: .assistant, content: "b"), ChatMessage(role: .user, content: "c")],
            promptCaching: true)
        func messages() throws -> [[String: Any]] {
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: OpenAIClient.body(for: request)) as? [String: Any])
            return try XCTUnwrap(body["messages"] as? [[String: Any]])
        }
        var sent = try messages()
        XCTAssertNotNil((sent[0]["content"] as? [[String: Any]])?.first?["cache_control"])
        XCTAssertEqual(sent[1]["content"] as? String, "a")
        XCTAssertNotNil((sent[3]["content"] as? [[String: Any]])?.first?["cache_control"])

        request.model = "openai/gpt-5"
        sent = try messages()
        XCTAssertEqual(sent[0]["content"] as? String, "sys")
        request.model = "anthropic/claude-sonnet-4.5"
        request.baseURL = "https://api.openai.com/v1"
        sent = try messages()
        XCTAssertEqual(sent[3]["content"] as? String, "c")
    }

    func testCachingIsDroppedWhenTheGatewayRejectsIt() async throws {
        let client = FlowFlakyClient(failures: [APIError(status: 400, message: "Extra inputs: cache_control is not permitted")],
                                     [[.text("fine")]])
        try await Agent(client: client, tools: ToolBox(workspace: workspace, shell: nil), retryDelays: []).run(
            request: ChatRequest(baseURL: "http://x", apiKey: "", model: "m", messages: [ChatMessage(role: .user, content: "q")],
                                 promptCaching: true),
            approve: { _, _ in .allow }, emit: { _ in })
        XCTAssertEqual(client.requests.map(\.promptCaching), [true, false])
    }

    // MARK: Themes

    func testGraphiteAndFrostThemes() {
        let graphite = Theme.named("graphite")
        XCTAssertEqual(graphite, .graphite)
        XCTAssertTrue(graphite.isDark)
        XCTAssertFalse(graphite.monospacedUI)
        XCTAssertFalse(graphite.ambient)
        XCTAssertNotNil(graphite.faint)
        XCTAssertFalse(Theme.named("frost").isDark)
        XCTAssertTrue(Theme.desktop.ambient)
        XCTAssertNil(Theme.desktop.faint)
        XCTAssertEqual(Set(Theme.all.map(\.id)).count, Theme.all.count)
    }
}
