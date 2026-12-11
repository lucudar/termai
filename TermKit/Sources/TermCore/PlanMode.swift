import Foundation

/// Whether a run may change things yet. The tool box of the run and the app share one gate, so the agent
/// (through exit_plan_mode) or the user can move a run from planning to building while it is going.
public final class PlanGate: @unchecked Sendable {
    private let lock = NSLock()
    private var planning: Bool
    private var automatic: Bool

    public init(planning: Bool, autoBuild: Bool = true) {
        self.planning = planning
        self.automatic = autoBuild
    }

    /// True while the run may only look around and plan.
    public var isPlanning: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return planning
        }
        set {
            lock.lock()
            planning = newValue
            lock.unlock()
        }
    }

    /// True when the agent may leave plan mode by itself; false asks the user to confirm the plan first.
    public var autoBuild: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return automatic
        }
        set {
            lock.lock()
            automatic = newValue
            lock.unlock()
        }
    }
}

/// Plan mode: the agent reads and thinks first, and changes nothing until the plan is done.
public enum PlanMode {
    public static let exitToolName = "exit_plan_mode"

    public static let exitSpec = ToolSpec(
        name: exitToolName,
        description: "Plan mode only. Call it when the plan is complete, to switch to build mode and start carrying the plan out. Send the final plan as 3 to 12 short steps. Do not call it while a question to the user is still open.",
        parametersJSON: #"{"type":"object","properties":{"plan":{"type":"array","items":{"type":"object","properties":{"step":{"type":"string"},"status":{"type":"string","enum":["pending","in_progress","completed"]}},"required":["step"]}},"summary":{"type":"string","description":"One or two sentences: the approach and what will change"}},"required":["plan"]}"#)

    /// Web lookups read without changing anything. They still ask the way they always do.
    static let lookupTools: Set<String> = ["fetch_url", "web_search"]

    /// What the system prompt says while plan mode is on.
    public static func prompt(autoBuild: Bool) -> String {
        let handoff = autoBuild
            ? "build mode turns on at once and you carry the plan out in the same turn"
            : "the user is asked to confirm it, and once they do build mode turns on and you carry the plan out"
        return [
            "Plan mode is on. Every request starts in it: until you call exit_plan_mode in this turn you may only look around, with the reading tools, web lookups and read-only commands (ls, cat, grep, git status, git diff and the like), and nothing may be changed.",
            "First understand the task: read the files involved and check how things work now. Then settle the approach: what changes, in which files, in what order, and how you will check the result.",
            "If a question to the user would change the plan, ask it and stop there instead of guessing.",
            "When the plan is complete, call exit_plan_mode with it as 3 to 12 short steps: \(handoff), keeping it current with update_plan.",
            "For a small follow-up to work that is already planned, call exit_plan_mode straight away with the steps that remain. A question that needs no changes is simply answered.",
        ].joined(separator: " ")
    }

    static let commandRefusal = "Plan mode is on, so only commands that read are run: ls, cat, grep, find, git status, git diff and the like, with pipes between them, and no redirection or substitution. Finish the plan, then call exit_plan_mode to switch to build mode and run this."

    static func toolRefusal(_ name: String) -> String {
        "Plan mode is on: \(name) is not available until the plan is done. Finish the plan, then call exit_plan_mode to switch to build mode."
    }

    // MARK: Read-only commands

    /// Commands that only read. Checked by name, so `sudo ls` and `env X=1 ls` do not pass.
    static let readOnlyCommands: Set<String> = [
        "ls", "cat", "head", "tail", "wc", "grep", "egrep", "fgrep", "rg", "pwd", "echo", "printf", "tree", "stat",
        "file", "du", "df", "ps", "uname", "whoami", "id", "date", "which", "whereis", "type", "printenv", "uptime",
        "free", "nproc", "lscpu", "lsblk", "sort", "uniq", "cut", "tr", "jq", "diff", "cmp", "basename", "dirname",
        "realpath", "readlink", "md5sum", "sha1sum", "sha256sum", "nl", "tac", "column", "test", "true", "false",
        "cd", "find", "strings", "less", "more", "sed", "awk", "lsof", "ss", "netstat", "dig", "nslookup", "host",
        "getent", "groups", "sw_vers", "lsb_release", "zcat", "zgrep", "journalctl", "dmesg", "vmstat", "seq", "rev",
        "comm", "paste", "expr", "hostname",
    ]

    /// Words that make one of those commands write, delete or run something else.
    static let writingWords: [String: Set<String>] = [
        "find": ["-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprintf", "-fprint0", "-fls"],
        "sort": ["-o"],
        "tree": ["-o"],
        "date": ["-s", "--set"],
        "journalctl": ["--rotate", "--flush", "--sync", "--relinquish-var", "--setup-keys", "--update-catalog"],
        "dmesg": ["-c", "-C", "--clear", "--read-clear", "-D", "-E", "-n", "--console-level", "--console-off", "--console-on"],
    ]

    /// Tools whose first argument says what they do, with the subcommands that only read.
    static let readOnlySubcommands: [String: Set<String>] = [
        "systemctl": ["status", "show", "cat", "is-active", "is-enabled", "is-failed", "list-units", "list-unit-files",
                      "list-timers", "list-sockets", "list-dependencies", "get-default"],
        "docker": ["ps", "images", "logs", "inspect", "version", "info", "top", "port", "diff", "history"],
        "kubectl": ["get", "describe", "logs", "top", "version", "explain", "api-resources", "cluster-info"],
        "npm": ["ls", "list", "view", "info", "outdated", "explain", "root", "prefix"],
        "pnpm": ["ls", "list", "why", "outdated", "root"],
        "yarn": ["list", "why", "info", "outdated"],
        "pip": ["list", "show", "freeze", "check"],
        "pip3": ["list", "show", "freeze", "check"],
        "cargo": ["tree", "metadata", "search"],
        "go": ["list", "version", "env", "doc"],
        "brew": ["list", "info", "search", "outdated", "deps", "config"],
        "apt": ["list", "show", "search", "policy"],
        "apt-cache": ["show", "search", "policy", "depends", "rdepends"],
    ]

    static let readOnlyGit: Set<String> = [
        "status", "log", "diff", "show", "blame", "rev-parse", "rev-list", "describe", "ls-files", "ls-tree", "ls-remote",
        "shortlog", "grep", "cat-file", "whatchanged", "merge-base", "name-rev", "for-each-ref", "show-ref",
        "count-objects", "check-ignore", "cherry", "range-diff", "version", "help",
    ]

    /// Tools that may be asked for their version: `node --version`, `python3 -V`.
    static let versionTools: Set<String> = [
        "python", "python3", "node", "npm", "npx", "pnpm", "yarn", "bun", "deno", "ruby", "php", "java", "javac", "go",
        "cargo", "rustc", "swift", "gcc", "g++", "clang", "make", "cmake", "git", "docker", "kubectl", "pip", "pip3",
        "uv", "poetry", "dotnet", "gradle", "mvn", "composer", "terraform", "helm", "nginx", "psql", "mysql",
        "sqlite3", "bash", "zsh", "curl", "wget", "tmux", "ffmpeg", "openssl",
    ]
    static let versionFlags: Set<String> = ["--version", "-version", "-V", "version"]
    /// `-v` is the version for these, and something else for many others.
    static let shortVersionTools: Set<String> = ["node", "npm", "npx", "pnpm", "yarn", "bun", "ruby", "php", "nginx"]

    static let doubleQuote: Character = "\u{22}"
    static let singleQuote: Character = "'"
    /// Outside quotes these end a statement, redirect, substitute or escape, so the words say little about the command.
    static let breaking: Set<Character> = [";", "`", "<", ">", "\n", "\\"]

    /// A lexical, best-effort check that a shell command only reads. It narrows what plan mode runs and
    /// never grants anything: a command that passes still goes through the usual approval.
    public static func isReadOnly(command: String) -> Bool {
        var text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        // Throwing output away is not a write.
        for harmless in ["2>/dev/null", "2> /dev/null", "2>&1", ">/dev/null", "> /dev/null"] {
            text = text.replacingOccurrences(of: harmless, with: " ")
        }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, let parts = pipeline(text) else { return false }
        return parts.allSatisfy { readOnlyPart($0) }
    }

    /// Splits a command line at unquoted `|`, `&&` and `||`. Nil when it redirects, substitutes, runs in the
    /// background or holds several statements.
    static func pipeline(_ command: String) -> [String]? {
        var parts: [String] = []
        var current = ""
        var quote: Character?
        let characters = Array(command)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            let opensSubstitution = character == "$" && index + 1 < characters.count && characters[index + 1] == "("
            if let open = quote {
                // Substitution still runs inside double quotes.
                if open == doubleQuote, character == "`" || opensSubstitution { return nil }
                if character == open { quote = nil }
                current.append(character)
            } else if character == singleQuote || character == doubleQuote {
                quote = character
                current.append(character)
            } else if character == "|" || character == "&" {
                let doubled = index + 1 < characters.count && characters[index + 1] == character
                if character == "&", !doubled { return nil }
                parts.append(current)
                current = ""
                if doubled { index += 1 }
            } else if breaking.contains(character) || opensSubstitution {
                return nil
            } else {
                current.append(character)
            }
            index += 1
        }
        guard quote == nil else { return nil }
        parts.append(current)
        return parts
    }

    /// The words of one command, split at spaces outside quotes, with the quotes removed.
    static func shellWords(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        var quote: Character?
        var started = false
        for character in text {
            if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
            } else if character == singleQuote || character == doubleQuote {
                quote = character
                started = true
            } else if character == " " || character == "\t" {
                if started || !current.isEmpty { words.append(current) }
                current = ""
                started = false
            } else {
                current.append(character)
            }
        }
        if started || !current.isEmpty { words.append(current) }
        return words
    }

    static func readOnlyPart(_ part: String) -> Bool {
        let words = shellWords(part)
        guard let first = words.first else { return false }
        // `/usr/bin/git` is git.
        let name = first.split(separator: "/").last.map { String($0) } ?? first
        let rest = Array(words.dropFirst())
        if rest.count == 1, versionTools.contains(name),
           versionFlags.contains(rest[0]) || (rest[0] == "-v" && shortVersionTools.contains(name)) {
            return true
        }
        // `--output=file` writes, whatever the command.
        if rest.contains(where: { $0.hasPrefix("--output") }) { return false }
        if name == "git" { return readOnlyGitCommand(rest) }
        if let allowed = readOnlySubcommands[name] {
            guard let sub = rest.first, allowed.contains(sub) else { return false }
            return !(name == "go" && rest.contains("-w"))
        }
        guard readOnlyCommands.contains(name) else { return false }
        if let banned = writingWords[name], rest.contains(where: { banned.contains($0) }) { return false }
        switch name {
        case "sed":
            return !rest.contains(where: { $0.hasPrefix("-i") || $0.hasPrefix("--in-place") })
        case "sort":
            return !rest.contains(where: { $0.hasPrefix("-o") })
        case "awk":
            return !rest.contains(where: { $0.contains("system(") || $0.contains(">") || $0.contains("|") })
        case "journalctl":
            return !rest.contains(where: { $0.hasPrefix("--vacuum") })
        case "hostname":
            return rest.allSatisfy { $0.hasPrefix("-") }
        case "uniq":
            // A second file name is where uniq writes.
            return rest.filter { !$0.hasPrefix("-") }.count <= 1
        default:
            return true
        }
    }

    /// `git status`, `git log`, `git diff` and the listing forms of branch, tag, remote, stash and config.
    static func readOnlyGitCommand(_ arguments: [String]) -> Bool {
        var rest = arguments
        // Options that do not change what the subcommand does to the repository.
        while let first = rest.first, first == "--no-pager" || first == "-P" || first == "--no-optional-locks" {
            rest.removeFirst()
        }
        guard let sub = rest.first, !sub.hasPrefix("-") else { return false }
        let options = Array(rest.dropFirst())
        let next = options.first ?? ""
        switch sub {
        case "branch":
            let changing: Set<String> = ["-d", "-D", "-m", "-M", "-c", "-C", "-f", "-u", "--delete", "--move", "--copy",
                                         "--force", "--unset-upstream", "--edit-description"]
            return options.allSatisfy { $0.hasPrefix("-") && !changing.contains($0) && !$0.hasPrefix("--set-upstream") }
        case "tag":
            return options.isEmpty || next == "-l" || next == "--list"
        case "remote":
            return options.isEmpty || ["-v", "--verbose", "show", "get-url"].contains(next)
        case "stash":
            return next == "list" || next == "show"
        case "worktree":
            return next == "list"
        case "submodule":
            return options.isEmpty || next == "status" || next == "summary"
        case "reflog":
            return next != "expire" && next != "delete"
        case "config":
            let reading: Set<String> = ["--get", "--get-all", "--get-regexp", "--list", "-l"]
            let changing: Set<String> = ["--unset", "--unset-all", "--add", "--replace-all", "--edit", "-e",
                                         "--rename-section", "--remove-section"]
            return options.contains(where: { reading.contains($0) }) && !options.contains(where: { changing.contains($0) })
        default:
            return readOnlyGit.contains(sub)
        }
    }
}

/// A tool box that follows the gate: while planning it offers only what reads, plus exit_plan_mode.
public struct PlanModeTools: ToolRunning {
    public var base: ToolRunning
    public var gate: PlanGate
    /// Called once the run has left plan mode, with the plan as checklist text.
    public var didExit: @Sendable (String) async -> Void

    public init(base: ToolRunning, gate: PlanGate, didExit: @escaping @Sendable (String) async -> Void = { _ in }) {
        self.base = base
        self.gate = gate
        self.didExit = didExit
    }

    public var specs: [ToolSpec] {
        let all = base.specs
        guard gate.isPlanning else { return all }
        return all.filter { offersWhilePlanning($0.name) } + [PlanMode.exitSpec]
    }

    /// By name: what the base runs without asking, plus commands (the reading ones pass) and web lookups.
    func offersWhilePlanning(_ name: String) -> Bool {
        if name == "ssh_exec" || name == Plan.toolName || PlanMode.lookupTools.contains(name) { return true }
        return !base.needsApproval(ToolCall(id: "", name: name, arguments: "{}"))
    }

    /// What to tell the model when plan mode does not run `call`, or nil when it may run.
    func refusal(_ call: ToolCall) -> String? {
        guard gate.isPlanning else { return nil }
        if call.name == "ssh_exec" {
            return PlanMode.isReadOnly(command: call.string("command") ?? "") ? nil : PlanMode.commandRefusal
        }
        if call.name == Plan.toolName || PlanMode.lookupTools.contains(call.name) { return nil }
        return base.needsApproval(call) ? PlanMode.toolRefusal(call.name) : nil
    }

    public func needsApproval(_ call: ToolCall) -> Bool {
        if call.name == PlanMode.exitToolName { return gate.isPlanning && !gate.autoBuild }
        // A refused call runs nothing, so there is nothing to approve.
        if refusal(call) != nil { return false }
        return base.needsApproval(call)
    }

    public func summary(_ call: ToolCall) -> String {
        // The final plan shows the way update_plan does: as the plan of the run.
        call.name == PlanMode.exitToolName ? Plan.toolName : base.summary(call)
    }

    public func run(_ call: ToolCall, onOutput: @escaping @Sendable (String) -> Void) async -> ToolResult {
        if call.name == PlanMode.exitToolName { return await leavePlanMode(call) }
        if let reason = refusal(call) { return ToolResult(text: reason, isError: true) }
        return await base.run(call, onOutput: onOutput)
    }

    private func leavePlanMode(_ call: ToolCall) async -> ToolResult {
        guard gate.isPlanning else {
            return ToolResult(text: "Build mode is already on. Carry the plan out and keep it current with update_plan.")
        }
        guard let steps = Plan.steps(fromArguments: call.arguments) else {
            return ToolResult(text: "exit_plan_mode needs plan: the final list of {step, status} to carry out", isError: true)
        }
        gate.isPlanning = false
        let text = Plan.render(steps)
        await didExit(text)
        return ToolResult(text: text + "\n\nPlan accepted. Build mode is on: every tool is available again and the plan-mode limits no longer apply. Carry the plan out now, step by step, and keep it current with update_plan.")
    }
}
