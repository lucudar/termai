import SwiftUI
import TermCore

// MARK: New chat

/// A new chat, anchored over the composer: where the agent will work, set like a prompt, three things
/// worth asking there, and the latest chats. Before any gateway exists it shows the setup step instead.
struct EmptyChatView: View {
    @Environment(AppModel.self) var model

    private var recents: [SessionSummary] {
        Array(model.recentSessions.filter { $0.id != model.session.id }.prefix(3))
    }

    var body: some View {
        let palette = model.palette
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if model.profiles.isEmpty {
                    setup(palette)
                } else {
                    place(palette).padding(.bottom, 18)
                    starters(palette)
                    recentList(palette).padding(.top, 16)
                }
                if let status = model.homeStatus {
                    Text(status.text)
                        .font(palette.small)
                        .foregroundStyle(status.kind == .error ? palette.error : palette.dim)
                        .lineLimit(5)
                        .padding(.top, 14)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 36)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())
        .onTapGesture { Keyboard.hide() }
    }

    private func setup(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect a model to start")
                .font(palette.title)
                .foregroundStyle(palette.text)
            Text("Add a gateway: a base URL and an API key. Anthropic, OpenAI, OpenRouter and any OpenAI-compatible server work.")
                .font(palette.small)
                .foregroundStyle(palette.dim)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                model.showSettings = true
            } label: {
                Text("Add a gateway")
                    .font(palette.bold)
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 6)
                    .frame(minHeight: 44)
            }
            .glassButton(prominent: true)
            .tint(palette.accent)
            Text("TermAI \(AppInfo.version)")
                .font(.caption2)
                .foregroundStyle(palette.faint)
        }
    }

    /// The environment and folder are separate runs so only the folder carries the accent.
    private func place(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            (Text(model.promptHost + ":").foregroundColor(palette.text)
             + Text(model.promptFolder).foregroundColor(palette.accent)
             + Text(" ❯").foregroundColor(palette.accent))
                .font(palette.prompt)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let status = model.homeGitStatus {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(status.branch).lineLimit(1)
                    Text("·")
                    Text("\(status.badges.count) uncommitted")
                        .foregroundStyle(palette.warning)
                }
                .font(palette.monoSmall)
                .foregroundStyle(palette.dim)
            } else {
                Text(model.placeDetail)
                    .font(palette.small)
                    .foregroundStyle(palette.dim)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func starters(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("START WITH").font(palette.small).foregroundStyle(palette.dim)
            ForEach(model.starters.indices, id: \.self) { index in
                starterCard(model.starters[index], index: index, palette: palette)
            }
        }
    }

    private func starterCard(_ title: String, index: Int, palette: Palette) -> some View {
        Button {
            model.input = title
            model.submit()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: starterIcon(index))
                    .font(.system(size: 16))
                    .foregroundStyle(palette.accent)
                    .frame(width: 36, height: 36)
                    .background(palette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(palette.small.weight(.medium)).foregroundStyle(palette.text)
                    Text(starterSubtitle(index)).font(palette.small).foregroundStyle(palette.dim)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func starterIcon(_ index: Int) -> String {
        switch index {
        case 0: return "magnifyingglass"
        case 1: return "plus.forwardslash.minus"
        default: return "checkmark"
        }
    }

    private func starterSubtitle(_ index: Int) -> String {
        if model.activeHost?.workingDirectory != nil {
            switch index {
            case 0: return model.isDemoMode ? "Reads the service log and the failing code" : "Explore the files and entry points"
            case 1: return "Review the diff before making a change"
            default: return "Add coverage and run the tests"
            }
        }
        return ["Start with a useful task", "Explore what is here", "Get a clear explanation"][min(index, 2)]
    }

    private func recentList(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent").foregroundStyle(palette.dim)
                Spacer()
                Button("All chats") { model.showChats() }
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .font(palette.small.weight(.semibold))
            ForEach(recents) { summary in
                Button {
                    model.openSession(summary.id)
                } label: {
                    HStack(spacing: 12) {
                        Text(summary.title)
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(summary.updatedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                            .foregroundStyle(palette.faint)
                            .monospacedDigit()
                    }
                    .font(palette.small)
                    .frame(minHeight: 44)
                    .overlay(alignment: .top) {
                        Rectangle().fill(palette.text.opacity(0.08)).frame(height: 0.5)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

extension AppModel {
    /// The place as a shell prompt: `iphone:~`, `web1:~`, `web1:~/app`.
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

// MARK: Menus shared by the header and the terminal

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
            List {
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
                    ids.forEach { model.deleteSession($0) }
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
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        model.newSession()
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
                Button("Undo") { model.undoChatDeletion() }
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
            Form {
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
