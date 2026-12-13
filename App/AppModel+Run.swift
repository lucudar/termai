import Foundation
import Observation
import PhotosUI
import SwiftUI
import TermCore
import TermSSH
import UIKit

@MainActor
extension AppModel {
    // MARK: Agent runs

    /// Sends a prompt. While a run is going it waits in the queue and joins after the current step.
    func send(_ text: String) {
        guard !changesBusy else { return }
        guard let profile = activeProfile else { return fail("no gateway yet. add one in settings, or type /setup") }
        guard let model = activeModel else { return fail("no model selected. pick one in the model menu or use /model <id>") }
        // One chat grows without end: its older part moves under Recents before it slows things down.
        rollOverIfNeeded()
        let attached = attachments
        attachments = []
        var parts = text.isEmpty ? [String]() : [text]
        var shown = parts
        var images: [String] = []
        for attachment in attached {
            switch attachment.kind {
            case .image(let url):
                images.append(url)
            case .text(let body):
                parts.append("<file name=\"\(attachment.name)\">\n\(body)\n</file>")
            case .file(let path):
                parts.append("[\(attachment.name) is saved in the on-device workspace at \(path)]")
            }
            shown.append("📎 " + attachment.name)
        }
        let transcriptID = append(.user, shown.joined(separator: "\n"))
        let message = ChatMessage(role: .user, content: parts.joined(separator: "\n\n"),
                                  images: images.isEmpty ? nil : images)
        if isRunning {
            queuedMessages.append(message)
            queuedTranscriptIDs.append(transcriptID)
            saveSessionNow()
            return
        }
        if session.messages.isEmpty { session.title = String((text.isEmpty ? attached.first?.name ?? "attachment" : text).prefix(48)) }
        // Where this prompt starts, so the chat can go back to it (long press on the prompt, or Stop before an answer).
        session.checkpoints = (session.checkpoints ?? []) + [Checkpoint(transcriptID: transcriptID, messageCount: session.messages.count)]
        session.messages.append(message)
        saveSessionNow()
        startRun(profile: profile, model: model)
    }

    /// Hands the queued messages to the agent; they reach the history through its `.message` events.
    func takeQueued() -> [ChatMessage] {
        let queued = queuedMessages
        // Show queued prompts at delivery, after all of the preceding round's tool rows.
        let delivered: [TranscriptItem] = queuedTranscriptIDs.compactMap { (id: UUID) -> TranscriptItem? in
            session.transcript.first { $0.id == id }
        }
        let deliveredIDs: Set<UUID> = Set(queuedTranscriptIDs)
        session.transcript.removeAll { deliveredIDs.contains($0.id) }
        session.transcript += delivered
        queuedMessages = []
        queuedTranscriptIDs = []
        // Remain in snapshots until the agent emits the matching completed message.
        inflightMessages += queued
        return queued
    }

    func startRun(profile: Profile, model: String) {
        guard !isDemoMode else { return info("Demo mode is offline") }
        guard !changesBusy else { return }
        changeTurnID = UUID()
        returnPromptOnStop = nil
        rewoundFrom = nil
        isRunning = true
        usageLine = nil
        runStart = Date()
        assistantItemID = nil
        thinkingItemID = nil
        runContextLimit = profile.contextLimit
        beginBackgroundGrace()
        // Plan first or build straight away. The gate lets the agent, or the mode chip, switch while the run goes.
        let gate = Prefs.shared.beginRun()
        beginRunActivity()
        let apiKey = secrets.secret(for: profile.secretKey) ?? ""
        if profile.baseURL.lowercased().hasPrefix("http://"), !apiKey.isEmpty {
            info("note: \(profile.name) uses plain http, so the API key is sent unencrypted")
        }
        let history = session.messages
        let host = activeHost
        let effort = settings.effort
        let memory = memoryStore

        runTask = Task { [weak self] in
            guard let self else { return }
            var completed = false
            var outcome = "failed"
            do {
                var shell: SSHConnection?
                if let host {
                    do {
                        shell = try await self.connect(to: host)
                    } catch {
                        throw UserFacingError(message: "ssh \(host.name): \(error.localizedDescription). Run stopped; no on-device tools were used.")
                    }
                }
                try Task.checkCancellation()
                // With a project folder on the host, the file tools work there and its AGENTS.md is read.
                var projectDirectory: String?
                var notes: String?
                let environment: ApprovalEnvironment
                if let shell, let host {
                    // Resolve on the actual host. A missing folder aborts, never falls back to HOME.
                    let folder = host.workingDirectory.flatMap { $0.isEmpty ? nil : $0 } ?? "~"
                    let output = TextBuffer(limit: 16_000)
                    let command = "cd \(Self.remoteProjectPath(folder)) 2>/dev/null && pwd -P"
                    let code = try await shell.run(command: command, timeout: 30) { output.append($0) }
                    let canonical = output.value.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard code == 0, canonical.hasPrefix("/"), !canonical.contains("\n"), !canonical.contains("\r") else {
                        throw UserFacingError(message: "folder \(folder) on \(host.name) no longer exists or is inaccessible; run stopped")
                    }
                    projectDirectory = canonical
                    environment = ApprovalEnvironment(identity: "\(host.id)|\(host.address)|\(shell.hostKey)",
                                                       directory: canonical, label: host.name)
                    self.approvalEnvironments[self.approvalSelectionKey(for: host, hostKey: shell.hostKey)] = environment
                    notes = await self.projectNotes(shell: shell, host: host, directory: canonical)
                } else {
                    environment = ApprovalEnvironment(identity: "this iPhone",
                        directory: self.workspace.resolvingSymlinksInPath().path, label: "this iPhone")
                }
                let system = SystemPrompt.build(
                    custom: self.settings.systemPrompt, hostLabel: shell == nil ? nil : host?.address,
                    projectDirectory: projectDirectory, projectNotes: notes,
                    planMode: gate.isPlanning, autoBuild: gate.autoBuild, memory: memory.load(),
                    capabilities: ExtraTools.promptLines + DeviceTools.promptLines)
                var request = profile.chatRequest(
                    apiKey: apiKey, model: model,
                    messages: [ChatMessage(role: .system, content: system)] + history,
                    effort: effort)
                // Each step re-reads the system prompt, the tools and the history so far from the cache.
                request.promptCaching = true
                let box = ToolBox(workspace: self.workspace, shell: shell, projectDirectory: projectDirectory)
                let changeEnvironment = ChangeEnvironment(identity: environment.identity, directory: environment.directory, label: environment.label)
                let builtIn = TrackingTools(base: box, sessionID: self.session.id, environment: changeEnvironment,
                    turn: { [weak self] in await self?.changeTurnID ?? UUID() },
                    record: { [weak self] change in await self?.recordChange(change) })
                // Web search, HTTP requests and long-term notes everywhere; moving and deleting files only in the
                // on-device workspace, since on a host the shell does that.
                let extra = ExtraTools(base: builtIn, workspace: projectDirectory == nil ? self.workspace : nil, memory: memory)
                let device = DeviceTools(base: extra)
                // Tools of the enabled connectors come after the built-in ones, as mcp_<connector>_<tool>.
                let remote = await self.remoteTools()
                try Task.checkCancellation()
                let everything: ToolRunning = remote.isEmpty ? device : ToolSet(base: device, remote: remote)
                // While the gate says planning, only what reads is offered, plus exit_plan_mode.
                let tools = PlanModeTools(base: everything, gate: gate, didExit: { [weak self] plan in
                    await self?.didExitPlanMode(plan)
                })
                let agent = Agent(client: OpenAIClient(), tools: tools, maxSteps: 200, contextTokens: profile.contextLimit)
                let project = projectDirectory
                try await agent.run(
                    request: request,
                    approve: { [weak self] call, summary in
                        guard let self else { return .deny }
                        if call.name == PlanMode.exitToolName { return await self.requestPlanApproval(call) }
                        // Requests, deletions and opening links are asked about every time.
                        let everyTime = ExtraTools.askEveryTime.contains(call.name) || call.name == "open_url"
                        let rule: ApprovalRule? = everyTime ? nil : ApprovalRule.suggested(for: call, projectDirectory: project)
                        let detail = ToolBox.preview(call) ?? ToolSet.argumentsPreview(call) ?? ExtraTools.preview(call)
                        return await self.requestApproval(summary, detail: detail, call: call, rule: rule, environment: environment)
                    },
                    emit: { [weak self] event in await self?.handle(event) },
                    inbox: { [weak self] in await self?.takeQueued() ?? [] })
                completed = true
                outcome = "done"
                self.postTaskNotification("Task finished")
            } catch {
                if error is CancellationError || Task.isCancelled {
                    self.info("stopped")
                    outcome = "stopped"
                } else {
                    self.fail(error.localizedDescription)
                    self.postTaskNotification("Task failed — open the chat for details")
                    if AppModel.isContextOverflow(error.localizedDescription) {
                        self.info("the conversation no longer fits this model. /compact summarizes it, /new starts a fresh topic")
                    } else if let effort, AppModel.mentionsEffort(error.localizedDescription) {
                        self.info("this model or gateway did not take effort \(effort.title). pick Auto in the model menu, or /effort auto")
                    }
                }
            }
            self.endRunActivity(outcome)
            self.finishRun(resumeQueue: completed, compactIfFull: completed)
        }
    }

    func projectNotes(shell: SSHConnection, host: SSHHost, directory: String) async -> String? {
        let key = host.id.uuidString + "|" + directory
        if let cached = notesCache[key] { return cached.isEmpty ? nil : cached }
        let notes = await RemoteFiles(shell: shell, root: directory).projectNotes()
        notesCache[key] = notes ?? ""
        if let notes {
            let names = ["AGENTS.md", "CLAUDE.md"].filter { notes.contains($0 + ":\n") }
            info("using " + names.joined(separator: " + ") + " from \(host.name):\(directory)")
        }
        return notes
    }

    static func isContextOverflow(_ message: String) -> Bool {
        let text = message.lowercased()
        let phrases = ["context length", "context window", "context_length", "maximum context", "too many tokens",
                       "prompt is too long", "input is too long", "reduce the length"]
        return phrases.contains { text.contains($0) }
    }

    static func mentionsEffort(_ message: String) -> Bool {
        let text = message.lowercased()
        return text.contains("reasoning_effort") || text.contains("reasoning.effort")
            || (text.contains("reasoning") && text.contains("effort"))
    }

    static func percent(_ tokens: Int, of limit: Int) -> Int {
        guard limit > 0 else { return 0 }
        return min(999, Int((Double(tokens) / Double(limit) * 100).rounded()))
    }

    /// Ends the run. Messages still queued start the next one, unless the run was stopped or failed:
    /// then they stay in the history and go with the next prompt. After an agent run that finished,
    /// `compactIfFull` lets a nearly full context be compacted without being asked.
    func finishRun(resumeQueue: Bool = true, compactIfFull: Bool = false) {
        for index in session.transcript.indices where session.transcript[index].status == .running {
            session.transcript[index].status = .failed
        }
        isRunning = false
        runTask = nil
        assistantItemID = nil
        thinkingItemID = nil
        toolItems = [:]
        Prefs.shared.endRun()
        BackgroundKeepAlive.shared.stop()
        let queued = takeQueued()
        session.messages += inflightMessages
        inflightMessages = []
        if let prompt = returnPromptOnStop {
            returnPromptOnStop = nil
            if queued.isEmpty { returnUnansweredPrompt(prompt) }
        }
        session.updatedAt = Date()
        saveSessionNow()
        refreshRecents()
        let used = Self.percent(lastInputTokens, of: runContextLimit)
        endBackgroundGrace()
        guard !queued.isEmpty else {
            if compactIfFull, used >= 75, Prefs.shared.autoCompact, !session.messages.isEmpty {
                // One chat for everything: make room without being asked, so the chat can go on.
                info("context \(used)% full. compacting so the chat can go on")
                compactCommand(quiet: true)
            } else if used >= 85, !contextHintShown {
                contextHintShown = true
                info("context \(used)% full. /compact summarizes the session so the model keeps room to work")
            }
            return
        }
        guard resumeQueue, let profile = activeProfile, let model = activeModel else {
            info(queued.count == 1 ? "kept your queued message. it goes with the next one"
                                   : "kept your \(queued.count) queued messages. they go with the next one")
            return
        }
        startRun(profile: profile, model: model)
    }

    func handle(_ event: AgentEvent) {
        switch event {
        case .assistantDelta(let delta):
            thinkingItemID = nil
            if assistantItemID == nil { assistantItemID = append(.assistant, "") }
            mutateItem(assistantItemID) { $0.text += delta }
        case .reasoningDelta(let delta):
            if thinkingItemID == nil { thinkingItemID = append(.thinking, "") }
            mutateItem(thinkingItemID) { item in
                item.text += delta
                if item.text.utf8.count > 48_000 { item.text = String(item.text.suffix(16_000)) }
            }
        case .message(let message):
            if message.role == .user { changeTurnID = UUID() }
            if let index = inflightMessages.firstIndex(of: message) { inflightMessages.remove(at: index) }
            session.messages.append(message)
            scheduleSessionSave()
            if message.role == .assistant || message.role == .user {
                assistantItemID = nil
                thinkingItemID = nil
            }
        case .toolStarted(let call, let summary):
            thinkingItemID = nil
            // The plan the agent leaves plan mode with shows as the plan at once, also while it waits to be confirmed.
            var text = ""
            if call.name == PlanMode.exitToolName, let steps = Plan.steps(fromArguments: call.arguments) {
                text = Plan.render(steps)
            }
            toolItems[call.id] = append(.tool, text, title: summary, status: .running)
            noteRunStep(summary)
        case .toolOutput(let id, let chunk):
            appendOutput(toolItems[id], chunk)
        case .toolFinished(let id, let result, let denied):
            mutateItem(toolItems[id]) { item in
                item.status = denied ? .denied : (result.isError ? .failed : .ok)
                if denied {
                    // A plan that was sent back keeps its steps on screen.
                    if !item.isPlan || item.text.isEmpty {
                        item.text = result.text.hasPrefix("Skipped") ? "skipped" : "declined"
                    }
                } else if item.text.isEmpty {
                    item.text = String(result.text.prefix(2_000))
                } else if result.isError, let last = result.text.split(separator: "\n").last {
                    if !item.text.hasSuffix("\n") { item.text += "\n" }
                    item.text += last
                }
            }
            // The Dynamic Island follows the plan.
            if let itemID = toolItems[id], let item = session.transcript.last(where: { $0.id == itemID }),
               item.isPlan, item.status == .ok {
                noteRunPlan(Plan.parse(item.text))
            }
            scheduleSessionSave()
        case .usage(let input, let output):
            lastInputTokens = input
            let seconds = Int(Date().timeIntervalSince(runStart).rounded())
            let context = Self.percent(input, of: runContextLimit)
            usageLine = "\(Self.compact(input)) in · \(Self.compact(output)) out · ctx \(context)% · \(seconds)s"
        case .retrying(let attempt, let delay, let reason):
            info("\(reason). trying again in \(Int(delay.rounded()))s (attempt \(attempt + 1))")
        }
    }

    static func compact(_ count: Int) -> String {
        count >= 1_000 ? String(format: "%.1fk", Double(count) / 1_000) : "\(count)"
    }

    /// `850`, `12.4k`, `128k`, `1M`.
    static func tokens(_ count: Int) -> String {
        func trimmed(_ value: Double, _ unit: String) -> String {
            let text = String(format: "%.1f", value)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + unit
        }
        if count >= 1_000_000 { return trimmed(Double(count) / 1_000_000, "M") }
        if count >= 1_000 { return trimmed(Double(count) / 1_000, "k") }
        return "\(count)"
    }

    func cancel() {
        guard isRunning else { return }
        // Stopped before anything came back: the prompt returns to the composer, as if it was never sent.
        returnPromptOnStop = session.transcript.last(where: { $0.kind == .user })?.id
        runTask?.cancel()
        if pendingApproval != nil { resolveApproval(.deny) }
    }

    // MARK: Approval

    /// Asks before a tool call, unless permissions are bypassed or an "Always" answer in this chat covers it.
    /// `force` asks whatever the permissions: the plan is confirmed that way.
    func requestApproval(_ summary: String, detail: String? = nil, call: ToolCall? = nil,
                         rule: ApprovalRule? = nil, environment: ApprovalEnvironment? = nil,
                         force: Bool = false) async -> ApprovalDecision {
        if !force {
            if settings.approvalMode == .auto || alwaysAllow { return .allow }
            if let call, let environment, (approvalRules[session.id] ?? []).contains(where: { $0.matches(call, in: environment) }) { return .allow }
        }
        if Task.isCancelled { return .deny }
        pendingApprovalEnvironment = environment ?? currentApprovalEnvironment
        pendingApproval = PendingApproval(summary: summary, detail: detail, rule: rule, call: call)
        scrollTick += 1
        runActivityPhase("approval")
        postTaskNotification("Needs your approval")
        return await withCheckedContinuation { approvalContinuation = $0 }
    }

    func resolveApproval(_ decision: ApprovalDecision) {
        pendingApproval = nil
        pendingApprovalEnvironment = nil
        runActivityPhase(Prefs.shared.phase == .planning ? "planning" : "working")
        approvalContinuation?.resume(returning: decision)
        approvalContinuation = nil
    }

    /// "Always" never means bypass everything, even when invoked from a typed command.
    func allowAlways() {
        if let rule = pendingApproval?.alwaysRule, let environment = pendingApprovalEnvironment {
            let scoped = ScopedApprovalRule(rule: rule, environment: environment)
            approvalRules[session.id, default: []].append(scoped)
            info("allowing \(scoped.description) for the rest of this topic")
        } else {
            info("Always isn't offered for sudo, chained or other broad commands; allowing this call once")
        }
        resolveApproval(.allow)
    }

    /// Shell.quote is public; leave only the leading tilde for the remote shell to expand.
    static func remoteProjectPath(_ path: String) -> String {
        if path == "~" { return "~" }
        if path.hasPrefix("~/") { return "~/" + Shell.quote(String(path.dropFirst(2))) }
        return Shell.quote(path)
    }

    // MARK: SSH

    /// The open connection to `host`, or a new one. Unless `quiet`, the chat says what it is doing.
    func connect(to host: SSHHost, quiet: Bool = false) async throws -> SSHConnection {
        guard !isDemoMode else { throw UserFacingError(message: "Demo mode never connects to hosts") }
        if let connection, connectionHostID == host.id, connectionAddress == host.address,
           host.trustedHostKey == nil || host.trustedHostKey == connection.hostKey, connection.isConnected {
            return connection
        }
        await dropConnection()
        let credentials = try credentials(for: host)
        let note: (String) -> Void = { [weak self] text in
            guard !quiet else { return }
            self?.info(text)
        }
        note("connecting to \(host.address)…")
        let new = try await SSHConnection.connect(credentials, label: host.name, trustedHostKey: host.trustedHostKey)
        if host.trustedHostKey == nil, !new.hostKey.isEmpty, let index = hosts.firstIndex(where: { $0.id == host.id }) {
            hosts[index].trustedHostKey = new.hostKey
            storage.saveHosts(hosts)
            note("first connection: trusting host key \(SSHKeys.fingerprint(ofOpenSSHKey: new.hostKey))")
        }
        homePlaceAvailable[approvalSelectionKey(for: host, hostKey: new.hostKey)] = true
        if let index = hosts.firstIndex(where: { $0.id == host.id }) {
            hosts[index].lastConnectedAt = Date()
            storage.saveHosts(hosts)
        }
        connectionRevision += 1
        connection = new
        connectionHostID = host.id
        connectionAddress = host.address
        return new
    }

    /// The password or key stored for `host`, ready to connect with.
    func credentials(for host: SSHHost) throws -> SSHCredentials {
        guard let secret = secrets.secret(for: host.secretKey), !secret.isEmpty else {
            throw UserFacingError(message: "no password or key stored for this host. add one in Settings › Environments")
        }
        return SSHCredentials(
            host: host.host, port: host.port, username: host.username,
            secret: host.auth == .password
                ? .password(secret)
                : .privateKey(pem: secret, passphrase: secrets.secret(for: host.passphraseKey)))
    }

    /// A connection of its own for the terminal or a preview, so switching the chat's environment does not
    /// close them. The host key is checked, and recorded on first use, as for the agent's connection.
    func openDedicatedConnection(to host: SSHHost) async throws -> SSHConnection {
        guard !isDemoMode else { throw UserFacingError(message: "Demo mode never connects to hosts") }
        let credentials = try credentials(for: host)
        let trusted = hosts.first(where: { $0.id == host.id })?.trustedHostKey ?? host.trustedHostKey
        let new = try await SSHConnection.connect(credentials, label: host.name, trustedHostKey: trusted)
        if trusted == nil, !new.hostKey.isEmpty, let index = hosts.firstIndex(where: { $0.id == host.id }) {
            hosts[index].trustedHostKey = new.hostKey
            storage.saveHosts(hosts)
        }
        return new
    }

    func dropConnection() async {
        let old = connection
        if let host = hosts.first(where: { $0.id == connectionHostID }) {
            homePlaceAvailable[approvalSelectionKey(for: host)] = false
        }
        connectionRevision += 1
        connection = nil
        connectionHostID = nil
        connectionAddress = nil
        await old?.close()
    }

    /// `!command`: run directly on the active host and tell the model what happened.
    func runShell(_ command: String) {
        guard !isRunning else { return info("busy. stop the current run first") }
        guard let host = activeHost else {
            return fail("no SSH host selected. add one in /config, then pick it with /host <name>")
        }
        isRunning = true
        runTask = Task { [weak self] in
            guard let self else { return }
            var itemID: UUID?
            do {
                let shell = try await self.connect(to: host)
                let id = self.append(.tool, "", title: "ssh \(host.name) $ \(command)", status: .running)
                itemID = id
                let (output, continuation) = AsyncStream<String>.makeStream()
                let forwarder = Task { [weak self] in
                    for await chunk in output { self?.appendOutput(id, chunk) }
                }
                let code: Int
                do {
                    code = try await shell.run(command: command, timeout: 300) { continuation.yield($0) }
                } catch {
                    continuation.finish()
                    await forwarder.value
                    throw error
                }
                continuation.finish()
                await forwarder.value
                self.mutateItem(id) { $0.status = code == 0 ? .ok : .failed }
                if code != 0 { self.appendOutput(id, "[exit \(code)]") }
                let text = self.session.transcript.first { $0.id == id }?.text ?? ""
                self.session.messages.append(ChatMessage(
                    role: .user,
                    content: "[I ran this on \(host.address) myself]\n$ \(command)\n\(Truncate.middle(text, limit: 4_000))\n[exit \(code)]"))
            } catch {
                self.mutateItem(itemID) { $0.status = .failed }
                if error is CancellationError || Task.isCancelled {
                    self.info("stopped")
                } else {
                    self.fail("ssh \(host.name): \(error.localizedDescription)")
                }
            }
            self.finishRun()
        }
    }
}
