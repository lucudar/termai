import XCTest
@testable import TermCore

final class PlanModeTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("planmode-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: workspace)
    }

    func testReadOnlyCommands() {
        let reading = [
            "ls -la", "cat a.txt | head -n 5", "git status", "git --no-pager diff HEAD~1", "grep -rn \"a|b\" src",
            "find . -name '*.swift' | wc -l", "ls missing 2>/dev/null", "git log --oneline -5 && git branch -a",
            "node --version", "/usr/bin/git status", "echo '$(not run)'", "systemctl status nginx", "git remote -v",
            "git config --get user.name",
        ]
        for command in reading {
            XCTAssertTrue(PlanMode.isReadOnly(command: command), command)
        }
        let changing = [
            "rm -rf build", "echo hi > out.txt", "git push", "git branch -D main", "sed -i s/a/b/ f.txt",
            "find . -name '*.o' -delete", "cat $(which ls)", "ls; rm x", "sudo ls", "python3 script.py",
            "git -C /tmp status", "ls &", "npm install", "systemctl restart nginx", "git stash",
            "git config user.name me", "", "sort -o out.txt in.txt", "echo \"$(rm x)\"",
        ]
        for command in changing {
            XCTAssertFalse(PlanMode.isReadOnly(command: command), command)
        }
    }

    func testPlanningOffersOnlyWhatReads() async {
        let gate = PlanGate(planning: true)
        let tools = PlanModeTools(base: ToolBox(workspace: workspace, shell: FakeShell()), gate: gate)
        XCTAssertEqual(tools.specs.map(\.name),
                       ["ssh_exec", "read_file", "list_files", "glob", "grep", "fetch_url", "exit_plan_mode"])

        let write = ToolCall(id: "w", name: "write_file", arguments: #"{"path":"a.txt","content":"x"}"#)
        XCTAssertFalse(tools.needsApproval(write))
        let refused = await tools.run(write) { _ in }
        XCTAssertTrue(refused.isError)
        XCTAssertTrue(refused.text.contains("exit_plan_mode"), refused.text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("a.txt").path))

        let push = await tools.run(ToolCall(id: "p", name: "ssh_exec", arguments: #"{"command":"git push"}"#)) { _ in }
        XCTAssertTrue(push.isError)
        XCTAssertFalse(push.text.contains("ran:"), push.text)
        // Reading commands still ask the way they always do.
        let status = ToolCall(id: "s", name: "ssh_exec", arguments: #"{"command":"git status"}"#)
        XCTAssertTrue(tools.needsApproval(status))
        let ran = await tools.run(status) { _ in }
        XCTAssertEqual(ran.text, "ran: git status\n\n[exit 0]")

        // Leaving plan mode opens the whole tool box.
        let exit = ToolCall(id: "e", name: PlanMode.exitToolName, arguments: #"{"plan":[{"step":"Write a.txt","status":"pending"}]}"#)
        XCTAssertFalse(tools.needsApproval(exit))
        XCTAssertEqual(tools.summary(exit), Plan.toolName)
        let left = await tools.run(exit) { _ in }
        XCTAssertFalse(left.isError)
        XCTAssertTrue(left.text.hasPrefix("[ ] Write a.txt"), left.text)
        XCTAssertFalse(gate.isPlanning)
        XCTAssertTrue(tools.specs.contains { $0.name == "write_file" })
        XCTAssertFalse(tools.specs.contains { $0.name == PlanMode.exitToolName })
        XCTAssertTrue(tools.needsApproval(write))
    }

    func testThePlanIsConfirmedWhenBuildingIsNotAutomatic() {
        let tools = PlanModeTools(base: ToolBox(workspace: workspace, shell: nil),
                                  gate: PlanGate(planning: true, autoBuild: false))
        XCTAssertTrue(tools.needsApproval(ToolCall(id: "e", name: PlanMode.exitToolName, arguments: "{}")))
        XCTAssertTrue(SystemPrompt.build(custom: "be brief", hostLabel: nil, planMode: true).contains("exit_plan_mode"))
        XCTAssertTrue(SystemPrompt.build(custom: "be brief", hostLabel: nil, planMode: true, memory: "uses tabs").hasSuffix("be brief"))
        XCTAssertFalse(SystemPrompt.build(custom: "", hostLabel: nil).contains("exit_plan_mode"))
    }

    func testAgentPlansThenBuildsInOneRun() async throws {
        let client = ScriptedClient([
            [.toolCallDelta(index: 0, id: "e1", name: PlanMode.exitToolName,
                            arguments: #"{"plan":[{"step":"Write a.txt","status":"pending"}]}"#)],
            [.toolCallDelta(index: 0, id: "w1", name: "write_file", arguments: #"{"path":"a.txt","content":"x"}"#)],
            [.text("done")],
        ])
        let gate = PlanGate(planning: true)
        let agent = Agent(client: client, tools: PlanModeTools(base: ToolBox(workspace: workspace, shell: nil), gate: gate))
        try await agent.run(
            request: ChatRequest(baseURL: "http://x", apiKey: "", model: "m",
                                 messages: [ChatMessage(role: .user, content: "make a.txt")]),
            approve: { _, _ in .allow }, emit: { _ in })

        XCTAssertFalse(gate.isPlanning)
        XCTAssertEqual(client.requests.count, 3)
        // The writing tools appear in the request that follows the plan.
        XCTAssertFalse(client.requests[0].tools.contains { $0.name == "write_file" })
        XCTAssertTrue(client.requests[0].tools.contains { $0.name == PlanMode.exitToolName })
        XCTAssertTrue(client.requests[1].tools.contains { $0.name == "write_file" })
        XCTAssertFalse(client.requests[1].tools.contains { $0.name == PlanMode.exitToolName })
        XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("a.txt").path))
    }
}
