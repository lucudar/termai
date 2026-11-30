import XCTest
@testable import TermCore

final class SafetyRegressionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func command(_ text: String) throws -> ToolCall {
        let data = try JSONSerialization.data(withJSONObject: ["command": text])
        return ToolCall(id: "c", name: "ssh_exec", arguments: String(decoding: data, as: UTF8.self))
    }

    func testGlobalOptionsNeverWidenStandingCommands() throws {
        for text in ["git -C /tmp status", "git --git-dir=/tmp status", "npm -v", "git", "sudo ls",
                     "/usr/bin/sudo ls", "\"sudo\" ls", "command sudo ls", "git status > out",
                     "git status && git push", "git status; git push", "git status\ngit push"] {
            let call = try command(text)
            XCTAssertNil(ApprovalRule.suggested(for: call), text)
            XCTAssertFalse(ApprovalRule.canOfferAlways(for: call), text)
        }
        let status = try command("git status --short")
        let rule = try XCTUnwrap(ApprovalRule.suggested(for: status))
        XCTAssertTrue(ApprovalRule.canOfferAlways(for: status))
        XCTAssertFalse(rule.matches(try command("git push --force")))
        XCTAssertFalse(rule.matches(try command("git -C /tmp status")))
        // Even a legacy manually decoded broad rule must not grant unrestricted git commands.
        XCTAssertFalse(ApprovalRule(kind: .command, value: "git").matches(try command("git push --force")))
    }

    func testStandingRulesRequireTheSameVerifiedHostAndCanonicalFolder() throws {
        let call = try command("git status")
        let environment = ApprovalEnvironment(identity: "user@web1:22|key1", directory: "/srv/app", label: "web1")
        let rule = ScopedApprovalRule(rule: try XCTUnwrap(ApprovalRule.suggested(for: call)), environment: environment)
        XCTAssertTrue(rule.matches(call, in: environment))
        for other in [ApprovalEnvironment(identity: "user@web2:22|key2", directory: "/srv/app", label: "web2"),
                      ApprovalEnvironment(identity: environment.identity, directory: "/srv/other", label: "web1"),
                      ApprovalEnvironment(identity: "user@web1:22|new-key", directory: "/srv/app", label: "web1"),
                      ApprovalEnvironment(identity: "this iPhone", directory: "/srv/app", label: "this iPhone")] {
            XCTAssertFalse(rule.matches(call, in: other))
        }
        XCTAssertEqual(rule.description, "git status commands · web1:/srv/app")
        let oldJSON = Data(#"{"kind":"command","value":"git status"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(ApprovalRule.self, from: oldJSON), rule.rule)
    }

    #if os(macOS) || os(Linux)
    func testMissingRememberedFolderDoesNotExecuteCommand() throws {
        let sentinel = root.appendingPathComponent("should-not-exist")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ShellCommand.wrap("touch " + Shell.quote(sentinel.path), in: root.appendingPathComponent("gone").path)]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertNotEqual(process.terminationStatus, 0)
        XCTAssertTrue(output.contains("no longer exists"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sentinel.path))
    }
    #endif

    func testEveryWorkspaceShellOperationRejectsOutsideSymlinks() throws {
        let workspace = root.appendingPathComponent("workspace")
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let secret = outside.appendingPathComponent("secret")
        try Data("outside".utf8).write(to: secret)
        try Data("local".utf8).write(to: workspace.appendingPathComponent("local"))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("escape"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("file"), withDestinationURL: secret)
        let shell = WorkspaceShell(root: workspace)
        for line in ["cd escape", "ls escape", "cat escape/secret", "head file", "tail file", "touch escape/new",
                     "mkdir escape/new/deep", "rm -r escape", "rm file", "cp escape/secret copy", "cp local escape",
                     "mv local escape", "cp local file", "echo changed > file", "echo changed >> escape/secret"] {
            let result = shell.run(line, in: "")
            XCTAssertEqual(result.status, 1, line)
            XCTAssertTrue(result.output.contains("outside the workspace"), "\(line): \(result.output)")
        }
        XCTAssertEqual(try String(contentsOf: secret, encoding: .utf8), "outside")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), ["secret"])
        // The shared tool boundary also checks parents of files which do not exist yet.
        let tools = ToolBox(workspace: workspace, shell: nil)
        XCTAssertThrowsError(try tools.resolve("escape/new/deep"))
        XCTAssertThrowsError(try tools.resolve("file"))
    }

    func testCopyRechecksDestinationChildAndAllowsInternalSymlinks() throws {
        let workspace = root.appendingPathComponent("workspace")
        let folder = workspace.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let outside = root.appendingPathComponent("secret")
        try Data("outside".utf8).write(to: outside)
        try Data("local".utf8).write(to: workspace.appendingPathComponent("secret"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("secret"), withDestinationURL: outside)
        let shell = WorkspaceShell(root: workspace)
        XCTAssertEqual(shell.run("cp secret folder", in: "").status, 1)
        XCTAssertEqual(shell.run("mv secret folder", in: "").status, 1)
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "outside")
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("internal"),
                                                  withDestinationURL: workspace.appendingPathComponent("secret"))
        XCTAssertEqual(shell.run("cat internal", in: "").output, "local")
        XCTAssertEqual(shell.run("echo updated > internal", in: "").status, 0)
        XCTAssertEqual(shell.run("cat secret", in: "").output, "updated\n")
    }

    func testInternalRootSymlinkRemovalDoesNotDeleteTheWorkspace() throws {
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("self"), withDestinationURL: root)
        let shell = WorkspaceShell(root: root)
        XCTAssertEqual(shell.run("rm -r self", in: "").status, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("self").path))
        XCTAssertEqual(shell.run("mv / moved", in: "").status, 1)
    }

    func testOutsideParentCannotBeUsedToUnlinkALinkBackIntoWorkspace() throws {
        let workspace = root.appendingPathComponent("workspace")
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("escape"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: outside.appendingPathComponent("back"), withDestinationURL: workspace)
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("broken"),
                                                  withDestinationURL: outside.appendingPathComponent("missing"))
        let shell = WorkspaceShell(root: workspace)
        XCTAssertEqual(shell.run("rm escape/back", in: "").status, 1)
        XCTAssertEqual(shell.run("mkdir broken/deep", in: "").status, 1)
        XCTAssertEqual(shell.run("touch broken", in: "").status, 1)
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: outside.appendingPathComponent("back").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("missing").path))
    }

    func testHeadAndTailValidateCountsWithoutTrapping() throws {
        try Data("a\nb\nc".utf8).write(to: root.appendingPathComponent("123"))
        let shell = WorkspaceShell(root: root)
        for name in ["head", "tail"] {
            for options in ["-n -1 123", "-n abc 123", "-n", "-n 999999999999999999999999999 123", "-n 1"] {
                let result = shell.run("\(name) \(options)", in: "")
                XCTAssertEqual(result.status, 1)
                XCTAssertTrue(result.output.contains("usage:"))
            }
            XCTAssertEqual(shell.run("\(name) -n 0 123", in: "").output, "")
            XCTAssertEqual(shell.run("\(name) -n \(Int.max) 123", in: "").output, "a\nb\nc")
            XCTAssertEqual(shell.run("\(name) 123", in: "").output, "a\nb\nc")
        }
        XCTAssertEqual(shell.run("head -n 1 123", in: "").output, "a")
        XCTAssertEqual(shell.run("tail -n 1 123", in: "").output, "c")
    }

    func testSSEFramesMultilineDataCommentsEmptyDataAndCRLF() {
        var parser = SSEParser()
        let first = ": heartbeat\r\nevent: message\r\ndata: {\r\ndata: \"answer\": \"héllo\"\r\ndata: }\r\n"
        XCTAssertEqual(parser.feed(Data(first.utf8)), [])
        XCTAssertEqual(parser.feed(Data("\r\n: ignored\ndata:\ndata\n\ndata: [DONE]\n\n".utf8)),
                       ["{\n\"answer\": \"héllo\"\n}", "\n", "[DONE]"])
    }

    func testSSECanFrameOneByteAtATimeAndDoesNotDispatchIncompleteEvent() {
        var parser = SSEParser()
        var events: [String] = []
        for byte in "data: héllo\r\ndata: ✓\r\n\r\ndata: unfinished\n".utf8 {
            events += parser.feed(Data([byte]))
        }
        XCTAssertEqual(events, ["héllo\n✓"])
        XCTAssertEqual(parser.feed(Data("\n".utf8)), ["unfinished"])
    }

    func testOpenAIStreamErrorsCarryGatewayMessageAndIncompleteAnswersFail() throws {
        var completion = StreamCompletion()
        XCTAssertThrowsError(try completion.observe(#"{"error":{"message":"quota exceeded","code":429}}"#)) {
            XCTAssertEqual($0.localizedDescription, "quota exceeded")
        }
        try completion.observe(#"{"choices":[{"delta":{"content":"partial"},"finish_reason":null}]}"#)
        XCTAssertThrowsError(try completion.validate()) {
            XCTAssertTrue($0.localizedDescription.contains("before the answer finished"))
        }
        try completion.observe(#"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#)
        XCTAssertNoThrow(try completion.validate())
    }

    func testExplicitStreamTerminationAndToolCompletion() throws {
        for marker in ["[DONE]", #"{"choices":[{"finish_reason":"tool_calls"}]}"#] {
            var completion = StreamCompletion()
            try completion.observe(marker)
            XCTAssertNoThrow(try completion.validate())
        }
        var empty = StreamCompletion()
        XCTAssertThrowsError(try empty.validate())
        try empty.observe(#"{"choices":[],"usage":{"prompt_tokens":10}}"#)
        XCTAssertThrowsError(try empty.validate())
    }

    func testAnthropicStreamErrorsAndPrematureEnd() throws {
        var completion = StreamCompletion()
        try completion.observe(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"partial"}}"#, anthropic: true)
        XCTAssertThrowsError(try completion.validate())
        XCTAssertThrowsError(try completion.observe(#"{"type":"error","error":{"type":"overloaded_error","message":"overloaded"}}"#, anthropic: true)) {
            XCTAssertEqual($0.localizedDescription, "overloaded")
        }
        for marker in [#"{"type":"message_stop"}"#, #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#] {
            var complete = StreamCompletion()
            try complete.observe(marker, anthropic: true)
            XCTAssertNoThrow(try complete.validate())
        }
    }

    func testCorruptSettingsAreBackedUpAndDefaultsCannotOverwriteThem() throws {
        let file = root.appendingPathComponent("settings.json")
        let bad = Data("{corrupt".utf8)
        try bad.write(to: file)
        let storage = Storage(directory: root)
        var settings = storage.loadSettings()
        XCTAssertTrue(storage.hasFailedLoad(for: "settings.json"))
        let warnings = storage.takeLoadWarnings()
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings[0].contains("Original preserved"))
        XCTAssertTrue(storage.takeLoadWarnings().isEmpty)
        storage.saveSettings(settings)
        XCTAssertEqual(try Data(contentsOf: file), bad)
        _ = storage.loadSettings()
        XCTAssertTrue(storage.takeLoadWarnings().isEmpty)
        let backups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains(".corrupt-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), bad)
        settings.systemPrompt = "a user edit"
        storage.saveSettings(settings)
        XCTAssertFalse(storage.hasFailedLoad(for: "settings.json"))
        XCTAssertEqual(Storage(directory: root).loadSettings().systemPrompt, "a user edit")
        XCTAssertEqual(try Data(contentsOf: backups[0]), bad)
    }

    func testCorruptListsStayIntactUntilEditedAndSessionsAreQuarantined() throws {
        let bad = Data("[]not-json".utf8)
        for name in ["profiles.json", "hosts.json", "connectors.json"] { try bad.write(to: root.appendingPathComponent(name)) }
        let storage = Storage(directory: root)
        storage.saveProfiles(storage.loadProfiles())
        storage.saveHosts(storage.loadHosts())
        storage.saveConnectors(storage.loadConnectors())
        for name in ["profiles.json", "hosts.json", "connectors.json"] {
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(name)), bad)
        }
        let id = UUID()
        let file = root.appendingPathComponent("sessions/\(id.uuidString).json")
        try bad.write(to: file)
        XCTAssertTrue(storage.sessionSummaries().isEmpty)
        XCTAssertNil(storage.loadSession(id: id))
        XCTAssertEqual(storage.loadWarnings.count, 4)
        XCTAssertEqual(try Data(contentsOf: file), bad)
        XCTAssertTrue(storage.sessionSummaries().isEmpty) // backup JSON is never treated as a session
    }

    func testStorageReadErrorsProduceRecoveryWarnings() throws {
        let file = root.appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let storage = Storage(directory: root)
        storage.saveSettings(storage.loadSettings())
        XCTAssertEqual(storage.loadWarnings.count, 1)
        XCTAssertTrue(storage.hasFailedLoad(for: "settings.json"))
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testFailedBackupBlocksReplacementEvenAfterAnEdit() throws {
        let file = root.appendingPathComponent("settings.json")
        let bad = Data("bad settings".utf8)
        try bad.write(to: file)
        let storage = Storage(directory: root)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        var settings = storage.loadSettings()
        XCTAssertTrue(storage.loadWarnings.first?.contains("replacement is blocked") ?? false)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        settings.systemPrompt = "edited"
        storage.saveSettings(settings)
        XCTAssertEqual(try Data(contentsOf: file), bad)
    }

    func testMissingStorageFilesAreNotFailures() {
        let storage = Storage(directory: root)
        XCTAssertTrue(storage.loadProfiles().isEmpty)
        _ = storage.loadSettings()
        XCTAssertNil(storage.loadSession(id: UUID()))
        XCTAssertTrue(storage.loadWarnings.isEmpty)
    }

    func testContextIncludesToolSchemasAndAllReasoningFields() {
        let plain = ChatMessage(role: .assistant, content: "hi")
        let thinking = ChatMessage(role: .assistant, content: "hi", reasoning: [
            ReasoningBlock(text: String(repeating: "t", count: 300), signature: String(repeating: "s", count: 300),
                           redactedData: String(repeating: "r", count: 300))])
        XCTAssertEqual(ContextBudget.estimate([thinking]) - ContextBudget.estimate([plain]), 300)
        let tool = ToolSpec(name: "big", description: "a tool", parametersJSON: String(repeating: "x", count: 3_000))
        XCTAssertGreaterThan(ContextBudget.estimate([plain], tools: [tool]) - ContextBudget.estimate([plain]), 1_000)
    }

    func testContextTrimmingEnforcesBudgetAndPreservesToolPairing() {
        let huge = String(repeating: "x", count: 9_000)
        let calls = [ToolCall(id: "call", name: "read_file", arguments: "{}")]
        let messages = [ChatMessage(role: .system, content: "instructions"),
                        ChatMessage(role: .user, content: huge),
                        ChatMessage(role: .assistant, content: huge, toolCalls: calls),
                        ChatMessage(role: .tool, content: huge, toolCallID: "call"),
                        ChatMessage(role: .user, content: "latest prompt")]
        let tools = [ToolSpec(name: "read_file", description: "read", parametersJSON: "{}")]
        let trimmed = ContextBudget.trimToolResults(messages, limit: 2_000, tools: tools, outputReserve: 500)
        XCTAssertLessThanOrEqual(ContextBudget.estimate(trimmed, tools: tools), 1_500)
        XCTAssertEqual(trimmed.map(\.role), [.system, .user])
        XCTAssertEqual(trimmed.last?.content, "latest prompt")
    }

    func testRecentToolOutputIsNotExemptFromHardContextLimit() {
        let messages = [ChatMessage(role: .user, content: "go"),
                        ChatMessage(role: .assistant, content: "", toolCalls: [ToolCall(id: "x", name: "read", arguments: "{}")]),
                        ChatMessage(role: .tool, content: String(repeating: "x", count: 12_000), toolCallID: "x")]
        let trimmed = ContextBudget.trimToolResults(messages, limit: 2_000, outputReserve: 500)
        XCTAssertLessThanOrEqual(ContextBudget.estimate(trimmed), 1_500)
        XCTAssertEqual(trimmed.map(\.role), messages.map(\.role))
    }
    func testIncompleteStreamRetriesOnlyBeforeAnyContent() async throws {
        for partial in [false, true] {
            let client = SafetyInterruptedClient(partial: partial)
            let agent = Agent(client: client, tools: ToolBox(workspace: root, shell: nil), retryDelays: [0])
            do {
                try await agent.run(request: ChatRequest(baseURL: "http://unused", apiKey: "", model: "m", messages: []),
                                    approve: { _, _ in .allow }, emit: { _ in })
                XCTAssertFalse(partial, "partial answers must not be silently retried")
            } catch {
                XCTAssertTrue(partial)
                XCTAssertEqual(error as? StreamError, .incomplete)
            }
            XCTAssertEqual(client.requests.count, partial ? 1 : 2)
        }
    }

    func testAgentRejectsIrreducibleContextWithoutSendingIt() async {
        let client = SafetyInterruptedClient(partial: false)
        let agent = Agent(client: client, tools: SafetyLargeTools(), contextTokens: 1_000, retryDelays: [0])
        do {
            try await agent.run(request: ChatRequest(baseURL: "http://unused", apiKey: "", model: "m",
                                                     messages: [ChatMessage(role: .user, content: "go")]),
                                approve: { _, _ in .allow }, emit: { _ in })
            XCTFail("tool schemas alone exceed the budget")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("exceed the context window"))
        }
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testAgentCapsAnthropicOutputToItsReservedBudget() async throws {
        let client = ScriptedClient([[.text("done")]])
        try await Agent(client: client, tools: ToolBox(workspace: root, shell: nil), contextTokens: 10_000).run(
            request: ChatRequest(baseURL: "http://unused", apiKey: "", model: "m",
                                 messages: [ChatMessage(role: .user, content: "go")], format: .anthropic, maxTokens: 32_000),
            approve: { _, _ in .allow }, emit: { _ in })
        let sent = try XCTUnwrap(client.requests.first)
        XCTAssertEqual(sent.maxTokens, 5_000)
        XCTAssertLessThanOrEqual(ContextBudget.estimate(sent.messages, tools: sent.tools) + sent.maxTokens, 10_000)
    }

}


/// A transport-like EOF, used to verify that retrying never duplicates already streamed content.
private final class SafetyInterruptedClient: ChatStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private let partial: Bool
    private(set) var requests: [ChatRequest] = []

    init(partial: Bool) { self.partial = partial }

    func streamChat(_ request: ChatRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        lock.lock()
        requests.append(request)
        let first = requests.count == 1
        lock.unlock()
        return AsyncThrowingStream { continuation in
            if first {
                if partial { continuation.yield(.text("partial")) }
                continuation.finish(throwing: StreamError.incomplete)
            } else {
                continuation.yield(.text("done"))
                continuation.finish()
            }
        }
    }
}

private struct SafetyLargeTools: ToolRunning {
    var specs: [ToolSpec] { [ToolSpec(name: "large", description: "", parametersJSON: String(repeating: "x", count: 9_000))] }
    func needsApproval(_ call: ToolCall) -> Bool { false }
    func summary(_ call: ToolCall) -> String { call.name }
    func run(_ call: ToolCall, onOutput: @escaping @Sendable (String) -> Void) async -> ToolResult { ToolResult(text: "unused") }
}
