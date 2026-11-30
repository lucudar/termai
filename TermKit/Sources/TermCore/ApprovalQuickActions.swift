import Foundation

/// A deliberately smaller surface than in-app approval. Unknown tools and commands require the app.
/// This never grants a standing rule: an accepted notification allows exactly one pending call.
public enum ApprovalQuickActions {
    public static func allowsQuickAllow(for call: ToolCall, projectDirectory: String? = nil) -> Bool {
        guard ApprovalRule.canOfferAlways(for: call, projectDirectory: projectDirectory),
              ActionRisk.tags(for: call, projectDirectory: projectDirectory).isEmpty else { return false }
        switch call.name {
        case "ssh_exec":
            guard let command = call.string("command"), let prefix = ApprovalRule.commandPrefix(command) else { return false }
            // Risk tags are advisory, so absence of a tag alone must not authorize an arbitrary executable.
            let readOnly: Set<String> = ["pwd", "ls", "cat", "head", "tail", "wc", "echo", "grep",
                                         "git status"]
            // No shell expansion/escaping: even a familiar prefix must not hide executable text.
            guard !command.contains(where: { "\\$(){}".contains($0) }) else { return false }
            return readOnly.contains(prefix)
        case "write_file", "edit_file":
            guard let path = call.string("path"), !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return ApprovalRule.isInside(path, folder: projectDirectory ?? "")
        case "fetch_url":
            guard let raw = call.string("url"), let url = URL(string: raw),
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return false }
            return url.host != nil
        default:
            return false
        }
    }
}
