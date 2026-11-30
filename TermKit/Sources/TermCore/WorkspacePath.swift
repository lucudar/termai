import Foundation

/// Shared boundary for on-device tools and the terminal. Check both existing symlinks and parents of
/// new files, so a symlink cannot turn a workspace-relative read or write into an outside operation.
enum WorkspacePath {
    static func resolve(_ path: String, in workspace: URL) throws -> URL {
        let root = workspace.standardizedFileURL.resolvingSymlinksInPath()
        var relative = path.trimmingCharacters(in: .whitespaces)
        while relative.hasPrefix("/") { relative.removeFirst() }
        let candidate = relative.isEmpty || relative == "." ? root : root.appendingPathComponent(relative)
        let target = try canonical(candidate.standardizedFileURL)
        func contains(_ url: URL) -> Bool {
            root.path == "/" || url.path == root.path || url.path.hasPrefix(root.path + "/")
        }
        let parent = try canonical(candidate.deletingLastPathComponent().standardizedFileURL)
        guard contains(target), candidate.standardizedFileURL.path == root.path || contains(parent) else {
            throw ToolError(message: "path is outside the workspace: \(path)")
        }
        return target
    }

    /// Foundation may leave the entire path unresolved if its tail does not exist (notably on Linux).
    /// Walk back to an existing ancestor, resolve that, then restore the missing path components.
    private static func canonical(_ url: URL, depth: Int = 0) throws -> URL {
        guard depth < 64 else { throw ToolError(message: "too many symbolic links in workspace path") }
        let files = FileManager.default
        var ancestor = url
        var missing: [String] = []
        while true {
            if let destination = try? files.destinationOfSymbolicLink(atPath: ancestor.path) {
                let linked = destination.hasPrefix("/") ? URL(fileURLWithPath: destination)
                    : ancestor.deletingLastPathComponent().appendingPathComponent(destination)
                let resolved = try canonical(linked.standardizedFileURL, depth: depth + 1)
                return missing.reversed().reduce(resolved) { $0.appendingPathComponent($1) }
            }
            if files.fileExists(atPath: ancestor.path) || ancestor.path == "/" {
                return missing.reversed().reduce(ancestor.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }
            }
            missing.append(ancestor.lastPathComponent)
            ancestor.deleteLastPathComponent()
        }
    }
}
