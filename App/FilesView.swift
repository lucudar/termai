import Foundation
import SwiftUI
import TermCore

/// A browser rooted at the selected project or workspace, opened from the menu as a sheet.
/// The on-device boundary is enforced in core.
struct FilesScreen: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss
    @State var directory = ""
    @State var entries: [FileEntry] = []
    @State var context: BrowserContext?
    @State var git: GitFileStatus?
    @State var loading = false
    @State var error: String?
    @State var selectedPath: String?
    @State var previewText: String?
    @State var previewMessage: String?
    @State var previewLoading = false
    @State var requestID = UUID()
    @State var filtering = false
    @State var nameFilter = ""

    var body: some View {
        let palette = model.palette
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    folderHeader
                    if filtering {
                        TextField("Filter names", text: $nameFilter)
                            .font(palette.font).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityLabel("Filter this folder by name")
                    }
                    listing
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .refreshable { await load(directory) }
            .background(Backdrop(palette: palette))
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !directory.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { Task { await load(parentDirectory) } } label: {
                            Label(parentName, systemImage: "chevron.left")
                        }
                        .accessibilityLabel("Up to " + parentName)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        filtering.toggle()
                        if !filtering { nameFilter = "" }
                    } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Filter names")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { changesPill }
            .navigationDestination(isPresented: Binding(
                get: { selectedPath != nil }, set: { if !$0 { selectedPath = nil } })) {
                    if let path = selectedPath {
                        FilePreviewCard(path: path, text: previewText, message: previewMessage,
                                        loading: previewLoading, palette: palette,
                            ask: { if let text = previewText { model.askAboutFile(path: path, text: text) } },
                            edit: { if let text = previewText { model.edit(path: path, text: text, context: context) } })
                    }
                }
        }
        .task(id: model.browserKey) { await load("") }
        .fullScreenCover(item: Binding(get: { model.editorDocument }, set: { model.editorDocument = $0 }),
                         onDismiss: {
            // What was saved shows in the preview underneath.
            if let path = selectedPath { Task { await preview(path) } }
        }) { document in
            FileEditorScreen(document: document)
                .environment(model)
                .tint(model.palette.accent)
        }
    }

    @ViewBuilder var listing: some View {
        if !model.browserHasFolder {
            status("No folder open", symbol: "folder", detail: "Open a project folder on this environment.")
            Button("Open folder…") { model.sheet = .folder }.glassButton(prominent: true)
        } else if loading {
            ProgressView("Loading files…").frame(maxWidth: .infinity)
        } else if let error {
            status("Could not open folder", symbol: "exclamationmark.triangle", detail: error)
            Button("Retry") { Task { await load(directory) } }.glassButton()
        } else if entries.isEmpty {
            status("Empty folder", symbol: "folder", detail: "Pull down to refresh.")
        } else if visibleEntries.isEmpty {
            Text("No matching files").font(model.palette.small).foregroundStyle(model.palette.dim)
        } else { fileList }
    }

    var currentFolderName: String {
        if !directory.isEmpty { return (directory as NSString).lastPathComponent }
        if model.isDemoMode { return "app" }
        return model.activeHost == nil ? model.workspace.lastPathComponent : model.folderName
    }
    var parentName: String {
        parentDirectory.isEmpty ? (model.isDemoMode ? "app" : (model.activeHost == nil ? model.workspace.lastPathComponent : model.folderName))
            : (parentDirectory as NSString).lastPathComponent
    }
    var location: String {
        if model.isDemoMode { return "web1:~/deploy/app" }
        let root = model.activeHost?.workingDirectory ?? model.workspace.path
        return (model.activeHost?.name ?? "This iPhone") + ":" + root + (directory.isEmpty ? "" : "/" + directory)
    }
    var visibleEntries: [FileEntry] {
        let filter = nameFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        return filter.isEmpty ? entries : entries.filter { $0.name.localizedCaseInsensitiveContains(filter) }
    }
    var folderHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(currentFolderName).font(model.palette.display).foregroundStyle(model.palette.text)
            Menu {
                EnvironmentMenuContent()
                if model.activeHost != nil { FolderMenuContent() }
            } label: {
                Label((git.map { $0.branch + " · " } ?? "") + location, systemImage: "arrow.triangle.branch")
                    .font(model.palette.small).foregroundStyle(model.palette.faint)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
            .accessibilityLabel("Environment and folder: " + location)
        }
        .padding(.bottom, 12)
    }
    @ViewBuilder var changesPill: some View {
        let count = model.changedFiles.count
        if count > 0 {
            Button { model.sheet = .changes } label: {
                Text("\(count) changed · Review").font(model.palette.small)
                    .foregroundStyle(model.palette.text).padding(.horizontal, 18).padding(.vertical, 12)
                    .background(model.palette.surface, in: Capsule())
            }
            .buttonStyle(.plain).padding(.vertical, 10)
        }
    }

    var parentDirectory: String { directory.split(separator: "/").dropLast().joined(separator: "/") }
    func path(for entry: FileEntry) -> String { directory.isEmpty ? entry.name : directory + "/" + entry.name }

    var fileList: some View {
        let palette = model.palette
        return LazyVStack(spacing: 0) {
            ForEach(visibleEntries) { entry in
                Button {
                    let path = path(for: entry)
                    Task {
                        if entry.isDirectory { await load(path) } else { await preview(path) }
                    }
                } label: {
                    FileBrowserRow(entry: entry, badge: badge(for: entry),
                                   selected: selectedPath == path(for: entry), palette: palette)
                }
                .buttonStyle(.plain)
                if entry.id != visibleEntries.last?.id { Divider().overlay(palette.faint.opacity(0.15)) }
            }
        }
    }

    func badge(for entry: FileEntry) -> String? {
        guard let root = context?.environment.directory else {
            return model.isDemoMode && ["config.py", ".env"].contains(entry.name) ? "M" : nil
        }
        return git?.badge(for: root + "/" + path(for: entry))
    }

    func status(_ title: String, symbol: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.largeTitle)
            Text(title).font(.headline)
            Text(detail).font(.subheadline).multilineTextAlignment(.center)
        }
        .foregroundStyle(model.palette.dim).frame(maxWidth: .infinity).padding(.vertical, 24)
    }

    @MainActor
    func load(_ path: String) async {
        let id = UUID()
        requestID = id
        let key = model.browserKey
        directory = path
        nameFilter = ""
        loading = true; error = nil; entries = []; git = nil; context = nil
        selectedPath = nil; previewText = nil; previewMessage = nil; previewLoading = false
        if model.isDemoMode {
            directory = ""
            entries = AppModel.demoFileEntries
            git = GitFileStatus(branch: "main", badges: ["/home/deploy/app/config.py": "M", "/home/deploy/app/.env": "M"])
            loading = false
            return
        }
        guard model.browserHasFolder else { loading = false; return }
        do {
            let place = try await model.browserContext()
            let listed = try await place.files.list(path)
            var status: GitFileStatus?
            if let remote = place.files.remote {
                let folder = path.isEmpty ? place.environment.directory : place.environment.directory + "/" + path
                status = try? await GitFileStatus.read(shell: remote.shell, directory: folder)
            }
            guard requestID == id, model.browserKey == key, !Task.isCancelled else { return }
            context = place; entries = listed; git = status; loading = false
        } catch {
            guard requestID == id, model.browserKey == key, !Task.isCancelled else { return }
            self.error = error.localizedDescription; loading = false
        }
    }

    @MainActor
    func preview(_ path: String) async {
        selectedPath = path; previewText = nil; previewMessage = nil; previewLoading = true
        let id = requestID
        if model.isDemoMode { previewText = path == "config.py" ? AppModel.demoConfig : "# Demo file\n"; previewLoading = false; return }
        guard let context else { previewLoading = false; return }
        do {
            let snapshot = try await context.files.snapshot(path, maxBytes: 200 * 1024)
            guard requestID == id, selectedPath == path, !Task.isCancelled else { return }
            previewText = snapshot.text
            if !snapshot.exists { previewMessage = "This file no longer exists. Pull to refresh." }
            else if snapshot.text == nil { previewMessage = "Preview unavailable: binary, non-UTF-8, unreadable, or larger than 200 KB." }
        } catch {
            guard requestID == id, selectedPath == path, !Task.isCancelled else { return }
            previewMessage = error.localizedDescription
        }
        previewLoading = false
    }
}

struct FileBrowserRow: View {
    var entry: FileEntry
    var badge: String?
    var selected: Bool
    var palette: Palette
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isDirectory ? "folder" : "doc")
                .foregroundStyle(palette.faint)
            Text(entry.name).font(palette.font).foregroundStyle(palette.text).lineLimit(1)
            Spacer(minLength: 4)
            if let badge {
                Circle().fill(badge.contains("?") ? palette.accent : palette.warning).frame(width: 5, height: 5)
                    .accessibilityLabel(badge.contains("?") ? "Untracked" : "Modified")
            }
        }
        .padding(.vertical, 15)
        .contentShape(Rectangle())
    }
}

/// A file with line numbers. Ask attaches it to the next message and goes back to the chat.
struct FilePreviewCard: View {
    var path: String
    var text: String?
    var message: String?
    var loading: Bool
    var palette: Palette
    var ask: () -> Void
    var edit: () -> Void = {}
    var body: some View {
        Group {
            if loading { ProgressView("Loading file…") }
            else if let text { NumberedFileText(text: text, palette: palette).padding(12) }
            else { Text(message ?? "No preview").font(palette.small).foregroundStyle(palette.dim).padding(20) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(action: edit) { Label("Edit", systemImage: "pencil") }
                    .disabled(text == nil)
                Button(action: ask) { Label("Ask about this file", systemImage: "sparkle") }
                    .disabled(text == nil)
            }
        }
    }
}

struct NumberedFileText: View {
    var text: String
    var palette: Palette
    static let maxLines = 4_000

    var body: some View {
        var lines = text.components(separatedBy: "\n")
        if lines.count > 1, lines.last == "" { lines.removeLast() }
        let total = lines.count
        let shown = Array(lines.prefix(Self.maxLines))
        let numbers = shown.indices.map { String($0 + 1) }.joined(separator: "\n")
        let code = shown.joined(separator: "\n")
        return VStack(alignment: .leading, spacing: 6) {
            // Two text columns instead of a row per line: long lines scroll sideways
            // instead of wrapping, and line numbers stay aligned with the code.
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 10) {
                    Text(numbers)
                        .foregroundStyle(palette.faint)
                        .multilineTextAlignment(.trailing)
                        .fixedSize()
                        .accessibilityHidden(true)
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code)
                            .foregroundStyle(palette.text)
                            .fixedSize()
                            .textSelection(.enabled)
                    }
                }
                .font(palette.monoSmall)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if total > Self.maxLines {
                Text("Showing the first \(Self.maxLines) of \(total) lines.")
                    .font(palette.small).foregroundStyle(palette.dim)
            }
        }
    }
}
