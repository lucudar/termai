import Foundation

/// Advisory labels, not a shell parser or an authorization decision. An empty list does not mean safe.
public enum RiskTag: String, CaseIterable, Sendable, Identifiable {
    case privileged, serviceRestart, deletesFiles, rewritesHistory, network, installsPackages, outsideProject

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .privileged: return "sudo / privileged"
        case .serviceRestart: return "restarts or stops a service"
        case .deletesFiles: return "deletes files"
        case .rewritesHistory: return "force push / history rewrite"
        case .network: return "network"
        case .installsPackages: return "installs packages"
        case .outsideProject: return "writes outside the project"
        }
    }
}

public enum ActionRisk {
    /// Conservative lexical hints for common commands. Never used to grant standing permissions.
    public static func tags(for call: ToolCall, projectDirectory: String? = nil) -> [RiskTag] {
        var found = Set<RiskTag>()
        func matches(_ pattern: String, _ text: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        if call.name == "ssh_exec", let command = call.string("command") {
            // Quotes and executable paths must not hide a familiar command from the labels.
            let text = command.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "")
            let boundary = #"(?:^|[\s;&|(/])"#
            if matches(boundary + #"(?:sudo|su|doas)(?:\s|$)"#, text) { found.insert(.privileged) }
            if matches(boundary + #"systemctl\b[^;|&\n]*\b(?:restart|stop|try-restart|reload-or-restart)\b"#, text)
                || matches(boundary + #"service\s+\S+\s+(?:restart|stop)\b"#, text) { found.insert(.serviceRestart) }
            if matches(boundary + #"(?:rm|rmdir)(?:\s|$)"#, text)
                || matches(boundary + #"git\s+(?:-[^ ]+\s+)*clean\b"#, text)
                || matches(boundary + #"find\b[^;|&\n]*\s-delete\b"#, text) { found.insert(.deletesFiles) }
            if matches(boundary + #"git\b[^;|&\n]*\bpush\b[^;|&\n]*\s(?:--force(?:-with-lease|-if-includes)?|-\w*f\w*)(?:[=\s]|$)"#, text)
                || matches(boundary + #"git\b[^;|&\n]*\b(?:rebase|filter-branch|filter-repo)\b"#, text)
                || matches(boundary + #"git\b[^;|&\n]*\breset\b[^;|&\n]*--hard\b"#, text)
                || matches(boundary + #"git\b[^;|&\n]*\bcommit\b[^;|&\n]*--amend\b"#, text) { found.insert(.rewritesHistory) }
            // Inspect each network command separately: localhost in one must not mask another host.
            let segments = text.components(separatedBy: CharacterSet(charactersIn: ";|&\n"))
            for segment in segments where matches(boundary + #"(?:curl|wget|ssh|scp)(?:\s|$)"#, segment) {
                let words = segment.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                let targets = words.filter { $0.contains(":") || $0.contains(".") || $0.contains("@") || $0 == "localhost" }
                if targets.isEmpty || targets.contains(where: { !isLocalTarget($0) }) { found.insert(.network) }
            }
            if matches(boundary + #"(?:apt|apt-get|brew|pip|pip3|npm|pnpm|yarn|bun|gem|cargo|uv|poetry)\s+(?:[^;|&\n]*\s)?(?:install|add|ci)\b"#, text)
                || matches(boundary + #"(?:dnf|yum|apk)\s+(?:[^;|&\n]*\s)?(?:install|add)\b"#, text) { found.insert(.installsPackages) }
            // Conservative for shell writes: input paths to cp/mv may also be labelled.
            for segment in segments where matches(#">|(?:^|[\s/])(?:tee|cp|mv|install|touch|mkdir)\s|(?:^|[\s/])sed\s+-i"#, segment) {
                let paths = segment.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ">=")))
                    .filter { $0.hasPrefix("/") || $0.hasPrefix("~/") || $0.split(separator: "/").contains("..") }
                if paths.contains(where: { path in
                    if let projectDirectory { return !ApprovalRule.isInside(path, folder: projectDirectory) }
                    return true
                }) { found.insert(.outsideProject) }
            }
        }
        if call.name == "fetch_url", let url = call.string("url"), !isLocalTarget(url) { found.insert(.network) }
        if ["write_file", "edit_file"].contains(call.name), let path = call.string("path") {
            let base = projectDirectory ?? ""
            if !ApprovalRule.isInside(path, folder: base)
                || (projectDirectory == nil && (path.hasPrefix("/") || path.hasPrefix("~"))) {
                found.insert(.outsideProject)
            }
        }
        return RiskTag.allCases.filter { found.contains($0) }
    }

    private static func isLocalTarget(_ value: String) -> Bool {
        let value = value.lowercased()
        let candidate = value.contains("://") ? value : "http://" + value
        guard let host = URL(string: candidate)?.host else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }
}
