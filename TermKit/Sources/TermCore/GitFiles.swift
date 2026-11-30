import Foundation

/// Read-only status for the current folder. Keys are built from the folder path the caller passed
/// (not from `git rev-parse --show-toplevel`), so they match the browser's rows even when the folder
/// sits behind a symlink such as macOS `/var` → `/private/var`.
public struct GitFileStatus: Sendable {
    public var branch: String
    public var badges: [String: String]
    public init(branch: String, badges: [String: String]) { self.branch = branch; self.badges = badges }
    public func badge(for path: String) -> String? {
        badges[path] ?? (badges.keys.contains { $0.hasPrefix(path + "/") } ? "M" : nil)
    }
    /// `prefix` is `git rev-parse --show-prefix` for `root`: porcelain paths are relative to the
    /// repository top, so it is stripped to make them relative to `root`.
    public static func parse(_ porcelain: String, root: String, prefix: String = "") -> [String: String] {
        var result: [String: String] = [:]
        for row in porcelain.split(separator: "\0", omittingEmptySubsequences: true) {
            guard row.count >= 4 else { continue }
            let code = row.prefix(2)
            var path = String(row.dropFirst(3))
            if !prefix.isEmpty {
                guard path.hasPrefix(prefix) else { continue }
                path = String(path.dropFirst(prefix.count))
            }
            let badge = code.contains("?") ? "?" : code.contains("D") ? "D" : code.contains("A") ? "A" : "M"
            result[(root == "/" ? "" : root) + "/" + path] = badge
        }
        return result
    }
    public static func read(shell: RemoteShell, directory: String) async throws -> GitFileStatus? {
        let output = TextBuffer(limit: 2_000_000)
        let command = "cd \(Shell.quote(directory)) && { branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || branch=$(git symbolic-ref --short HEAD); } && printf '%s\\n' \"$branch\" && git rev-parse --show-prefix && git status --porcelain=v1 -z --no-renames --untracked-files=all -- ."
        let code = try await shell.run(command: "sh -c " + Shell.quote(command), timeout: 30) { output.append($0) }
        guard code == 0 else { return nil }
        let parts = output.value.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let root = directory.count > 1 && directory.hasSuffix("/") ? String(directory.dropLast()) : directory
        return GitFileStatus(branch: String(parts[0]), badges: parse(String(parts[2]), root: root, prefix: String(parts[1])))
    }
}
