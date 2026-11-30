import XCTest
@testable import TermCore

final class ApprovalQuickActionsTests: XCTestCase {
    private func call(_ name: String, _ arguments: [String: String]) throws -> ToolCall {
        ToolCall(id: "quick", name: name, arguments: String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self))
    }

    func testReadOnlyCommands() throws {
        for command in ["pwd", "ls -la", "git status --short", "cat config.py"] {
            XCTAssertTrue(ApprovalQuickActions.allowsQuickAllow(for: try call("ssh_exec", ["command": command])), command)
        }
    }

    func testRiskyBroadAndUnknownCommandsStayInApp() throws {
        for command in ["sudo ls", "doas ls", "rm file", "rmdir old", "git reset --hard", "git push --force",
                        "systemctl restart app", "npm install", "curl https://example.com", "touch /etc/app",
                        "ls && pwd", "ls; pwd", "ls | cat", "echo hi > file", "cat < file", "ls\npwd",
                        "echo $(pwd)", "echo `pwd`", "python3 task.py", "git push", "git diff --output=/etc/config", "rg --pre evil text", "git branch -D main", "unknown-tool"] {
            XCTAssertFalse(ApprovalQuickActions.allowsQuickAllow(for: try call("ssh_exec", ["command": command])), command)
        }
    }

    func testScopedFileEdits() throws {
        XCTAssertTrue(ApprovalQuickActions.allowsQuickAllow(for: try call("edit_file", ["path": "config.py"]), projectDirectory: "/app"))
        for path in ["/etc/config", "../secret", "~/other/config", "", "   "] {
            XCTAssertFalse(ApprovalQuickActions.allowsQuickAllow(for: try call("write_file", ["path": path]), projectDirectory: "/app"), path)
        }
    }

    func testUnknownMalformedAndNetworkCalls() throws {
        XCTAssertFalse(ApprovalQuickActions.allowsQuickAllow(for: try call("mcp_delete", [:])))
        XCTAssertFalse(ApprovalQuickActions.allowsQuickAllow(for: ToolCall(id: "bad", name: "ssh_exec", arguments: "bad json")))
        XCTAssertFalse(ApprovalQuickActions.allowsQuickAllow(for: try call("fetch_url", ["url": "https://example.com"])))
        XCTAssertTrue(ApprovalQuickActions.allowsQuickAllow(for: try call("fetch_url", ["url": "http://localhost:8000/health"])))
        XCTAssertFalse(ApprovalQuickActions.allowsQuickAllow(for: try call("fetch_url", ["url": "file://localhost/etc/passwd"])))
    }
}
