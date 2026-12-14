import SwiftUI
import TermCore

// MARK: New chat

/// A new chat: the mark, a greeting, where the agent works, and three first prompts.
/// Before any gateway exists it shows the setup step instead.
struct EmptyChatView: View {
    @Environment(AppModel.self) var model

    var body: some View {
        let palette = model.palette
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    if model.profiles.isEmpty {
                        setup(palette)
                    } else {
                        welcome(palette)
                    }
                    if let status = model.homeStatus {
                        Text(status.text)
                            .font(palette.small)
                            .foregroundStyle(status.kind == .error ? palette.error : palette.dim)
                            .multilineTextAlignment(.center)
                            .lineLimit(5)
                            .padding(.top, 16)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { Keyboard.hide() }
    }

    private func setup(_ palette: Palette) -> some View {
        VStack(spacing: 14) {
            Spark(color: palette.accent, size: 40)
            Text("Connect a model to start")
                .font(palette.greeting)
                .foregroundStyle(palette.text)
                .multilineTextAlignment(.center)
            Text("Add a gateway: a base URL and an API key. Anthropic, OpenAI, OpenRouter and any OpenAI-compatible server work.")
                .font(palette.small)
                .foregroundStyle(palette.dim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                model.showSettings = true
            } label: {
                Text("Add a gateway")
                    .font(palette.bold)
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 46)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            Text("TermAI \(AppInfo.version)")
                .font(.caption2)
                .foregroundStyle(palette.faint)
        }
        .frame(maxWidth: 420)
    }

    private func welcome(_ palette: Palette) -> some View {
        VStack(spacing: 16) {
            Spark(color: palette.accent, size: 40)
            Text(Self.greeting())
                .font(palette.greeting)
                .foregroundStyle(palette.text)
                .multilineTextAlignment(.center)
            place(palette)
        }
    }

    /// Morning, afternoon, evening or night, by the clock.
    static func greeting(at date: Date = Date()) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        case 18..<23: return "Good evening"
        default: return "Working late?"
        }
    }

    /// Where the agent works. Tapping it switches environment or folder.
    private func place(_ palette: Palette) -> some View {
        VStack(spacing: 8) {
            Menu {
                EnvironmentMenuContent()
                if model.activeHost != nil {
                    Divider()
                    FolderMenuContent()
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.placeAvailable ? palette.success : palette.faint)
                        .frame(width: 6, height: 6)
                    Text(model.placeName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .font(palette.small)
                .foregroundStyle(palette.dim)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(palette.surface, in: Capsule())
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("In \(model.placeName)")
            .accessibilityHint("Switches environment and folder")
            if let status = model.homeGitStatus {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(status.branch).lineLimit(1)
                    Text("·")
                    Text("\(status.badges.count) uncommitted")
                        .foregroundStyle(palette.warning)
                }
                .font(palette.small)
                .foregroundStyle(palette.faint)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// First prompts as chips over the composer of a new chat; one tap sends it.
struct StarterChips: View {
    @Environment(AppModel.self) var model
    let palette: Palette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(model.starters.enumerated()), id: \.element) { index, title in
                    Button {
                        model.input = title
                        model.submit()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: Self.symbols[index % Self.symbols.count])
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.accent)
                            Text(title)
                                .font(palette.small)
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 38)
                        .background(palette.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.text.opacity(palette.theme.isDark ? 0.10 : 0.09), lineWidth: 0.5))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressScale())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    static let symbols = ["lightbulb", "checklist", "hammer"]
}

/// A press that gives way a little.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

extension AppModel {
    /// The place in one word pair: `iphone:~`, `web1:~`, `web1:~/app`.
    var promptPlace: String {
        guard let host = activeHost else { return "iphone:~" }
        guard let directory = host.workingDirectory, !directory.isEmpty else { return host.name + ":~" }
        return host.name + ":" + directory
    }

    var placeDetail: String {
        guard let host = activeHost else { return "On-device workspace. Files stay on this iPhone" }
        if let directory = host.workingDirectory, !directory.isEmpty {
            return host.address + " · file tools work in " + folderName
        }
        return host.address + " · no folder open, commands start in ~"
    }

    /// Three first prompts that fit the place.
    var starters: [String] {
        guard let host = activeHost else {
            return ["Write a script that renames photos by date", "Draft a README for a new project",
                    "Explain what a shell command does"]
        }
        if let directory = host.workingDirectory, !directory.isEmpty {
            if isDemoMode { return ["Find why /health returns 500", "Review my uncommitted changes", "Write tests for config.py"] }
            return ["Explain how this project is laid out", "Review my uncommitted changes", "Find and fix failing tests"]
        }
        return ["How much disk and memory is free?", "Are any services failing?", "Show recent errors in the system log"]
    }
}

// MARK: Menus shared by the header, the new chat and Files

struct EnvironmentMenuContent: View {
    @Environment(AppModel.self) var model

    var body: some View {
        Section("Local") {
            Button {
                model.selectHost(nil)
            } label: {
                if model.activeHost == nil {
                    Label("This iPhone", systemImage: "checkmark")
                } else {
                    Label("This iPhone", systemImage: "iphone")
                }
            }
        }
        Section("SSH") {
            ForEach(model.hosts) { host in
                Button {
                    model.selectHost(host.id)
                } label: {
                    if host.id == model.activeHost?.id {
                        Label(host.name, systemImage: "checkmark")
                    } else {
                        Label(host.name, systemImage: "server.rack")
                    }
                }
            }
        }
        Button {
            model.present(.host(SSHHost(name: "", host: "", username: "")))
        } label: {
            Label("New environment", systemImage: "plus")
        }
    }
}

struct FolderMenuContent: View {
    @Environment(AppModel.self) var model

    var body: some View {
        if let host = model.activeHost {
            let recents = host.recentDirectories ?? []
            if !recents.isEmpty {
                Section("Recent") {
                    ForEach(recents, id: \.self) { path in
                        Button {
                            model.openFolder(path)
                        } label: {
                            if path == host.workingDirectory {
                                Label(path, systemImage: "checkmark")
                            } else {
                                Text(path)
                            }
                        }
                    }
                }
            }
            Button {
                model.present(.folder)
            } label: {
                Label("Open folder…", systemImage: "folder.badge.plus")
            }
            if host.workingDirectory != nil {
                Button {
                    model.closeFolder()
                } label: {
                    Label("Close folder", systemImage: "xmark")
                }
            }
        } else {
            Section("This iPhone") {
                Label("On-device workspace", systemImage: "checkmark")
            }
            Text("Folders on a server open in an SSH environment")
        }
    }
}

// MARK: Chats

/// Every saved chat, newest first: search, open one, swipe to delete.
struct ChatsView: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss
    @State var query = ""

    @State var results: [SessionSummary] = []
    @State var pageSize = 60
    @State var hasMore = false
    @State var searching = false

    private var sessions: [SessionSummary] {
        results.filter { model.pendingDeletedChats[$0.id] == nil }
    }

    var body: some View {
        NavigationStack {
            ThemedList {
                ForEach(sessions) { summary in
                    Button {
                        model.openSession(summary.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                // Plain colours: the hierarchical styles take the button's tint inside a List.
                                Text(summary.title)
                                    .font(model.palette.font)
                                    .foregroundStyle(model.palette.text)
                                    .lineLimit(3)
                                Text(summary.updatedAt.formatted(.relative(presentation: .named)))
                                    .font(model.palette.small)
                                    .foregroundStyle(model.palette.dim)
                            }
                            Spacer(minLength: 8)
                            if summary.id == model.session.id {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                }
                .onDelete { offsets in
                    let ids: [UUID] = offsets.map { sessions[$0].id }
                    ids.forEach { model.deleteChat($0) }
                }
                if hasMore {
                    Button("Show more") { pageSize += 60 }
                        .font(model.palette.font)
                        .disabled(searching)
                }
                if searching { ProgressView("Searching chats…") }
            }
            .safeAreaInset(edge: .bottom) { ChatDeletionBanner() }
            .overlay {
                if sessions.isEmpty && !searching {
                    ContentUnavailableView(query.isEmpty ? "No chats yet" : "No chats match",
                                           systemImage: "bubble.left.and.bubble.right")
                }
            }
            .searchable(text: $query, prompt: "Search titles and messages")
            .onChange(of: query) { _, _ in pageSize = 60 }
            .task(id: "\(query)|\(pageSize)|\(model.chatsRevision)") { await search() }
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { model.sheet = .settings } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        model.newChat()
                        dismiss()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New chat")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @MainActor
    private func search() async {
        searching = true
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = pageSize + 1
        let directory = model.storage.directory
        let excluded = Set(model.pendingDeletedChats.keys)
        if model.isDemoMode {
            results = model.recentSessions.filter { text.isEmpty || $0.title.localizedCaseInsensitiveContains(text) }
            hasMore = false
            searching = false
            return
        }
        // Debounce typing; a separate Storage avoids sharing JSONEncoder/Decoder across actors.
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
        let worker = Task.detached(priority: .userInitiated) { () -> ([SessionSummary], [String]) in
            let reader = Storage(directory: directory)
            let found = reader.sessionSummaries(query: text, limit: limit, excluding: excluded,
                                               isCancelled: { Task.isCancelled })
            return (found, reader.takeLoadWarnings())
        }
        let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        results = Array(result.0.prefix(pageSize))
        hasMore = result.0.count > pageSize
        searching = false
        for warning in result.1 { model.fail(warning) }
    }

}

/// Kept outside the sheet too, so dismissing Chats does not lose the Undo action.
struct ChatDeletionBanner: View {
    @Environment(AppModel.self) var model

    var body: some View {
        if !model.pendingDeletedChats.isEmpty {
            HStack(spacing: 12) {
                Text(model.pendingDeletedChats.count == 1 ? "Chat deleted" : "Chats deleted")
                    .foregroundStyle(model.palette.text)
                Text("·").foregroundStyle(model.palette.dim)
                Button("Undo") { model.undoDeletion() }
                    .foregroundStyle(model.palette.accent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .font(model.palette.font)
            .padding(.horizontal, 16)
            .liquidGlass(in: Capsule())
            .padding(8)
            .accessibilityElement(children: .contain)
        }
    }
}

/// "Open folder…": a folder on the SSH environment for the file tools and commands.
struct FolderSheet: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss
    @State var path = ""

    private var canOpen: Bool {
        model.activeHost != nil && !path.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    TextField("~/app or /srv/app", text: $path)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(submit)
                } header: {
                    Text(model.activeHost.map { "Folder on \($0.name)" } ?? "Folder")
                } footer: {
                    Text(model.activeHost == nil
                         ? "Pick an SSH environment first."
                         : "File tools work there and commands start in it. Its AGENTS.md or CLAUDE.md is read.")
                }
                if let recents = model.activeHost?.recentDirectories, !recents.isEmpty {
                    Section("Recent") {
                        ForEach(recents, id: \.self) { recent in
                            Button {
                                path = recent
                                submit()
                            } label: {
                                Label(recent, systemImage: "folder")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Open folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open", action: submit).disabled(!canOpen)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() {
        guard canOpen else { return }
        model.openFolder(path)
        dismiss()
    }
}
