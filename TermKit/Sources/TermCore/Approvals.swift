import Foundation

/// A standing yes for one kind of tool call, made by answering "always" to an approval. It covers one command,
/// edits inside the project, one web host or one connector tool, never every tool for the rest of the session.
public struct ApprovalRule: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case command, edits, web, tool
    }

    public var kind: Kind
    /// The command prefix, project folder, host or tool name, depending on the kind.
    public var value: String

    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }

    /// What the rule covers: `git status commands`, `edits in ~/app`, `fetching from docs.swift.org`.
    public var scope: String {
        switch kind {
        case .command: return "\(value) commands"
        case .edits: return value.isEmpty ? "file edits" : "edits in \(value)"
        case .web: return "fetching from \(value)"
        case .tool: return value
        }
    }

    public var title: String { "Always allow " + scope }

    /// Commands whose second word says what they do, so allowing `git status` does not allow `git push`.
    static let subcommandTools: Set<String> = [
        "git", "npm", "pnpm", "yarn", "bun", "npx", "cargo", "go", "swift", "docker", "kubectl", "systemctl",
        "journalctl", "brew", "apt", "apt-get", "pip", "pip3", "uv", "poetry", "dotnet", "gradle", "mvn", "make",
        "composer", "bundle", "rails", "php", "terraform", "helm", "gh",
    ]

    /// Commands too broad to allow by name: they run other commands, delete, or reach other machines.
    static let broadCommands: Set<String> = [
        "sudo", "su", "doas", ".", "source", "rm", "sh", "bash", "zsh", "dash", "fish", "env", "xargs", "eval", "exec", "ssh",
        "scp", "rsync", "dd", "mkfs", "chmod", "chown", "kill", "pkill", "killall", "reboot", "shutdown", "curl",
        "command", "builtin", "nice", "timeout", "chroot", "wget", "python", "python3", "node", "perl", "ruby", "nohup", "time", "watch", "find", "mv", "truncate",
    ]

    static let builtInTools: Set<String> = ["ssh_exec", "write_file", "edit_file", "fetch_url"]

    /// The rule an "always" answer to `call` adds, or nil when the call is too broad to repeat unasked.
    public static func suggested(for call: ToolCall, projectDirectory: String? = nil) -> ApprovalRule? {
        let arguments = Self.arguments(of: call)
        switch call.name {
        case "ssh_exec":
            return commandPrefix(arguments["command"] as? String ?? "").map { ApprovalRule(kind: .command, value: $0) }
        case "write_file", "edit_file":
            return ApprovalRule(kind: .edits, value: projectDirectory ?? "")
        case "fetch_url":
            return host(of: arguments["url"] as? String ?? "").map { ApprovalRule(kind: .web, value: $0) }
        case "":
            return nil
        default:
            return ApprovalRule(kind: .tool, value: call.name)
        }
    }

    /// Whether the approval UI may offer a scoped standing permission for this call.
    public static func canOfferAlways(for call: ToolCall, projectDirectory: String? = nil) -> Bool {
        suggested(for: call, projectDirectory: projectDirectory) != nil
    }

    public func matches(_ call: ToolCall) -> Bool {
        let arguments = Self.arguments(of: call)
        switch kind {
        case .command:
            guard call.name == "ssh_exec", let command = arguments["command"] as? String else { return false }
            let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.commandPrefix(value) == value, Self.commandPrefix(trimmed) == value else { return false }
            return trimmed == value || trimmed.hasPrefix(value + " ") || trimmed.hasPrefix(value + "\t")
        case .edits:
            guard call.name == "write_file" || call.name == "edit_file",
                  let path = arguments["path"] as? String else { return false }
            return Self.isInside(path, folder: value)
        case .web:
            guard call.name == "fetch_url", let url = arguments["url"] as? String else { return false }
            return Self.host(of: url) == value
        case .tool:
            return call.name == value && !Self.builtInTools.contains(value)
        }
    }

    /// `git status` for `git status --short`, `ls` for `ls -la`; nil for chained or broad commands.
    static func commandPrefix(_ command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !chains(trimmed) else { return nil }
        let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        let safeWord: (String) -> Bool = { word in
            !word.isEmpty && word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0) || $0 == ".") }
        }
        guard let first = words.first, safeWord(first), !broadCommands.contains(first) else { return nil }
        if subcommandTools.contains(first) {
            // Global options can consume arguments (git -C path status). Never fall back to `git`.
            guard words.count > 1, safeWord(words[1]), !words[1].hasPrefix("-") else { return nil }
            return first + " " + words[1]
        }
        return first
    }

    /// True when the command runs more than one thing or redirects, so a prefix says little about it.
    static func chains(_ command: String) -> Bool {
        command.contains { ";&|`<>\n".contains($0) } || command.contains("$(")
    }

    /// Paths inside `folder`: relative ones, or ones under it. An empty folder is the on-device workspace,
    /// which the file tools never leave.
    static func isInside(_ path: String, folder: String) -> Bool {
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.split(separator: "/").contains("..") { return false }
        if folder.isEmpty { return true }
        if !path.hasPrefix("/"), !path.hasPrefix("~") { return true }
        var base = folder
        while base.count > 1, base.hasSuffix("/") { base.removeLast() }
        return path == base || path.hasPrefix(base + "/")
    }

    static func host(of url: String) -> String? {
        guard let host = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased(),
              !host.isEmpty else { return nil }
        return host
    }

    static func arguments(of call: ToolCall) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any] ?? [:]
    }
}

/// An environment is the verified SSH identity (or this device) and the physical project directory.
/// Resolve the directory on the host before constructing this value; never compare a raw `~/path`.
public struct ApprovalEnvironment: Hashable, Sendable {
    public var identity: String
    public var directory: String
    public var label: String

    public init(identity: String, directory: String, label: String) {
        self.identity = identity
        self.directory = directory
        self.label = label
    }
}

/// A chat keeps these in memory. A rule cannot be reused in a different host or project.
public struct ScopedApprovalRule: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let rule: ApprovalRule
    public let environment: ApprovalEnvironment

    public init(id: UUID = UUID(), rule: ApprovalRule, environment: ApprovalEnvironment) {
        self.id = id
        self.rule = rule
        self.environment = environment
    }

    public var description: String { "\(rule.scope) · \(environment.label):\(environment.directory)" }

    public func matches(_ call: ToolCall, in environment: ApprovalEnvironment) -> Bool {
        self.environment == environment && rule.matches(call)
    }
}
