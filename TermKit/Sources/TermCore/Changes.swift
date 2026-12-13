import Foundation

/// Includes a verified host key on SSH, not merely a user-editable display name.
public struct ChangeEnvironment: Codable, Hashable, Sendable {
    public var identity: String
    public var directory: String
    public var label: String
    public init(identity: String, directory: String, label: String) {
        self.identity = identity; self.directory = directory; self.label = label
    }
}

public struct FileChange: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    public var turnID: UUID
    public var environment: ChangeEnvironment
    public var path: String
    public var original: FileSnapshot
    public var updated: FileSnapshot
    /// When the change was made; nil in changes saved before 0.12. Rewinding a chat undoes the ones after.
    public var date: Date?
    public init(id: UUID = UUID(), sessionID: UUID, turnID: UUID, environment: ChangeEnvironment,
                path: String, original: FileSnapshot, updated: FileSnapshot, date: Date? = nil) {
        self.id = id; self.sessionID = sessionID; self.turnID = turnID; self.environment = environment
        self.path = path; self.original = original; self.updated = updated; self.date = date
    }
    public var canUndo: Bool { original.isRestorable && updated.isRestorable }
    public var diff: FileDiff? {
        guard canUndo else { return nil }
        return FileDiff(path: path, old: original.text ?? "", new: updated.text ?? "")
    }

    /// One card per environment + path, preserving the first original and final contents.
    public static func consolidated(_ changes: [FileChange]) -> [FileChange] {
        var result: [FileChange] = []
        for change in changes {
            if let index = result.firstIndex(where: { $0.environment == change.environment && $0.path == change.path }) {
                result[index].updated = change.updated
            } else { result.append(change) }
        }
        return result.filter { !$0.canUndo || $0.original != $0.updated }
    }
}

/// Line-based unified diff. Bound expensive alignment on pathological files; the fallback is a valid
/// (non-minimal) replacement hunk. Unlike an edit preview, headers/counts cover the complete file.
public struct FileDiff: Equatable, Sendable {
    public var additions: Int
    public var deletions: Int
    public var unified: String
    public init(path: String, old: String, new: String) {
        func lines(_ text: String) -> [String] {
            guard !text.isEmpty else { return [] }
            var result = text.components(separatedBy: "\n")
            if text.hasSuffix("\n") { result.removeLast() }
            return result
        }
        let a = lines(old), b = lines(new)
        var removed = Set<Int>(), inserted = Set<Int>()
        if a.count * b.count <= 4_000_000 && a.count + b.count < 8_000 {
            for edit in b.difference(from: a) {
                switch edit {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): inserted.insert(offset)
                }
            }
        } else {
            var head = 0, tail = 0
            while head < min(a.count, b.count), a[head] == b[head] { head += 1 }
            while tail < min(a.count, b.count) - head, a[a.count - tail - 1] == b[b.count - tail - 1] { tail += 1 }
            removed = Set(head..<(a.count - tail)); inserted = Set(head..<(b.count - tail))
        }
        // A trailing-newline-only edit is still a change to the last line.
        if old != new && removed.isEmpty && inserted.isEmpty && !a.isEmpty && !b.isEmpty {
            removed.insert(a.count - 1); inserted.insert(b.count - 1)
        }
        additions = inserted.count; deletions = removed.count
        guard old != new else { unified = "(no changes)"; return }
        var output = ["--- " + (old.isEmpty ? "/dev/null" : "a/" + path),
                      "+++ " + (new.isEmpty ? "/dev/null" : "b/" + path),
                      "@@ -\(a.isEmpty ? 0 : 1),\(a.count) +\(b.isEmpty ? 0 : 1),\(b.count) @@"]
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count && removed.contains(i) {
                output.append("-" + a[i])
                if i == a.count - 1 && !old.hasSuffix("\n") { output.append("\\ No newline at end of file") }
                i += 1
            } else if j < b.count && inserted.contains(j) {
                output.append("+" + b[j])
                if j == b.count - 1 && !new.hasSuffix("\n") { output.append("\\ No newline at end of file") }
                j += 1
            } else if i < a.count && j < b.count {
                output.append(" " + a[i]); i += 1; j += 1
            } else { break }
        }
        unified = output.joined(separator: "\n")
    }
}

/// Decorates only built-in file tools, never terminal/MCP/ssh_exec (arbitrary commands are not tracked).
public struct TrackingTools: ToolRunning {
    public var base: ToolBox
    public var sessionID: UUID
    public var environment: ChangeEnvironment
    public var turn: @Sendable () async -> UUID
    public var record: @Sendable (FileChange) async -> Void
    public init(base: ToolBox, sessionID: UUID, environment: ChangeEnvironment,
                turn: @escaping @Sendable () async -> UUID,
                record: @escaping @Sendable (FileChange) async -> Void) {
        self.base = base; self.sessionID = sessionID; self.environment = environment; self.turn = turn; self.record = record
    }
    public var specs: [ToolSpec] { base.specs }
    public func needsApproval(_ call: ToolCall) -> Bool { base.needsApproval(call) }
    public func summary(_ call: ToolCall) -> String { base.summary(call) }
    public func run(_ call: ToolCall, onOutput: @escaping @Sendable (String) -> Void) async -> ToolResult {
        guard ["write_file", "edit_file"].contains(call.name), let path = call.string("path") else {
            return await base.run(call, onOutput: onOutput)
        }
        let files = AgentFiles(workspace: base.workspace, remote: base.remote)
        // Failure to capture must disable undo, not prevent an otherwise permitted tool operation.
        let before = (try? await files.snapshot(path)) ?? FileSnapshot(exists: true, text: nil)
        let turnID = await turn()
        let result = await base.run(call, onOutput: onOutput)
        let after = (try? await files.snapshot(path)) ?? FileSnapshot(exists: true, text: nil)
        if before != after || (!result.isError && (!before.isRestorable || !after.isRestorable)) {
            // Normalize aliases so repeated writes share a card and undo stack.
            let normalized: String
            if base.remote == nil { normalized = (try? WorkspacePath.resolve(path, in: base.workspace)).map {
                String($0.path.dropFirst(base.workspace.resolvingSymlinksInPath().path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } ?? path } else {
                if path == "~" || path.hasPrefix("~/") { normalized = path }
                else {
                    let absolute = path.hasPrefix("/") ? path : (base.projectDirectory ?? "") + "/" + path
                    normalized = (absolute as NSString).standardizingPath
                }
            }
            await record(FileChange(sessionID: sessionID, turnID: turnID, environment: environment, path: normalized,
                                    original: before, updated: after, date: Date()))
        }
        return result
    }
}

public enum ChangeUndo {
    /// Restores newest first. Persist each acknowledgment: a later error must not repeat earlier undo.
    /// Refuses to overwrite external edits. Skips files without complete snapshots, keeping their records.
    public static func undo(turn: UUID, changes: [FileChange],
                            files: @Sendable (ChangeEnvironment) async throws -> AgentFiles,
                            didRestore: @Sendable (UUID) async -> Void) async throws {
        try await restore(changes.filter { $0.turnID == turn }, files: files, didRestore: didRestore)
    }
    public static func undoAll(changes: [FileChange],
                               files: @Sendable (ChangeEnvironment) async throws -> AgentFiles,
                               didRestore: @Sendable (UUID) async -> Void) async throws {
        try await restore(changes, files: files, didRestore: didRestore)
    }
    static func restore(_ changes: [FileChange], files: @Sendable (ChangeEnvironment) async throws -> AgentFiles,
                        didRestore: @Sendable (UUID) async -> Void) async throws {
        for change in changes.reversed() {
            guard change.canUndo else { continue }
            let layer = try await files(change.environment)
            let current = try await layer.snapshot(change.path)
            guard current == change.updated else { throw ToolError(message: "\(change.path) changed outside this chat; undo stopped to protect it") }
            try await layer.restore(change.path, to: change.original)
            await didRestore(change.id)
        }
    }
}
