import Foundation
import TermCore

@MainActor
extension AppModel {
    /// The chat the app was last in.
    static let lastChatKey = "chat.last"
    /// What `lastChatKey` holds once the open chat was deleted: the app then starts with a new chat.
    static let freshChatMark = "new"
    /// A chat whose new topic is not on disk yet: a chat with an empty context is not written.
    static let topicResetKey = "chat.topicReset"
    /// The line a new topic leaves in the transcript. The chat draws it as a divider.
    static let topicMark = "· · ·  new topic  · · ·"
    static let rollOverRows = 400
    static let rowsKeptOnScreen = 60
    /// The chat that was on screen when it was deleted. Undo opens it again.
    static var deletedOpenChat: UUID?

    // MARK: One chat

    /// Opens the chat the app was last in. There is one chat that goes on, not a new one per launch.
    func restoreChat() {
        guard !isDemoMode, session.isEmpty else { return }
        defer { showStorageWarnings() }
        if let noted = UserDefaults.standard.string(forKey: Self.lastChatKey) {
            // Once the open chat was deleted the note is not an id, and the app starts with a new chat.
            if let saved = UUID(uuidString: noted), let loaded = storage.loadSession(id: saved) { adopt(loaded) }
        } else if let latest = storage.sessionSummaries(limit: 1).first, let loaded = storage.loadSession(id: latest.id) {
            // No note yet: the first launch after an update from a version that kept none.
            adopt(loaded)
        }
    }

    func adopt(_ loaded: Session) {
        var restored = loaded
        // A run that was cut off with the app is over.
        for index in restored.transcript.indices where restored.transcript[index].status == .running {
            restored.transcript[index].status = .failed
        }
        if UserDefaults.standard.string(forKey: Self.topicResetKey) == restored.id.uuidString {
            restored.messages = []
            restored.checkpoints = nil
            if restored.transcript.last?.text != Self.topicMark {
                restored.transcript.append(TranscriptItem(kind: .info, text: Self.topicMark))
            }
        }
        session = restored
        refreshChanges()
        scrollTick += 1
    }

    // MARK: New chat, delete chat

    /// A new chat. The one on screen is saved and stays in the menu, under Recents.
    func newChat() {
        guard !isRunning else { return info("busy. stop the current run first") }
        guard !changesBusy, !session.transcript.isEmpty || !session.messages.isEmpty else { return }
        saveSessionNow()
        session = Session()
        resetChatState()
        refreshRecents()
    }

    /// Deletes a chat. Deleting the one on screen starts a new chat; Undo, for a few seconds, opens it again.
    func deleteChat(_ id: UUID) {
        guard id == session.id else { return deleteSession(id) }
        guard !isRunning else { return info("busy. stop the current run first") }
        guard !changesBusy, pendingDeletedChats[id] == nil else { return }
        Self.deletedOpenChat = id
        deleteSession(id)
        resetChatState()
        // The next launch starts with a new chat, not with whichever chat is left.
        if !isDemoMode { UserDefaults.standard.set(Self.freshChatMark, forKey: Self.lastChatKey) }
    }

    /// Undo in the banner: deleted chats come back, and the one that was on screen is opened again unless
    /// a new chat has been started since.
    func undoDeletion() {
        let reopen = Self.deletedOpenChat
        Self.deletedOpenChat = nil
        undoChatDeletion()
        guard let reopen, !isRunning, showsHome, let loaded = storage.loadSession(id: reopen) else { return }
        resume(loaded)
    }

    /// What belonged to the chat that was on screen and must not carry over into the next one.
    func resetChatState() {
        attachments = []
        notesCache = [:]
        alwaysAllow = false
        usageLine = nil
        lastInputTokens = 0
        contextHintShown = false
        if settings.alwaysStartWithDefault == true, let profile = activeProfile {
            update {
                $0.activeModel = profile.preferredModel
                $0.effort = profile.defaultEffort
            }
        }
        refreshChanges()
        scrollTick += 1
    }

    /// One chat grows without end. Past a few hundred rows the older part moves into its own entry under
    /// Recents in the menu, so saving and drawing stay quick. The model's context goes on unchanged.
    func rollOverIfNeeded() {
        let rows = session.transcript
        guard !isRunning, !changesBusy, !isDemoMode, rows.count > Self.rollOverRows else { return }
        // Split at a prompt, so no turn is cut in half, and keep the latest part on screen.
        let newest = rows.count - Self.rowsKeptOnScreen
        guard let cut = rows.indices.last(where: { $0 <= newest && rows[$0].kind == .user }), cut > 0 else { return }
        let older = Array(rows[..<cut])
        let title = older.first(where: { $0.kind == .user }).map { String($0.text.prefix(48)) } ?? session.title
        let note = ChatMessage(role: .user, content: "[An earlier part of a longer chat, kept for reading. Its messages are not in the context.]")
        let archive = Session(title: title, createdAt: session.createdAt, updatedAt: session.updatedAt,
                              messages: [note], transcript: older)
        storage.saveSession(archive)
        var kept = Array(rows[cut...])
        kept.insert(TranscriptItem(kind: .info, text: "earlier messages are in the menu, under Recents"), at: 0)
        session.transcript = kept
        session.createdAt = Date()
        saveSessionNow()
        refreshRecents()
    }

    /// A base URL as typed: `https://` is assumed when no scheme is given.
    nonisolated static func normalizedBaseURL(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("://") else { return trimmed }
        return "https://" + trimmed
    }

    // MARK: Memory

    /// The agent's long-term notes: `remember` writes them, every request reads them.
    var memoryStore: MemoryStore {
        MemoryStore(file: storage.directory.appendingPathComponent("memory.md"))
    }

    /// `/memory`: what the agent remembers. `/memory clear` empties it.
    func memoryCommand(_ args: String) {
        let store = memoryStore
        if ["clear", "reset"].contains(args.lowercased()) {
            store.save("")
            return info("memory cleared")
        }
        let notes = store.notes
        guard !notes.isEmpty else {
            return info("nothing remembered yet. the agent saves lasting facts with remember; Settings › Agent › Memory edits them")
        }
        info(notes.map { "· " + $0 }.joined(separator: "\n") + "\n\n/memory clear empties it; Settings › Agent › Memory edits it")
    }

    // MARK: Plan mode

    /// Plan first, or build straight away. During a run the change acts on the next step.
    func setPlanMode(_ value: Bool) {
        let prefs = Prefs.shared
        guard prefs.planMode != value || prefs.gate != nil else { return }
        prefs.setPlanMode(value)
        if isRunning, prefs.gate != nil {
            info(value ? "plan mode: changes wait until the plan is done" : "build mode: every tool is available again")
        }
    }

    /// `/plan [task]`: plan first, and send the task when one is given.
    func planCommand(_ args: String) {
        setPlanMode(true)
        let task = args.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty else {
            let after = Prefs.shared.autoBuild ? "then starts building by itself" : "then asks before it builds"
            return info("plan first: the agent looks around and writes a plan before it changes anything, " + after)
        }
        // The task is the prompt; the command line itself need not stay in the transcript.
        if let last = session.transcript.last, last.kind == .user, last.text.hasPrefix("/plan") {
            session.transcript.removeLast()
        }
        send(task)
    }

    /// `/build`
    func buildCommand() {
        setPlanMode(false)
        info("build straight away: the agent starts on the work without a planning step")
    }

    /// The agent finished planning and switched to building, by itself or once the user confirmed the plan.
    func didExitPlanMode(_ plan: String) {
        Prefs.shared.phase = .building
        info("plan ready. building")
        noteRunPlan(Plan.parse(plan))
        runActivityPhase("working")
    }

    /// The agent finished planning and asks to start building. Asked even when permissions are bypassed:
    /// confirming the plan is the point of turning the automatic switch off.
    func requestPlanApproval(_ call: ToolCall) async -> ApprovalDecision {
        let steps = Plan.steps(fromArguments: call.arguments) ?? []
        let list = steps.enumerated().map { "\($0.offset + 1). \($0.element.step)" }.joined(separator: "\n")
        let summary = (call.string("summary") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return await requestApproval(summary.isEmpty ? "The plan is ready" : summary, detail: list.isEmpty ? nil : list,
                                     call: call, rule: nil, environment: nil, force: true)
    }
}
