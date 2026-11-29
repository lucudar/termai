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
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 24)
            if model.profiles.isEmpty {
                setup(palette)
            } else {
                place(palette)
                    .padding(.bottom, 18)
                starters(palette)
                if !recents.isEmpty {
                    recentList(palette)
                        .padding(.top, 22)
                }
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
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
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
            }
            .glassButton(prominent: true)
            .tint(palette.accent)
            Text("TermAI \(AppInfo.version)")
                .font(.caption2)
                .foregroundStyle(palette.faint)
        }
    }

    /// `web1:~/app` and a block cursor, then the address and what the folder means.
    private func place(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 3) {
                Text(model.promptPlace)
                    .font(palette.prompt)
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(palette.accent)
                    .frame(width: 13, height: 27)
                    .accessibilityHidden(true)
            }
            Text(model.placeDetail)
                .font(palette.small)
                .foregroundStyle(palette.faint)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private func starters(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: palette.monospaced ? 2 : 8) {
            ForEach(model.starters, id: \.self) { starter in
                Button {
                    model.input = starter
                    model.submit()
                } label: {
                    if palette.monospaced {
                        HStack(spacing: 8) {
                            Text("❯").foregroundStyle(palette.accent)
                            Text(starter.lowercased()).foregroundStyle(palette.text)
                        }
                        .font(palette.small)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    } else {
                        Text(starter)
                            .font(palette.small)
                            .foregroundStyle(palette.text)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(palette.surface, in: Capsule())
                            .contentShape(Capsule())
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func recentList(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent")
                .font(palette.small.weight(.semibold))
                .foregroundStyle(palette.faint)
                .padding(.bottom, 4)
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
                    .padding(.vertical, 9)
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

    private var sessions: [SessionSummary] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return model.recentSessions }
        return model.recentSessions.filter { $0.title.localizedCaseInsensitiveContains(text) }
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
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                Text(summary.updatedAt.formatted(.relative(presentation: .named)))
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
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
                    let ids = offsets.map { sessions[$0].id }
                    ids.forEach { model.deleteSession($0) }
                }
            }
            .overlay {
                if sessions.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "No chats yet" : "No chats match",
                                           systemImage: "bubble.left.and.bubble.right")
                }
            }
            .searchable(text: $query, prompt: "Search chats")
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
