import Foundation

public struct SlashCommand: Equatable, Sendable {
    public var name: String
    public var usage: String
    public var help: String
}

public enum ParsedInput: Equatable, Sendable {
    case empty
    case prompt(String)
    /// `!cmd`: run directly on the active SSH host, bypassing the model.
    case shell(String)
    case command(name: String, args: String)
}

public enum Commands {
    public static let all: [SlashCommand] = [
        .init(name: "help", usage: "/help", help: "list commands"),
        .init(name: "setup", usage: "/setup", help: "add an API profile step by step"),
        .init(name: "config", usage: "/config", help: "open settings"),
        .init(name: "model", usage: "/model [id]", help: "show or switch model"),
        .init(name: "effort", usage: "/effort [auto|low|…|max]", help: "reasoning effort"),
        .init(name: "profile", usage: "/profile [name]", help: "show or switch API profile"),
        .init(name: "host", usage: "/host [name|off]", help: "show or switch SSH host"),
        .init(name: "cd", usage: "/cd [path|off]", help: "project folder on the SSH host"),
        .init(name: "terminal", usage: "/terminal", help: "open a real terminal on the SSH host (vim, htop, tmux)"),
        .init(name: "preview", usage: "/preview [port]", help: "open a web app running on the SSH host"),
        .init(name: "plan", usage: "/plan [task]", help: "plan first: look around and plan before changing anything"),
        .init(name: "build", usage: "/build", help: "build straight away, without the planning step"),
        .init(name: "approve", usage: "/approve [ask|auto]", help: "tool approval mode"),
        .init(name: "theme", usage: "/theme [id]", help: "show or switch theme"),
        .init(name: "system", usage: "/system [text|reset]", help: "show or set the system prompt"),
        .init(name: "memory", usage: "/memory [clear]", help: "show or clear the agent's long-term notes"),
        .init(name: "new", usage: "/new", help: "start a new topic: the chat stays, the context starts fresh"),
        .init(name: "compact", usage: "/compact", help: "summarize the session to free context"),
        .init(name: "sessions", usage: "/sessions [n]", help: "list or open earlier chats"),
        .init(name: "retry", usage: "/retry", help: "resend the last prompt"),
        .init(name: "copy", usage: "/copy", help: "copy the last answer"),
        .init(name: "export", usage: "/export", help: "share the session as Markdown"),
        .init(name: "clear", usage: "/clear", help: "clear the screen"),
    ]

    public static func parse(_ raw: String) -> ParsedInput {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .empty }
        if text.hasPrefix("!") {
            let command = text.dropFirst().trimmingCharacters(in: .whitespaces)
            return command.isEmpty ? .empty : .shell(command)
        }
        if text.hasPrefix("/") {
            let body = text.dropFirst()
            let name = body.prefix { !$0.isWhitespace }.lowercased()
            // A leading slash that is not a known command (e.g. a file path) is an ordinary prompt.
            guard all.contains(where: { $0.name == name }) else { return .prompt(text) }
            let args = body.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines)
            return .command(name: name, args: args)
        }
        return .prompt(text)
    }

    /// Commands matching a partially typed `/name` (no arguments yet).
    public static func suggestions(for input: String) -> [SlashCommand] {
        guard input.hasPrefix("/"), !input.contains(where: { $0.isWhitespace }) else { return [] }
        let partial = input.dropFirst().lowercased()
        return all.filter { $0.name.hasPrefix(partial) && $0.name != partial }
    }
}
