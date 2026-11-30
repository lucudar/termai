import Foundation
import SwiftUI
import TermCore

struct ReviewedFile: Identifiable {
    var change: FileChange
    var diff: FileDiff?
    var id: UUID { change.id }
}

struct ChangesScreen: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss
    @State var confirmation: ChangeConfirmation?
    @State var commitMessage = ""
    @State var commitEnvironment: ChangeEnvironment?
    @State var branch: String?

    enum ChangeConfirmation: String, Identifiable {
        case last, all, commit
        var id: String { rawValue }
    }

    var body: some View {
        let palette = model.palette
        let files: [ReviewedFile] = model.changedFiles.map { ReviewedFile(change: $0, diff: $0.diff) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if files.isEmpty {
                        Text("No file changes in this chat yet.")
                            .font(palette.font).foregroundStyle(palette.dim).padding(.horizontal, 20)
                    }
                    ForEach(files) { file in
                        FileChangeCard(change: file.change, diff: file.diff, palette: palette)
                    }
                    if commitEnvironment != nil, !files.isEmpty { commitEditor(palette: palette) }
                    if let output = model.changesOutput {
                        Text(output).font(palette.monoSmall).foregroundStyle(palette.text)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(palette.code, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if model.changesBusy { ProgressView("Working…").frame(maxWidth: .infinity) }
                }
                .padding(.vertical, 16)
            }
            .background(Backdrop(palette: palette))
            .navigationTitle("Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() }.disabled(model.changesBusy) }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 2) {
                        Text("Changes").font(palette.title).foregroundStyle(palette.text)
                        summary(files, palette: palette)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Undo last turn", role: .destructive) { confirmation = .last }
                        Button("Undo all changes", role: .destructive) { confirmation = .all }
                    } label: { Image(systemName: "arrow.uturn.backward") }
                    .accessibilityLabel("Undo changes")
                    .disabled(model.fileChanges.isEmpty || model.isRunning || model.changesBusy)
                }
            }
            .confirmationDialog(confirmationTitle, isPresented: confirmationBinding, titleVisibility: .visible) {
                confirmationButtons
            } message: { Text(confirmationMessage) }
        }
        .interactiveDismissDisabled(model.changesBusy)
        .onAppear { if commitMessage.isEmpty { commitMessage = "Fix: " + model.session.title } }
        .task(id: model.browserKey + "|" + String(model.changedFiles.count)) { await checkRepository() }
    }

    var confirmationBinding: Binding<Bool> {
        Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } })
    }
    var confirmationTitle: String {
        switch confirmation {
        case .last: return "Undo last turn?"
        case .all: return "Undo all file changes?"
        case .commit: return "Commit & push?"
        case nil: return "Confirm"
        }
    }
    var confirmationMessage: String {
        switch confirmation {
        case .last, .all:
            return "Restore captured originals and delete files created by the agent. Undo skips files without a text snapshot and stops at files changed outside this chat. Completed reversions are kept even if a later file fails."
        case .commit:
            return "Stage the tracked files in this project, commit with this message, then push to its configured remote. This includes any other edits to these same files and may run Git hooks. A failed push can still leave a local commit."
        case nil: return ""
        }
    }
    @ViewBuilder var confirmationButtons: some View {
        switch confirmation {
        case .last:
            Button("Undo last turn", role: .destructive) { Task { await model.undoChanges(all: false) } }
        case .all:
            Button("Undo all", role: .destructive) { Task { await model.undoChanges(all: true) } }
        case .commit:
            Button("Commit & push") {
                guard let environment = commitEnvironment else { return }
                let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
                Task { await model.commitChanges(message: message, environment: environment) }
            }
        case nil: EmptyView()
        }
        Button("Cancel", role: .cancel) { confirmation = nil }
    }

    func summary(_ files: [ReviewedFile], palette: Palette) -> some View {
        let additions: Int = files.reduce(0) { $0 + ($1.diff?.additions ?? 0) }
        let deletions: Int = files.reduce(0) { $0 + ($1.diff?.deletions ?? 0) }
        return HStack(spacing: 5) {
            Text("+\(additions)").foregroundStyle(palette.success)
            Text("−\(deletions)").foregroundStyle(palette.error)
            Text("· \(files.count) files").foregroundStyle(palette.faint)
        }
        .font(palette.monoSmall)
    }

    func commitEditor(palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Commit message", text: $commitMessage, axis: .vertical)
                .lineLimit(1...6).font(palette.font).foregroundStyle(palette.text)
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Rectangle().fill(palette.faint.opacity(0.25)).frame(height: 0.5) }
            Button { confirmation = .commit } label: {
                Text(branch.map { "Commit & push to " + $0 } ?? "Commit & push")
                    .frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true).tint(palette.accent)
            .disabled(commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isRunning || model.changesBusy)
        }
        .padding(.horizontal, 20).padding(.top, 12)
    }

    @MainActor
    func checkRepository() async {
        commitEnvironment = nil; branch = nil
        if model.isDemoMode {
            commitEnvironment = model.fileChanges.first?.environment; branch = "main"; return
        }
        guard model.activeHost != nil, model.browserHasFolder else { return }
        let key = model.browserKey
        do {
            let context = try await model.browserContext()
            guard let remote = context.files.remote else { return }
            let status = try await GitFileStatus.read(shell: remote.shell, directory: context.environment.directory)
            guard key == model.browserKey, !Task.isCancelled, status != nil,
                  model.changedFiles.contains(where: { $0.environment == context.environment }) else { return }
            commitEnvironment = context.environment; branch = status?.branch
        } catch { /* Not connected or not a repo: no Git controls. */ }
    }
}

struct FileChangeCard: View {
    var change: FileChange
    var diff: FileDiff?
    var palette: Palette
    @State var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 8) {
                    Text((change.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                        .accessibilityLabel(change.path)
                    Spacer(minLength: 4)
                    if let diff {
                        Text("+\(diff.additions)").foregroundStyle(palette.success)
                        Text("−\(diff.deletions)").foregroundStyle(palette.error)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .font(palette.monoSmall).foregroundStyle(palette.text)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20).padding(.vertical, 10)
            if expanded {
                if let diff { UnifiedDiffView(text: diff.unified, palette: palette) }
                else { Text("Preview unavailable")
                    .font(palette.small).foregroundStyle(palette.dim) }
            }
        }

    }
}

struct UnifiedDiffView: View {
    var text: String
    var palette: Palette
    @State private var visibleWidth: CGFloat = 0

    var body: some View {
        let allLines = text.components(separatedBy: "\n").filter { !isFileHeader($0) }
        let lines = Array(allLines.prefix(600))
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(lines.indices, id: \.self) { index in
                        let line = lines[index]
                        Text(line.isEmpty ? " " : line)
                            .foregroundStyle(color(line))
                            .padding(.horizontal, 20)
                            // Row tints reach the screen edge even when every line is short.
                            .frame(minWidth: visibleWidth, maxWidth: .infinity, alignment: .leading)
                            .background(background(line))
                    }
                }
                .font(palette.monoSmall).textSelection(.enabled)
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.onAppear { visibleWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, width in visibleWidth = width }
                }
            }
            if allLines.count > 600 {
                Text("Preview limited to 600 lines; counts include the whole diff.")
                    .font(palette.small).foregroundStyle(palette.dim)
            }
        }
    }

    func isFileHeader(_ line: String) -> Bool {
        line.hasPrefix("--- a/") || line.hasPrefix("+++ b/") || line == "--- /dev/null" || line == "+++ /dev/null"
    }

    func color(_ line: String) -> Color {
        if isFileHeader(line) { return palette.faint }
        if line.hasPrefix("+") { return palette.success }
        if line.hasPrefix("-") { return palette.error }
        if line.hasPrefix("@@") { return palette.accent.opacity(0.65) }
        return palette.dim
    }

    func background(_ line: String) -> Color {
        if isFileHeader(line) { return .clear }
        if line.hasPrefix("+") { return palette.success.opacity(0.10) }
        if line.hasPrefix("-") { return palette.error.opacity(0.10) }
        return .clear
    }
}
