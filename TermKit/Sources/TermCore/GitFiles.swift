import Foundation

/// Read-only status for the current folder; paths are absolute for matching nested browser rows.
public struct GitFileStatus: Sendable {
    public var branch: String
    public var badges: [String: String]
    public init(branch: String, badges: [String: String]) { self.branch = branch; self.badges = badges }
    public func badge(for path: String) -> String? {
        badges[path] ?? (badges.keys.contains { $0.hasPrefix(path + "/") } ? "M" : nil)
    }
    public static func parse(_ porcelain: String, root: String) -> [String: String] {
        var result: [String: String] = [:]
        for row in porcelain.split(separator: "\0", omittingEmptySubsequences: true) {
            guard row.count >= 4 else { continue }
            let code = row.prefix(2)
            let path = String(row.dropFirst(3))
            let badge = code.contains("?") ? "?" : code.contains("D") ? "D" : code.contains("A") ? "A" : "M"
            result[root + "/" + path] = badge
        }
        return result
    }
    public static func read(shell: RemoteShell, directory: String) async throws -> GitFileStatus? {
        let output = TextBuffer(limit: 2_000_000)
        let command = "cd \(Shell.quote(directory)) && { branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || branch=$(git symbolic-ref --short HEAD); } && printf '%s\\n' \"$branch\" && git rev-parse --show-toplevel && git status --porcelain=v1 -z --no-renames --untracked-files=all -- ."
        let code = try await shell.run(command: "sh -c " + Shell.quote(command), timeout: 30) { output.append($0) }
        guard code == 0 else { return nil }
        let parts = output.value.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        return GitFileStatus(branch: String(parts[0]), badges: parse(String(parts[2]), root: String(parts[1])))
    }
}
