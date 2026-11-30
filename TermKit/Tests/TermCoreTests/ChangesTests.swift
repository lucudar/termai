import XCTest
@testable import TermCore

private actor ChangeBag {
    var records: [FileChange] = []
    var restored: [UUID] = []
    func append(_ record: FileChange) { records.append(record) }
    func acknowledge(_ id: UUID) { restored.append(id) }
}

final class ChangesTests: XCTestCase {
    var root: URL!
    let sessionID = UUID(), turnID = UUID()
    let environment = ChangeEnvironment(identity: "this iPhone", directory: "/workspace", label: "This iPhone")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("changes-tests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    func call(_ name: String, _ arguments: [String: Any]) throws -> ToolCall {
        ToolCall(id: UUID().uuidString, name: name,
                 arguments: String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self))
    }
    private func tracker(_ bag: ChangeBag, turn: UUID? = nil) -> TrackingTools {
        let id = turn ?? turnID
        return TrackingTools(base: ToolBox(workspace: root, shell: nil), sessionID: sessionID, environment: environment,
                             turn: { id }, record: { await bag.append($0) })
    }
    func change(path: String = "a.txt", old: String?, new: String?, turn: UUID? = nil) -> FileChange {
        FileChange(sessionID: sessionID, turnID: turn ?? turnID, environment: environment, path: path,
                   original: FileSnapshot(exists: old != nil, text: old), updated: FileSnapshot(exists: new != nil, text: new))
    }

    func testTracksCreateEditAndCanonicalAliases() async throws {
        let bag = ChangeBag()
        let tracked = tracker(bag)
        let created = await tracked.run(try call("write_file", ["path": "a.txt", "content": "hello\n"]), onOutput: { _ in })
        XCTAssertFalse(created.isError)
        let edited = await tracked.run(try call("edit_file", ["path": "./a.txt", "old_string": "hello", "new_string": "world"]), onOutput: { _ in })
        XCTAssertFalse(edited.isError)
        let records = await bag.records
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[0].original, FileSnapshot(exists: false, text: nil))
        XCTAssertEqual(records[1].original.text, "hello\n")
        XCTAssertEqual(records[1].updated.text, "world\n")
        XCTAssertTrue(records.allSatisfy { $0.sessionID == sessionID && $0.turnID == turnID && $0.environment == environment })
        let cards = FileChange.consolidated(records)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards[0].updated.text, "world\n")
    }

    func testFailedAndReadOnlyCallsDoNotRecordChanges() async throws {
        let bag = ChangeBag()
        let tools = tracker(bag)
        _ = await tools.run(try call("edit_file", ["path": "missing", "old_string": "x", "new_string": "y"]), onOutput: { _ in })
        _ = await tools.run(try call("list_files", [:]), onOutput: { _ in })
        let count = await bag.records.count
        XCTAssertEqual(count, 0)
    }

    func testUndoTurnRestoresOriginalAndKeepsOtherTurns() async throws {
        let bag = ChangeBag()
        let initial = tracker(bag)
        _ = await initial.run(try call("write_file", ["path": "a.txt", "content": "one"]), onOutput: { _ in })
        let secondTurn = UUID()
        let next = tracker(bag, turn: secondTurn)
        _ = await next.run(try call("write_file", ["path": "a.txt", "content": "two"]), onOutput: { _ in })
        let records = await bag.records
        let files = AgentFiles(workspace: root)
        try await ChangeUndo.undo(turn: secondTurn, changes: records, files: { _ in files }, didRestore: { await bag.acknowledge($0) })
        let snapshot = try await files.snapshot("a.txt")
        XCTAssertEqual(snapshot.text, "one")
        let restored = await bag.restored
        XCTAssertEqual(restored, [records[1].id])
    }

    func testUndoAllReversesMultipleWritesAndDeletesCreatedFiles() async throws {
        let bag = ChangeBag()
        let tracked = tracker(bag)
        try Data("original".utf8).write(to: root.appendingPathComponent("existing"))
        for (path, content) in [("existing", "changed"), ("new/sub", "a"), ("new/sub", "b")] {
            _ = await tracked.run(try call("write_file", ["path": path, "content": content]), onOutput: { _ in })
        }
        let records = await bag.records, files = AgentFiles(workspace: root)
        try await ChangeUndo.undoAll(changes: records, files: { _ in files }, didRestore: { await bag.acknowledge($0) })
        let original = try await files.snapshot("existing"), missing = try await files.snapshot("new/sub")
        XCTAssertEqual(original.text, "original"); XCTAssertFalse(missing.exists)
        let restored = await bag.restored
        XCTAssertEqual(restored, records.reversed().map(\.id))
    }

    func testUndoStopsAtExternalChangesWithoutOverwriting() async throws {
        try Data("external".utf8).write(to: root.appendingPathComponent("a.txt"))
        let files = AgentFiles(workspace: root), record = change(old: "old", new: "agent")
        do {
            try await ChangeUndo.undoAll(changes: [record], files: { _ in files }, didRestore: { _ in XCTFail("Unexpected undo") })
            XCTFail("Must protect external edits")
        } catch { XCTAssertTrue(error.localizedDescription.contains("outside this chat")) }
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.txt")), "external")
    }

    func testUndoPartialProgressIsAcknowledged() async throws {
        let bag = ChangeBag(), files = AgentFiles(workspace: root)
        let bad = change(path: "bad", old: "old", new: "agent"), good = change(path: "good", old: nil, new: "agent")
        try Data("external".utf8).write(to: root.appendingPathComponent("bad"))
        try Data("agent".utf8).write(to: root.appendingPathComponent("good"))
        do { try await ChangeUndo.undoAll(changes: [bad, good], files: { _ in files }, didRestore: { await bag.acknowledge($0) }); XCTFail() }
        catch { }
        let ids = await bag.restored
        XCTAssertEqual(ids, [good.id]); XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("good").path))
    }

    func testBinaryAndHugeSnapshotsAreListedWithoutUndo() async throws {
        let files = AgentFiles(workspace: root), bag = ChangeBag()
        try Data([0, 1, 2]).write(to: root.appendingPathComponent("binary"))
        let binary = try await files.snapshot("binary")
        XCTAssertTrue(binary.exists); XCTAssertNil(binary.text)
        let tracked = tracker(bag)
        _ = await tracked.run(try call("write_file", ["path": "huge", "content": String(repeating: "x", count: 512 * 1024 + 1)]), onOutput: { _ in })
        let records = await bag.records
        XCTAssertEqual(records.count, 1); XCTAssertFalse(records[0].canUndo); XCTAssertNil(records[0].diff)
        try await ChangeUndo.undoAll(changes: records, files: { _ in files }, didRestore: { _ in XCTFail("Unrestorable file must be skipped") })
    }

    func testPreviewLimitAndInvalidUTF8() async throws {
        let files = AgentFiles(workspace: root)
        try Data(repeating: 65, count: 201 * 1024).write(to: root.appendingPathComponent("large"))
        try Data([0xff, 0xfe]).write(to: root.appendingPathComponent("invalid"))
        let large = try await files.snapshot("large", maxBytes: 200 * 1024), invalid = try await files.snapshot("invalid")
        XCTAssertNil(large.text); XCTAssertNil(invalid.text)
        let full = try await files.snapshot("large")
        XCTAssertEqual(full.text?.utf8.count, 201 * 1024)
    }

    func testContainmentForListingPreviewAndUndo() async throws {
        let outside = root.deletingLastPathComponent().appendingPathComponent("outside-\(UUID())")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data("safe".utf8).write(to: outside.appendingPathComponent("file"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: outside)
        let files = AgentFiles(workspace: root)
        do { _ = try await files.list("escape"); XCTFail() } catch { }
        do { _ = try await files.snapshot("escape/file"); XCTFail() } catch { }
        do { try await files.restore("escape/file", to: FileSnapshot(exists: false, text: nil)); XCTFail() } catch { }
        do { try await files.restore("../out", to: FileSnapshot(exists: true, text: "no")); XCTFail() } catch { }
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("file")), "safe")
    }

    func testListingFoldersFirstAndSizes() async throws {
        try Data("abc".utf8).write(to: root.appendingPathComponent("a.txt"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("z-folder"), withIntermediateDirectories: true)
        let entries = try await AgentFiles(workspace: root).list("")
        XCTAssertEqual(entries.map(\.name), ["z-folder", "a.txt"]); XCTAssertEqual(entries[1].size, 3)
    }

    func testSidecarRoundtripDoesNotChangeSessionFormatAndDeletesWithSession() throws {
        let storage = Storage(directory: root), session = Session(createdAt: Date(timeIntervalSince1970: 1000), updatedAt: Date(timeIntervalSince1970: 1000), messages: [ChatMessage(role: .user, content: "hello")])
        let record = change(old: "before", new: "after")
        storage.saveSession(session); storage.saveChanges([record], sessionID: session.id)
        XCTAssertEqual(storage.loadChanges(sessionID: session.id), [record])
        XCTAssertEqual(storage.loadSession(id: session.id), session)
        let json = try String(contentsOf: root.appendingPathComponent("sessions/\(session.id).json"))
        XCTAssertFalse(json.contains("original")); XCTAssertFalse(json.contains("changes"))
        XCTAssertEqual(storage.loadChanges(sessionID: UUID()), [])
        storage.deleteSession(id: session.id)
        XCTAssertEqual(storage.loadChanges(sessionID: session.id), [])
    }

    func testCorruptSidecarIsBackedUp() throws {
        let storage = Storage(directory: root), id = UUID()
        let path = root.appendingPathComponent("changes/\(id).json")
        try Data("invalid json".utf8).write(to: path)
        XCTAssertEqual(storage.loadChanges(sessionID: id), [])
        XCTAssertEqual(storage.takeLoadWarnings().count, 1)
        let contents = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("changes").path)
        XCTAssertTrue(contents.contains { $0.contains("corrupt-") })
    }

    func testDiffInsertionDeletionReplacementAndNewline() {
        let diff = FileDiff(path: "config.py", old: "a\nb\nc\n", new: "a\nB\nc\nd\n")
        XCTAssertEqual(diff.additions, 2); XCTAssertEqual(diff.deletions, 1)
        XCTAssertTrue(diff.unified.contains("@@ -1,3 +1,4 @@")); XCTAssertTrue(diff.unified.contains("-b\n+B"))
        let created = FileDiff(path: "new", old: "", new: "one\n")
        XCTAssertEqual(created.additions, 1); XCTAssertEqual(created.deletions, 0)
        let deleted = FileDiff(path: "old", old: "one\n", new: "")
        XCTAssertEqual(deleted.additions, 0); XCTAssertEqual(deleted.deletions, 1)
        let newline = FileDiff(path: "x", old: "x", new: "x\n")
        XCTAssertEqual(newline.additions, 1); XCTAssertTrue(newline.unified.contains("No newline"))
        XCTAssertEqual(FileDiff(path: "x", old: "x", new: "x").unified, "(no changes)")
    }

    func testLargeDiffFallbackIsBoundedAndKeepsCommonEdges() {
        let old = "start\n" + Array(repeating: "a", count: 9000).joined(separator: "\n") + "\nend\n"
        let new = "start\n" + Array(repeating: "b", count: 9000).joined(separator: "\n") + "\nend\n"
        let diff = FileDiff(path: "large", old: old, new: new)
        XCTAssertEqual(diff.additions, 9000); XCTAssertEqual(diff.deletions, 9000)
    }

    func testConsolidationSeparatesEnvironmentsAndDropsNetNoOps() {
        let a = change(old: "old", new: "new"), b = change(old: "new", new: "old")
        XCTAssertTrue(FileChange.consolidated([a, b]).isEmpty)
        var other = b; other.environment.identity = "other server"
        XCTAssertEqual(FileChange.consolidated([a, other]).count, 2)
    }

    func testGitPorcelainParsingPreservesSpecialFileNames() {
        let status = GitFileStatus(branch: "main", badges: GitFileStatus.parse(" M config.py\0A  spaced name\0 D removed\0?? line\nname\0", root: "/project"))
        XCTAssertEqual(status.badges["/project/config.py"], "M")
        XCTAssertEqual(status.badges["/project/spaced name"], "A")
        XCTAssertEqual(status.badges["/project/removed"], "D")
        XCTAssertEqual(status.badges["/project/line\nname"], "?")
        XCTAssertEqual(status.badge(for: "/project"), "M")
    }
}

#if os(macOS) || os(Linux)
extension ChangesTests {
    func testRemoteListingSnapshotAndRestoreWithQuotedPaths() async throws {
        let folder = root.appendingPathComponent("it's a project; $(echo nope)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("z-dir"), withIntermediateDirectories: true)
        let name = "file 'with\nspaces \t.txt "
        try Data("original\n".utf8).write(to: folder.appendingPathComponent(name))
        let remote = RemoteFiles(shell: LocalShell(), root: folder.path)
        let entries = try await remote.entries("")
        XCTAssertEqual(entries.map(\.name), ["z-dir", name]); XCTAssertEqual(entries[1].size, 9)
        let before = try await remote.snapshot(name)
        XCTAssertEqual(before.text, "original\n")
        let layer = AgentFiles(workspace: root, remote: remote)
        try await layer.restore(name, to: FileSnapshot(exists: true, text: "restored\n"))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(name)), "restored\n")
        let missing = try await remote.snapshot("deep/missing/file")
        XCTAssertFalse(missing.exists)
        try await layer.restore(name, to: FileSnapshot(exists: false, text: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
    }

    func testRemoteTracksNestedCreateAndUndoWithoutTouchingLocalWorkspace() async throws {
        let remoteRoot = root.appendingPathComponent("remote"), localRoot = root.appendingPathComponent("local")
        try FileManager.default.createDirectory(at: remoteRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: localRoot, withIntermediateDirectories: true)
        let bag = ChangeBag(), turn = turnID
        let tools = TrackingTools(base: ToolBox(workspace: localRoot, shell: LocalShell(), projectDirectory: remoteRoot.path),
                                  sessionID: sessionID, environment: environment, turn: { turn }, record: { await bag.append($0) })
        let result = await tools.run(try call("write_file", ["path": "sub/a 'file", "content": "hello"]), onOutput: { _ in })
        XCTAssertFalse(result.isError, result.text)
        let records = await bag.records
        XCTAssertEqual(records.count, 1); XCTAssertTrue(records[0].canUndo)
        XCTAssertFalse(records[0].original.exists)
        XCTAssertEqual(records[0].path, remoteRoot.path + "/sub/a 'file")
        let layer = AgentFiles(workspace: localRoot, remote: RemoteFiles(shell: LocalShell(), root: remoteRoot.path))
        try await ChangeUndo.undoAll(changes: records, files: { _ in layer }, didRestore: { await bag.acknowledge($0) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: remoteRoot.appendingPathComponent("sub/a 'file").path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: localRoot.path).isEmpty)
    }

    func testRemoteSnapshotSkipsBinaryAndOversizedFiles() async throws {
        try Data([0, 1, 2]).write(to: root.appendingPathComponent("binary"))
        try Data(repeating: 65, count: 512 * 1024 + 1).write(to: root.appendingPathComponent("huge"))
        let remote = RemoteFiles(shell: LocalShell(), root: root.path)
        let binary = try await remote.snapshot("binary"), huge = try await remote.snapshot("huge")
        XCTAssertTrue(binary.exists); XCTAssertNil(binary.text)
        XCTAssertTrue(huge.exists); XCTAssertNil(huge.text)
    }

    func testGitStatusQuietOutsideRepoAndReadsNestedFolder() async throws {
        let shell = LocalShell()
        let noRepo = try await GitFileStatus.read(shell: shell, directory: root.path)
        XCTAssertNil(noRepo)
        let initCommand = "cd \(Shell.quote(root.path)) && git init -q && mkdir -p sub && printf x > 'sub/a file' && printf y > other"
        let status = try await shell.run(command: initCommand, timeout: 10, onOutput: { _ in })
        XCTAssertEqual(status, 0)
        let unborn = try await GitFileStatus.read(shell: shell, directory: root.path)
        XCTAssertFalse(unborn?.branch.isEmpty ?? true)
        // This isolated fixture never commits to the checkout.
        let initial = try await shell.run(command: "cd \(Shell.quote(root.path)) && git -c user.name=Test -c user.email=test@example.invalid -c commit.gpgsign=false commit --allow-empty -qm initial", timeout: 10, onOutput: { _ in })
        XCTAssertEqual(initial, 0)
        let git = try await GitFileStatus.read(shell: shell, directory: root.appendingPathComponent("sub").path)
        XCTAssertEqual(git?.badges, [root.path + "/sub/a file": "?"])
        XCTAssertEqual(git?.branch, unborn?.branch)
        // Through a symlinked path the keys follow the path the caller browsed, not the resolved one.
        let link = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + "-link")
        try? FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        defer { try? FileManager.default.removeItem(at: link) }
        let linked = try await GitFileStatus.read(shell: shell, directory: link.appendingPathComponent("sub").path + "/")
        XCTAssertEqual(linked?.badges, [link.path + "/sub/a file": "?"])
    }

    func testGitStatusParseStripsPrefix() {
        let badges = GitFileStatus.parse(" M src/app/main.py\0?? src/app/new.txt\0 M other/x\0", root: "/srv/repo/src/app", prefix: "src/app/")
        XCTAssertEqual(badges, ["/srv/repo/src/app/main.py": "M", "/srv/repo/src/app/new.txt": "?"])
        XCTAssertEqual(GitFileStatus.parse("?? a\0", root: "/"), ["/a": "?"])
    }
}
#endif

extension ChangesTests {
    func testUndoRestoresDeletedFile() async throws {
        let files = AgentFiles(workspace: root), deleted = change(old: "original\n", new: nil)
        let bag = ChangeBag()
        try await ChangeUndo.undoAll(changes: [deleted], files: { _ in files }, didRestore: { await bag.acknowledge($0) })
        let restored = try await files.snapshot("a.txt")
        XCTAssertEqual(restored.text, "original\n")
    }

    func testSnapshotOfDirectoryIsNotRestorable() async throws {
        let snapshot = try await AgentFiles(workspace: root).snapshot("")
        XCTAssertTrue(snapshot.exists); XCTAssertFalse(snapshot.isRestorable)
    }
}

private struct SnapshotResponseShell: RemoteShell {
    var label: String { "fixture" }
    func run(command: String, timeout: TimeInterval, onOutput: @escaping @Sendable (String) -> Void) async throws -> Int {
        onOutput("termai:begin\n" + Data("abc".utf8).base64EncodedString() + "\ntermai:end\n")
        return 0
    }
}

extension ChangesTests {
    func testRemoteReadRechecksLimitAfterDecoding() async throws {
        let files = RemoteFiles(shell: SnapshotResponseShell(), root: "/fixture")
        do { _ = try await files.read("growing", maxBytes: 2); XCTFail("Must reject a file growing after the size check") }
        catch { XCTAssertTrue(error.localizedDescription.contains("limit exceeded")) }
    }
}
