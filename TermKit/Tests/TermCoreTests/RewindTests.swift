import XCTest
@testable import TermCore

final class RewindTests: XCTestCase {
    let environment = ChangeEnvironment(identity: "this iPhone", directory: "/w", label: "This iPhone")

    func change(_ path: String, at date: Date?) -> FileChange {
        FileChange(sessionID: UUID(), turnID: UUID(), environment: environment, path: path,
                   original: FileSnapshot(exists: true, text: "a"), updated: FileSnapshot(exists: true, text: "b"), date: date)
    }

    /// Two prompts with an answer each; checkpoints as `send` records them.
    func chat() -> (Session, first: UUID, second: UUID) {
        let first = TranscriptItem(kind: .user, text: "fix the bug\n📎 log.txt")
        let second = TranscriptItem(kind: .user, text: "now add a test")
        var session = Session(messages: [
            ChatMessage(role: .user, content: "fix the bug"),
            ChatMessage(role: .assistant, content: "done"),
            ChatMessage(role: .user, content: "now add a test"),
            ChatMessage(role: .assistant, content: "added"),
        ], transcript: [
            TranscriptItem(kind: .info, text: "hello"),
            first, TranscriptItem(kind: .assistant, text: "done"),
            second, TranscriptItem(kind: .tool, text: "", title: "write_file test.py"),
            TranscriptItem(kind: .assistant, text: "added"),
        ])
        session.checkpoints = [
            Checkpoint(transcriptID: first.id, messageCount: 0, date: Date(timeIntervalSince1970: 100)),
            Checkpoint(transcriptID: second.id, messageCount: 2, date: Date(timeIntervalSince1970: 200)),
        ]
        return (session, first.id, second.id)
    }

    func testRewindsToTheSecondPrompt() throws {
        var (session, _, second) = chat()
        let changes = [change("old.py", at: nil), change("app.py", at: Date(timeIntervalSince1970: 150)),
                       change("test.py", at: Date(timeIntervalSince1970: 250))]
        let plan = try XCTUnwrap(Rewind.plan(session, to: second, changes: changes))
        XCTAssertEqual(plan.text, "now add a test")
        XCTAssertEqual(plan.changes.map(\.path), ["test.py"])
        Rewind.apply(plan, to: &session)
        XCTAssertEqual(session.messages.map(\.content), ["fix the bug", "done"])
        XCTAssertEqual(session.transcript.map(\.text), ["hello", "fix the bug\n📎 log.txt", "done"])
        XCTAssertEqual(session.checkpoints?.count, 1)
    }

    func testRewindsToTheFirstPromptWithoutItsAttachments() throws {
        var (session, first, _) = chat()
        let plan = try XCTUnwrap(Rewind.plan(session, to: first, changes: [change("app.py", at: Date(timeIntervalSince1970: 150))]))
        XCTAssertEqual(plan.text, "fix the bug")
        XCTAssertEqual(plan.changes.count, 1)
        Rewind.apply(plan, to: &session)
        XCTAssertTrue(session.messages.isEmpty)
        XCTAssertEqual(session.transcript.map(\.text), ["hello"])
        XCTAssertEqual(session.checkpoints, [])
    }

    func testNoPlanOnceTheContextMovedOn() {
        var (session, first, second) = chat()
        XCTAssertNil(Rewind.plan(session, to: UUID(), changes: []))
        // A new topic empties the context; the prompt is no longer in it.
        session.messages = [ChatMessage(role: .user, content: "other")]
        XCTAssertNil(Rewind.plan(session, to: second, changes: []))
        // A compaction leaves a summary where the prompt was.
        session.messages = [ChatMessage(role: .assistant, content: "summary"), ChatMessage(role: .user, content: "x")]
        XCTAssertNil(Rewind.plan(session, to: first, changes: []))
        // Older chats have no checkpoints.
        session.checkpoints = nil
        XCTAssertNil(Rewind.plan(session, to: first, changes: []))
    }

    func testOldSavedSessionsAndChangesStillLoad() throws {
        let session = try JSONDecoder().decode(Session.self, from: Data("""
        {"id":"\(UUID())","title":"t","createdAt":0,"updatedAt":0,"messages":[],"transcript":[]}
        """.utf8))
        XCTAssertNil(session.checkpoints)
        let data = try JSONEncoder().encode(change("a", at: nil))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "date")
        let decoded = try JSONDecoder().decode(FileChange.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.date)
    }
}
