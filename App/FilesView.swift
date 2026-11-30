import Foundation
import SwiftUI
import TermCore

/// A browser rooted at the selected project/workspace. The on-device boundary is enforced in core.
struct FilesScreen: View {
    @Environment(AppModel.self) var model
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

    var body: some View {
        let palette = model.palette
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    breadcrumbs
                    if !model.browserHasFolder {
                        status("No folder open", symbol: "folder", detail: "Open a project folder on this environment.")
                        Button("Open folder…") { model.sheet = .folder }
                            .glassButton(prominent: true)
                    } else if loading {
                        ProgressView("Loading files…").frame(maxWidth: .infinity)
                    } else if let error {
                        status("Could not open folder", symbol: "exclamationmark.triangle", detail: error)
                        Button("Retry") { Task { await load(directory) } }.glassButton()
                    } else if entries.isEmpty {
                        status("Empty folder", symbol: "folder", detail: "Pull down to refresh.")
                    } else {
                        fileList
                    }
                    if let path = selectedPath {
                        FilePreviewCard(path: path, text: previewText, message: previewMessage,
                                        loading: previewLoading, palette: palette,
                            ask: { if let text = previewText { model.askAboutFile(path: path, text: text) } },
                            terminal: { model.openFileInTerminal(path: path, context: context) })
                    }
                }
                .padding(16)
            }
            .refreshable { await load(directory) }
            .background(Backdrop(palette: palette))
            .navigationTitle("Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 2) {
                        Text("Files").font(palette.title)
                        Menu { EnvironmentMenuContent(); if model.activeHost != nil { FolderMenuContent() } } label: {
                            Text(model.placeName).font(palette.small).foregroundStyle(palette.dim)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.sheet = .changes } label: { Image(systemName: "doc.text.magnifyingglass") }
                        .accessibilityLabel("Review changes")
                }
            }
        }
        .task(id: model.browserKey) { await load("") }
    }

    var breadcrumbs: some View {
        let palette = model.palette
        return VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { Task { await load(parentDirectory) } } label: { Image(systemName: "arrow.up") }
                        .disabled(directory.isEmpty).accessibilityLabel("Up one folder")
                    Button(model.activeHost == nil ? "This iPhone" : model.folderName) { Task { await load("") } }
                    ForEach(Array(directory.split(separator: "/").enumerated()), id: \.offset) { item in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(palette.faint)
                        Button(String(item.element)) {
                            let path = directory.split(separator: "/").prefix(item.offset + 1).joined(separator: "/")
                            Task { await load(path) }
                        }
                    }
                }
                .font(palette.small)
            }
            if let git {
                Label("\(git.branch) · \(git.badges.count) changed", systemImage: "arrow.triangle.branch")
                    .font(palette.small).foregroundStyle(palette.dim)
            }
        }
    }

    var parentDirectory: String { directory.split(separator: "/").dropLast().joined(separator: "/") }
    func path(for entry: FileEntry) -> String { directory.isEmpty ? entry.name : directory + "/" + entry.name }

    var fileList: some View {
        let palette = model.palette
        return LazyVStack(spacing: 0) {
            ForEach(entries) { entry in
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
                if entry.id != entries.last?.id { Divider().overlay(palette.faint.opacity(0.15)) }
            }
        }
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16))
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
        loading = true; error = nil; entries = []; git = nil; context = nil
        selectedPath = nil; previewText = nil; previewMessage = nil; previewLoading = false
        if model.isDemoMode {
            directory = ""
            entries = AppModel.demoFileEntries
            git = GitFileStatus(branch: "main", badges: ["/home/deploy/app/config.py": "M", "/home/deploy/app/.env": "M"])
            selectedPath = "config.py"; previewText = AppModel.demoConfig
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
                .foregroundStyle(entry.isDirectory ? palette.accent : palette.dim)
            Text(entry.name).font(palette.mono).foregroundStyle(palette.text).lineLimit(1)
            Spacer(minLength: 4)
            if let badge { Text(badge).font(palette.monoSmall).foregroundStyle(palette.accent) }
            if !entry.isDirectory, let size = entry.size {
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .font(palette.small).foregroundStyle(palette.faint)
            }
        }
        .padding(12)
        .background(selected ? palette.accent.opacity(0.10) : .clear)
        .contentShape(Rectangle())
    }
}

struct FilePreviewCard: View {
    var path: String
    var text: String?
    var message: String?
    var loading: Bool
    var palette: Palette
    var ask: () -> Void
    var terminal: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label((path as NSString).lastPathComponent, systemImage: "doc.text")
                .font(palette.bold).foregroundStyle(palette.text)
            if loading { ProgressView() }
            else if let text { NumberedFileText(text: text, palette: palette) }
            else { Text(message ?? "No preview").font(palette.small).foregroundStyle(palette.dim) }
            ViewThatFits(in: .horizontal) {
                HStack { askButton; terminalButton }
                VStack(alignment: .leading) { askButton; terminalButton }
            }
        }
        .padding(14).background(palette.code, in: RoundedRectangle(cornerRadius: 16))
    }
    var askButton: some View {
        Button(action: ask) { Label("Ask about this file", systemImage: "sparkle") }
            .font(palette.small).glassButton().disabled(text == nil)
    }
    var terminalButton: some View {
        Button(action: terminal) { Label("Open in Terminal", systemImage: "terminal") }
            .font(palette.small).glassButton()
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
            .frame(height: 280)
            if total > Self.maxLines {
                Text("Showing the first \(Self.maxLines) of \(total) lines.")
                    .font(palette.small).foregroundStyle(palette.dim)
            }
        }
    }
}
