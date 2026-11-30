import XCTest
@testable import TermCore

final class ActionRiskTests: XCTestCase {
    private func call(_ name: String, _ args: [String: String]) throws -> ToolCall {
        ToolCall(id: "risk", name: name, arguments: String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self))
    }
    private func tags(_ command: String) throws -> [RiskTag] {
        ActionRisk.tags(for: try call("ssh_exec", ["command": command]))
    }
    func testPrivilegedAndService() throws {
        for command in ["sudo systemctl restart app", "/usr/bin/sudo service app stop", "doas systemctl --user stop app"] {
            let result = try tags(command)
            XCTAssertTrue(result.contains(.privileged), command)
            XCTAssertTrue(result.contains(.serviceRestart), command)
        }
        XCTAssertFalse(try tags("systemctl status app").contains(.serviceRestart))
    }
    func testDeletion() throws {
        for command in ["rm -rf cache", "rmdir old", "git clean -fd", "find . -type f -delete", "echo ok && /bin/rm file"] {
            XCTAssertTrue(try tags(command).contains(.deletesFiles), command)
        }
    }
    func testHistoryRewrite() throws {
        for command in ["git push --force", "git push --force-with-lease origin main", "git push -f origin main", "git rebase main", "git reset --hard", "git commit --amend"] {
            XCTAssertTrue(try tags(command).contains(.rewritesHistory), command)
        }
        XCTAssertFalse(try tags("git push origin main").contains(.rewritesHistory))
    }
    func testNetwork() throws {
        for command in ["curl https://example.com", "wget https://example.com/a", "ssh web1 uptime", "scp file user@web1:/tmp", "curl localhost:8000 && curl https://example.com"] {
            XCTAssertTrue(try tags(command).contains(.network), command)
        }
    }
    func testLoopback() throws {
        for command in ["curl -s localhost:8000/health", "curl http://127.0.0.1:80", "curl http://[::1]/health"] {
            XCTAssertFalse(try tags(command).contains(.network), command)
        }
        XCTAssertTrue(try tags("curl https://localhost.evil.test").contains(.network))
    }
    func testPackages() throws {
        for command in ["pip install pytest", "python3 -m pip install pytest", "npm ci", "sudo apt-get -y install nginx", "brew install swift", "uv add flask", "apk add git"] {
            XCTAssertTrue(try tags(command).contains(.installsPackages), command)
        }
        XCTAssertFalse(try tags("npm test").contains(.installsPackages))
    }
    func testFileBoundaries() throws {
        for path in ["../secret", "/etc/config", "/srv/application/config", "~/elsewhere"] {
            XCTAssertTrue(ActionRisk.tags(for: try call("edit_file", ["path": path]), projectDirectory: "/srv/app").contains(.outsideProject), path)
        }
        for path in ["config.py", "src/config.py", "/srv/app/config.py"] {
            XCTAssertFalse(ActionRisk.tags(for: try call("write_file", ["path": path]), projectDirectory: "/srv/app").contains(.outsideProject), path)
        }
    }
    func testShellWriteTargets() throws {
        for command in ["echo x > /etc/app.conf", "cp config /var/lib/app/config", "tee ../config", "touch ~/config", "echo x > /opt/app/config", "cp config /tmp/app"] {
            XCTAssertTrue(try tags(command).contains(.outsideProject), command)
        }
    }
    func testFetchURL() throws {
        XCTAssertEqual(ActionRisk.tags(for: try call("fetch_url", ["url": "https://example.com"])), [.network])
        XCTAssertEqual(ActionRisk.tags(for: try call("fetch_url", ["url": "http://localhost:8000"])), [])
    }
    func testUnknownMalformedAndStableOrder() throws {
        XCTAssertEqual(ActionRisk.tags(for: ToolCall(id: "x", name: "ssh_exec", arguments: "not json")), [])
        XCTAssertEqual(ActionRisk.tags(for: try call("read_file", ["path": "/etc/hosts"])), [])
        let result = try tags("sudo rm a; sudo rm b; curl https://example.com")
        XCTAssertEqual(result, [.privileged, .deletesFiles, .network])
    }
}
