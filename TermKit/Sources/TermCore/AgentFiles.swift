import Foundation

/// A bounded text snapshot. An existing file with nil text is binary, too large, or unreadable.
/// Missing and unreadable are deliberately different: only the former can be undone by deleting.
public struct FileSnapshot: Codable, Equatable, Sendable {
    public var exists: Bool
    public var text: String?
    public init(exists: Bool, text: String?) { self.exists = exists; self.text = text }
    public var isRestorable: Bool { !exists || text != nil }
}

public struct FileEntry: Identifiable, Equatable, Sendable {
    public var name: String
    public var isDirectory: Bool
    public var size: Int?
    public var id: String { name }
    public init(name: String, isDirectory: Bool, size: Int? = nil) {
        self.name = name; self.isDirectory = isDirectory; self.size = size
    }
    static func sorted(_ entries: [FileEntry]) -> [FileEntry] {
        entries.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

/// Shared browser/snapshot/restore layer. Local operations use the same symlink boundary as ToolBox.
public struct AgentFiles: Sendable {
    public let workspace: URL
    public let remote: RemoteFiles?
    public init(workspace: URL, remote: RemoteFiles? = nil) { self.workspace = workspace; self.remote = remote }

    public func list(_ path: String) async throws -> [FileEntry] {
        if let remote { return try await remote.entries(path) }
        let url = try WorkspacePath.resolve(path, in: workspace)
        let urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])
        return try FileEntry.sorted(urls.map { url in
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            return FileEntry(name: url.lastPathComponent, isDirectory: values.isDirectory == true, size: values.fileSize)
        })
    }

    public func snapshot(_ path: String, maxBytes: Int = 512 * 1024) async throws -> FileSnapshot {
        let maxBytes = max(0, min(maxBytes, RemoteFiles.maxFileBytes))
        if let remote { return try await remote.snapshot(path, maxBytes: maxBytes) }
        let url = try WorkspacePath.resolve(path, in: workspace)
        guard FileManager.default.fileExists(atPath: url.path) else { return FileSnapshot(exists: false, text: nil) }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey])
        guard values.isRegularFile == true else { return FileSnapshot(exists: true, text: nil) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        let text = data.count <= maxBytes && !data.contains(0) ? String(data: data, encoding: .utf8) : nil
        return FileSnapshot(exists: true, text: text)
    }

    /// The file editor's Save: writes `text` to `path` in the project or the workspace.
    public func save(_ path: String, text: String) async throws {
        try await restore(path, to: FileSnapshot(exists: true, text: text))
    }

    public func restore(_ path: String, to snapshot: FileSnapshot) async throws {
        guard snapshot.isRestorable else { throw ToolError(message: "No undo snapshot for \(path)") }
        if let remote {
            if let text = snapshot.text { try await remote.write(path, content: text) }
            else { try await remote.remove(path) }
        } else {
            let url = try WorkspacePath.resolve(path, in: workspace)
            if let text = snapshot.text {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url, options: .atomic)
            } else if FileManager.default.fileExists(atPath: url.path) {
                // Never recursively remove a directory substituted for a created file.
                let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                guard values.isDirectory != true else { throw ToolError(message: "Refusing to remove directory: \(path)") }
                try FileManager.default.removeItem(at: url)
            }
        }
    }
}
