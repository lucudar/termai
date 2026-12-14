import Foundation
import Observation
import PhotosUI
import SwiftUI
import TermCore
import TermSSH
import UIKit

struct PendingApproval: Identifiable, Equatable {
    let id = UUID()
    let summary: String
    /// Diff or file preview shown under the summary.
    var detail: String? = nil
    /// What "Always" adds for the rest of the chat; nil when the call is too broad to repeat unasked.
    var rule: ApprovalRule? = nil

    /// Original call retained for full commands, risk hints and optional agent explanation.
    var call: ToolCall? = nil

    /// The rule "Always" offers. Edits and writes always have one, also in demo mode where no call exists.
    var alwaysRule: ApprovalRule? {
        if let rule { return rule }
        if call == nil, (summary.hasPrefix("edit ") || summary.hasPrefix("write ")) { return ApprovalRule(kind: .edits, value: "") }
        return nil
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let text: String
}

/// A line over the input after files are added: what happened to them, or what went wrong.
struct ComposerNotice: Equatable {
    let id = UUID()
    var text: String
    var isError: Bool
}

/// Every sheet the app shows, from one place, so two presentations never fight over the same view.
enum AppSheet: Identifiable {
    case share(String)
    /// A new SSH environment from the environment menu.
    case host(SSHHost)
    /// "Open folder…" on the SSH environment.
    case folder
    case connectors
    /// Every saved chat, to open or delete one.
    case chats
    case changes
    case settings
    /// The project's files, from the menu.
    case files

    var id: String {
        switch self {
        case .share: return "share"
        case .host(let host): return "host-" + host.id.uuidString
        case .folder: return "folder"
        case .connectors: return "connectors"
        case .chats: return "chats"
        case .changes: return "changes"
        case .settings: return "settings"
        case .files: return "files"
        }
    }
}

/// Tools that take the whole screen over the chat.
enum AppCover: String, Identifiable {
    /// A shell on a pseudo-terminal on the SSH environment.
    case terminal
    /// A web app on the SSH environment, through a forwarded port.
    case preview

    var id: String { rawValue }
}

/// The `/setup` wizard: each step consumes one line of input.
enum SetupStep {
    case name
    case baseURL(name: String)
    case apiKey(name: String, baseURL: String)
    case model(name: String, baseURL: String, apiKey: String, models: [String])

    var placeholder: String {
        switch self {
        case .name: return "profile name"
        case .baseURL: return "base url"
        case .apiKey: return "api key (hidden)"
        case .model: return "model id"
        }
    }

    var isSecret: Bool {
        if case .apiKey = self { return true }
        return false
    }
}

struct UserFacingError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

@MainActor
@Observable
final class AppModel {
    /// The appearance that follows iOS, as `settings.themeID` holds it. The other two are the ids of
    /// `Theme.paper` and `Theme.dusk`.
    static let autoAppearance = "auto"

    var profiles: [Profile] = []
    var hosts: [SSHHost] = []
    var settings = AppSettings()
    var session = Session()
    var input = ""
    var isRunning = false
    var pendingApproval: PendingApproval?
    var setup: SetupStep?
    /// The menu that slides in from the left, over the chat.
    var menuOpen = false
    /// On a wide screen (iPad) the menu is a sidebar beside the chat; this hides it.
    var sidebarCollapsed = false
    /// Set by the root view: the window is wide enough for the sidebar.
    var wideLayout = false
    var sheet: AppSheet?
    /// The terminal or the preview, full screen.
    var cover: AppCover?
    /// The shell and the preview live on when their screen closes, until they end or the environment changes.
    var terminalController: TerminalController?
    var previewController: PreviewController?
    /// A file open in the editor over Files.
    var editorDocument: EditorDocument?
    /// Whether iOS is in dark mode, for the appearance that follows it.
    var systemDark = UITraitCollection.current.userInterfaceStyle == .dark
    var usageLine: String?
    /// Bumped when the transcript should jump to the bottom.
    var scrollTick = 0
    var recentSessions: [SessionSummary] = []
    var pendingDeletedChats: [UUID: SessionSummary] = [:]
    /// The prompt to give back if the run is stopped before anything came of it.
    var returnPromptOnStop: UUID?
    /// Bumped to put the cursor in the composer.
    var focusComposerTick = 0
    /// The chat as it was before the last rewind, for Undo in the banner. Nil once files were undone too.
    var rewoundFrom: RewoundChat?
    @ObservationIgnored var pendingDeleteTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var recentsTask: Task<Void, Never>?
    var chatsRevision = 0
    var gatewayStatuses: [UUID: GatewayStatus] = [:]
    var gatewayChecks: Set<UUID> = []
    var notificationPermissionPending = false
    var notificationMessage: String?
    var contentSizeCategory = UIApplication.shared.preferredContentSizeCategory
    var connectionRevision = 0
    /// Files and photos for the next prompt.
    var attachments: [PendingAttachment] = []
    /// Names of picked files and photos still being read.
    var attachmentsLoading: [String] = []
    var composerNotice: ComposerNotice?
    /// Screenshot mode: every folded turn shown unfolded.
    var expandAllActivity = false
    var showPhotoPicker = false
    /// Prompt tokens of the last request: the context ring and `ctx %`.
    var lastInputTokens = 0

    // Browsing and per-session change sidecars (not part of Session JSON).
    var fileChanges: [FileChange] = []
    var changesBusy = false
    var changesOutput: String?
    var isDemoMode = false
    @ObservationIgnored var changeTurnID = UUID()

    // Connectors (remote MCP servers).
    var connectors: [Connector] = []
    var connectorTools: [UUID: [MCPTool]] = [:]
    var connectorErrors: [UUID: String] = [:]
    var connectorBusy: Set<UUID> = []

    @ObservationIgnored let storage: Storage
    @ObservationIgnored let secrets: SecretStore
    @ObservationIgnored let workspace: URL
    @ObservationIgnored var runTask: Task<Void, Never>?
    @ObservationIgnored var approvalContinuation: CheckedContinuation<ApprovalDecision, Never>?
    @ObservationIgnored var alwaysAllow = false
    /// "Always" answers per chat: each covers one command, the project's edits, a host or a connector tool.
    var approvalRules: [UUID: [ScopedApprovalRule]] = [:]
    /// Only verified, physical remote directories are eligible for standing rules.
    var approvalEnvironments: [String: ApprovalEnvironment] = [:]
    @ObservationIgnored var pendingApprovalEnvironment: ApprovalEnvironment?
    @ObservationIgnored var sessionSaveTask: Task<Void, Never>?
    @ObservationIgnored var inflightMessages: [ChatMessage] = []
    /// Messages sent while a run is going. The agent picks them up after its current step.
    var queuedMessages: [ChatMessage] = []
    var queuedTranscriptIDs: [UUID] = []
    /// Per-place home metadata; failed probes are cached too, with a short retry interval.
    var homeGitStatuses: [String: GitFileStatus] = [:]
    var homePlaceAvailable: [String: Bool] = [:]
    @ObservationIgnored var homeProbeDates: [String: Date] = [:]
    @ObservationIgnored var homeProbes: Set<String> = []
    @ObservationIgnored var connection: SSHConnection?
    @ObservationIgnored var connectionHostID: UUID?
    @ObservationIgnored var connectionAddress: String?
    @ObservationIgnored var assistantItemID: UUID?
    @ObservationIgnored var toolItems: [String: UUID] = [:]
    @ObservationIgnored var promptHistory: [String] = []
    @ObservationIgnored var historyIndex: Int?
    @ObservationIgnored var runStart = Date()
    @ObservationIgnored var listedSessions: [SessionSummary] = []
    @ObservationIgnored var thinkingItemID: UUID?
    @ObservationIgnored var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// AGENTS.md / CLAUDE.md per host and project folder, read once per session.
    @ObservationIgnored var notesCache: [String: String] = [:]
    @ObservationIgnored var runContextLimit = Profile.defaultContextWindow
    @ObservationIgnored var contextHintShown = false
    @ObservationIgnored var mcpClients: [UUID: MCPClient] = [:]

    init() {
        let files = FileManager.default
        let arguments = ProcessInfo.processInfo.arguments
        let demoFlags: Set<String> = ["-demo", "-demoHome", "-demoActivity", "-demoQueue", "-demoExpanded",
                                      "-demoApproval", "-demoChats", "-demoSettings", "-demoSettingsRules",
                                      "-demoFiles", "-demoChanges", "-demoMenu", "-demoConnectors",
                                      "-demoTerminal", "-demoPreview", "-demoEditor"]
        let isDemo = arguments.contains { demoFlags.contains($0) }
        isDemoMode = isDemo
        let support: URL
        if isDemo {
            // Screenshot mode: sample content, nothing read from or written to real storage.
            let scratch = files.temporaryDirectory.appendingPathComponent("termai-demo-\(UUID().uuidString)")
            support = scratch.appendingPathComponent("support")
            workspace = scratch.appendingPathComponent("workspace")
            secrets = InMemorySecretStore()
        } else {
            support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TermAI")
            workspace = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
            secrets = KeychainStore()
        }
        try? files.createDirectory(at: support, withIntermediateDirectories: true)
        try? files.createDirectory(at: workspace, withIntermediateDirectories: true)
        storage = Storage(directory: support)
        profiles = storage.loadProfiles()
        hosts = storage.loadHosts()
        settings = storage.loadSettings()
        connectors = storage.loadConnectors()

        if isDemo {
            loadDemo(withApproval: arguments.contains("-demoApproval"), home: arguments.contains("-demoHome"))
            if !arguments.contains("-demoHome") || arguments.contains("-demoFiles") || arguments.contains("-demoChanges") {
                loadFilesChangesDemo()
            }
            if arguments.contains("-demoFiles") { sheet = .files }
            if arguments.contains("-demoChanges") { sheet = .changes }
            if arguments.contains("-demoChats") { sheet = .chats }
            expandAllActivity = arguments.contains("-demoExpanded") || arguments.contains("-demoActivity") || arguments.contains("-demoQueue")
            if arguments.contains("-demoActivity") || arguments.contains("-demoQueue") { loadActivityDemo() }
            if arguments.contains("-demoQueue") { send("also check the nginx log") }
            if arguments.contains("-demoSettings") || arguments.contains("-demoSettingsRules") { sheet = .settings }
            if arguments.contains("-demoSettingsRules") { loadSettingsRulesDemo() }
            if arguments.contains("-demoMenu") { menuOpen = true }
            if arguments.contains("-demoConnectors") {
                loadConnectorsDemo()
                sheet = .connectors
            }
            if arguments.contains("-demoTerminal"), let host = activeHost {
                terminalController = TerminalController(host: host)
                cover = .terminal
            }
            if arguments.contains("-demoEditor") {
                sheet = .files
                editorDocument = EditorDocument(path: "config.py", text: Self.demoConfig, context: nil)
            }
            if arguments.contains("-demoPreview"), let host = activeHost {
                previewController = PreviewController(host: host)
                cover = .preview
            }
        } else {
            refreshRecents()
            // Model discovery: fill the picker from /models unless a hand-made list makes it unnecessary.
            if let profile = activeProfile, profile.discovers, profile.models.isEmpty {
                refreshModels(for: profile.id, quiet: true)
            }
        }
    }

    // MARK: Navigation

    /// `/config` and gear buttons open Settings as a sheet.
    var showSettings: Bool {
        get {
            if case .settings = sheet { return true }
            return false
        }
        set {
            if newValue { sheet = .settings }
            else if case .settings = sheet { sheet = nil }
        }
    }

    /// `/export` shares the session as Markdown.
    var shareItem: ShareItem? {
        get {
            if case .share(let text) = sheet { return ShareItem(text: text) }
            return nil
        }
        set { sheet = newValue.map { .share($0.text) } }
    }

    /// Shows a sheet once a menu that asked for it has finished closing; presenting while it closes can fail.
    func present(_ next: AppSheet) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            self?.sheet = next
        }
    }

    /// The terminal or the preview, once a menu that asked for it has closed.
    func presentCover(_ next: AppCover) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self?.sheet = nil
            self?.cover = next
        }
    }

    func presentPhotos() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            self?.showPhotoPicker = true
        }
    }

    /// The menu slides in from the left with the latest chats in it.
    func openMenu() {
        Keyboard.hide()
        refreshRecents()
        withAnimation(.snappy(duration: 0.28)) { menuOpen = true }
    }

    /// The menu button and ⌘0: the sidebar on a wide screen, the sliding menu on a phone.
    func toggleMenu() {
        if wideLayout {
            withAnimation(.snappy(duration: 0.25)) { sidebarCollapsed.toggle() }
        } else if menuOpen {
            closeMenu()
        } else {
            openMenu()
        }
    }

    func closeMenu() {
        guard menuOpen else { return }
        withAnimation(.snappy(duration: 0.24)) { menuOpen = false }
    }

    // MARK: Appearance

    /// Light, Dark, or whatever iOS is in. A theme saved by an older version counts as following iOS.
    var appearanceID: String {
        let saved = settings.themeID
        return saved == Theme.paper.id || saved == Theme.dusk.id ? saved : Self.autoAppearance
    }

    func setAppearance(_ id: String) {
        update { $0.themeID = id }
        applyAppearance()
    }

    /// Light and Dark pin the app's windows, sheets included; the automatic appearance hands them back to iOS.
    func applyAppearance() {
        let style: UIUserInterfaceStyle
        switch appearanceID {
        case Theme.paper.id: style = .light
        case Theme.dusk.id: style = .dark
        default: style = .unspecified
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    // MARK: Derived state

    var theme: Theme {
        switch appearanceID {
        case Theme.paper.id: return .paper
        case Theme.dusk.id: return .dusk
        default: return systemDark ? .dusk : .paper
        }
    }

    var palette: Palette { Palette(theme: theme, fontSize: settings.fontSize, textScale: settings.textSizeMultiplier ?? 1, contentSizeCategory: contentSizeCategory) }

    var activeProfile: Profile? {
        profiles.first { $0.id == settings.activeProfileID } ?? profiles.first
    }

    var activeModel: String? {
        if let model = settings.activeModel, !model.isEmpty { return model }
        return activeProfile?.preferredModel
    }

    var activeHost: SSHHost? {
        hosts.first { $0.id == settings.activeHostID }
    }

    var effort: Effort? { settings.effort }

    var contextLimit: Int { activeProfile?.contextLimit ?? Profile.defaultContextWindow }

    var contextFraction: Double { min(1, Double(lastInputTokens) / Double(max(contextLimit, 1))) }

    var contextSummary: String { "\(Self.tokens(lastInputTokens)) / \(Self.tokens(contextLimit))" }

    /// `claude-sonnet-5` for `anthropic/claude-sonnet-5`.
    var activeModelShortName: String {
        guard let model = activeModel else { return activeProfile == nil ? "No gateway" : "No model" }
        return model.split(separator: "/").last.map { String($0) } ?? model
    }

    /// The home screen shows until the session has a prompt, an answer or a command in it.
    var showsHome: Bool {
        let content: Set<TranscriptItem.Kind> = [.user, .assistant, .tool, .thinking]
        return !session.transcript.contains { content.contains($0.kind) }
    }

    /// The latest note or error, shown on an empty chat.
    var homeStatus: TranscriptItem? {
        session.transcript.last { $0.kind == .info || $0.kind == .error }
    }

    var environmentName: String { activeHost?.name ?? "This iPhone" }

    var folderName: String {
        guard let host = activeHost else { return "Workspace" }
        guard let directory = host.workingDirectory, !directory.isEmpty else { return "No folder" }
        return directory.split(separator: "/").last.map { String($0) } ?? directory
    }

    /// The environment and folder: `This iPhone`, `web1`, `web1 · app`.
    var placeName: String {
        guard let host = activeHost else { return "This iPhone" }
        guard let directory = host.workingDirectory, !directory.isEmpty else { return host.name }
        return host.name + " · " + folderName
    }

    var contextPercent: Int { Self.percent(lastInputTokens, of: contextLimit) }

    var suggestions: [SlashCommand] {
        setup == nil && pendingApproval == nil ? Commands.suggestions(for: input) : []
    }

    var inputIsSecret: Bool { setup?.isSecret ?? false }

    var placeholder: String {
        if let setup { return setup.placeholder }
        if pendingApproval != nil {
            return "Or tell the agent what to do"
        }
        if isRunning { return "Queue a follow-up" }
        return showsHome ? "How can I help you today?" : "Reply…"
    }

    func update(_ change: (inout AppSettings) -> Void) {
        change(&settings)
        storage.saveSettings(settings)
    }

    // MARK: Transcript

    @discardableResult
    func append(_ kind: TranscriptItem.Kind, _ text: String, title: String? = nil,
                status: TranscriptItem.Status? = nil) -> UUID {
        let item = TranscriptItem(kind: kind, text: text, title: title, status: status)
        session.transcript.append(item)
        return item.id
    }

    func info(_ text: String) { append(.info, text) }
    func fail(_ text: String) { append(.error, text) }

    func mutateItem(_ id: UUID?, _ change: (inout TranscriptItem) -> Void) {
        guard let id, let index = session.transcript.lastIndex(where: { $0.id == id }) else { return }
        change(&session.transcript[index])
    }

    func appendOutput(_ id: UUID?, _ chunk: String) {
        mutateItem(id) { item in
            item.text += chunk
            // Only the tail is shown; keep the stored text bounded for long-running commands.
            if item.text.utf8.count > 48_000 { item.text = String(item.text.suffix(16_000)) }
        }
    }

    // MARK: Input

    func submit() {
        let raw = input
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        input = ""
        historyIndex = nil
        scrollTick += 1

        if let step = setup {
            advanceSetup(step, trimmed)
            return
        }
        if pendingApproval != nil {
            switch trimmed.lowercased() {
            case "y", "yes": resolveApproval(.allow)
            case "a", "always": allowAlways()
            case "n", "no": resolveApproval(.deny)
            case "": break
            default:
                // Anything else declines the call and tells the model what to do instead.
                append(.user, trimmed)
                resolveApproval(.redirect(trimmed))
            }
            return
        }

        let parsed = Commands.parse(raw)
        if parsed != .empty, promptHistory.last != trimmed { promptHistory.append(trimmed) }
        switch parsed {
        case .empty:
            if !attachments.isEmpty { send("") }
        case .prompt(let text): send(text)
        case .shell(let command):
            // vim, htop, less and the like need a real terminal: they run there instead.
            if ShellCommand.needsTTY(command), activeHost != nil {
                openTerminal(running: command)
                return
            }
            append(.user, trimmed)
            runShell(command)
        case .command(let name, let args):
            append(.user, trimmed)
            runCommand(name, args)
        }
    }

    func historyUp() {
        guard !promptHistory.isEmpty else { return }
        let index = max((historyIndex ?? promptHistory.count) - 1, 0)
        historyIndex = index
        input = promptHistory[index]
    }

    func historyDown() {
        guard let current = historyIndex else { return }
        if current + 1 < promptHistory.count {
            historyIndex = current + 1
            input = promptHistory[current + 1]
        } else {
            historyIndex = nil
            input = ""
        }
    }

    func completeSuggestion() {
        if let first = suggestions.first { input = "/\(first.name) " }
    }

    func escape() {
        if setup != nil {
            setup = nil
            info("setup cancelled")
        }
        input = ""
        historyIndex = nil
    }
}
