import PhotosUI
import SwiftUI
import TermCore
import UIKit

/// The chat: a new chat or the transcript, with the composer floating over it. The bar holds the menu
/// button, the chat with where it runs (a menu for the chat itself, the environment and the folder),
/// and a new chat.
struct ChatScreen: View {
    @Environment(AppModel.self) var model
    @FocusState var inputFocused: Bool
    @State var photoItems: [PhotosPickerItem] = []

    var body: some View {
        @Bindable var model = model
        let palette = model.palette
        let title = model.showsHome ? "" : model.session.title
        let canStartChat = !model.showsHome && !model.isRunning

        NavigationStack {
            Group {
                if model.showsHome {
                    EmptyChatView()
                } else {
                    TranscriptView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Backdrop(palette: palette))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Composer(inputFocused: $inputFocused)
            }
            // A message taken back to edit: the keyboard comes up with it.
            .onChange(of: model.focusComposerTick) { inputFocused = true }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            // A solid bar over the chat, so the messages scrolling under it never show through the title.
            .toolbarBackground(palette.background, for: .navigationBar)
            .toolbarBackground(model.showsHome ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        inputFocused = false
                        model.toggleMenu()
                    } label: {
                        Image(systemName: model.wideLayout ? "sidebar.left" : "line.3.horizontal")
                            .foregroundStyle(palette.text)
                    }
                    .accessibilityLabel("Menu")
                }
                // On a new chat the place sits under the greeting, so the bar keeps only its buttons.
                if !model.showsHome {
                    ToolbarItem(placement: .principal) {
                        PlaceHeader(title: title, palette: palette)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.newChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .foregroundStyle(canStartChat ? palette.text : palette.faint)
                    }
                    .disabled(!canStartChat)
                    .accessibilityLabel("New chat")
                }
            }
        }
        .task(id: model.homePlaceKey + (model.showsHome ? "|home" : "|chat")) {
            if model.showsHome { await model.refreshHomeMetadata() }
        }
        .photosPicker(isPresented: $model.showPhotoPicker, selection: $photoItems, maxSelectionCount: 4, matching: .images)
        .onChange(of: photoItems) {
            guard !photoItems.isEmpty else { return }
            model.addPhotos(photoItems)
            photoItems = []
        }
    }
}

/// The chat title over where it runs, `web1 · app`. Tapping it opens the chat's own actions (share, a new
/// topic, delete) and switches environment or folder.
private struct PlaceHeader: View {
    @Environment(AppModel.self) private var model
    let title: String
    let palette: Palette

    var body: some View {
        Menu {
            Section {
                Button {
                    model.present(.share(Markdown.export(model.session)))
                } label: {
                    Label("Share chat", systemImage: "square.and.arrow.up")
                }
                .disabled(model.session.isEmpty)
                Button {
                    model.newSession()
                } label: {
                    Text("New topic")
                    Text("The chat goes on, the context starts fresh")
                    Image(systemName: "square.split.1x2")
                }
                .disabled(model.session.messages.isEmpty || model.isRunning)
                Button(role: .destructive) {
                    model.deleteChat(model.session.id)
                } label: {
                    Label("Delete chat", systemImage: "trash")
                }
                .disabled(model.isRunning)
            }
            EnvironmentMenuContent()
            if model.activeHost != nil {
                Divider()
                FolderMenuContent()
            }
        } label: {
            VStack(spacing: 1) {
                if !title.isEmpty {
                    Text(title)
                        .font(palette.bold)
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    TimelineView(.periodic(from: .now, by: 10)) { _ in
                        Circle().fill(model.placeAvailable ? palette.success : palette.dim)
                    }
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(model.placeAvailable ? "Connected or available" : "Offline or unknown")
                    Text(model.placeName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .font(palette.small)
                .foregroundStyle(palette.faint)
            }
            .frame(minHeight: 44)
            .frame(maxWidth: 220)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel(title.isEmpty ? "In \(model.placeName)" : "\(title), in \(model.placeName)")
        .accessibilityHint("Chat actions, environment and folder")
    }
}

// MARK: Transcript

private struct TranscriptView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<UUID> = []
    @State private var collapsedLive: Set<UUID> = []

    var body: some View {
        let palette = model.palette
        let visible = model.session.transcript.filter { !model.queuedTranscriptIDs.contains($0.id) }
        let rows = TranscriptLayout.rows(visible, running: model.isRunning)
        let latestAnswer = visible.last(where: { $0.kind == .assistant })?.id
        // An answer is the last thing in the chat: the mark rests under it, and turns while it is written.
        let endsWithAnswer = visible.last?.kind == .assistant
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(rows) { row in
                            switch row {
                            case .item(let item):
                                ItemView(item: item, palette: palette, actions: true, latest: item.id == latestAnswer)
                            case .activity(let group):
                                ActivityView(group: group, palette: palette,
                                             expanded: model.expandAllActivity || expanded.contains(group.id) || (group.live && model.pendingApproval == nil && !collapsedLive.contains(group.id))) {
                                    if group.live && model.pendingApproval == nil {
                                        if collapsedLive.contains(group.id) { collapsedLive.remove(group.id) }
                                        else { collapsedLive.insert(group.id) }
                                    } else { toggle(group.id) }
                                }
                            }
                        }
                        if model.isRunning, model.pendingApproval == nil, !TranscriptLayout.hasLive(rows) {
                            WorkingLine(palette: palette, writing: endsWithAnswer)
                        } else if !model.isRunning {
                            RestLine(mark: endsWithAnswer, usage: model.usageLine, palette: palette)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    // A readable measure on iPad; a phone is narrower than this anyway.
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    // A short chat starts at the top rather than hugging the input.
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .top)
                }
                // Stay pinned to the newest output while it streams, unless the user scrolls up.
                .defaultScrollAnchor(.bottom)
                .chatScrollEdges()
                .scrollDismissesKeyboard(.interactively)
                // A tap on the transcript puts the keyboard away.
                .simultaneousGesture(TapGesture().onEnded { Keyboard.hide() })
                .onChange(of: model.scrollTick) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }

    private func toggle(_ id: UUID) {
        withAnimation(.snappy(duration: 0.25)) {
            if expanded.contains(id) {
                expanded.remove(id)
            } else {
                expanded.insert(id)
            }
        }
    }
}

// MARK: Folding a turn's work

/// A turn's work: thinking, tool calls, the plan and the notes between them, shown under one line.
struct ActivityGroup {
    let id: UUID
    var items: [TranscriptItem]
    /// The run is still working on it.
    var live: Bool

    var actions: [TranscriptItem] { items.filter { $0.kind == .tool && !$0.isPlan } }
    var plan: TranscriptItem? { items.last { $0.isPlan } }
    var failures: Int { actions.filter { $0.status == .failed }.count }
    /// What it is doing now: the latest tool call, or the reasoning streaming in.
    var current: TranscriptItem? { items.last { ($0.kind == .tool && !$0.isPlan) || $0.kind == .thinking } }
}

enum TranscriptRow: Identifiable {
    case item(TranscriptItem)
    case activity(ActivityGroup)

    var id: UUID {
        switch self {
        case .item(let item): return item.id
        case .activity(let group): return group.id
        }
    }
}

enum TranscriptLayout {
    static let work: Set<TranscriptItem.Kind> = [.tool, .thinking]

    /// The prompt, the final answer and errors stay in view; what the agent did in between folds into one
    /// group per turn. Turns started by a /command or a !command are left as they are.
    static func rows(_ transcript: [TranscriptItem], running: Bool) -> [TranscriptRow] {
        var rows: [TranscriptRow] = []
        var head: TranscriptItem?
        var turn: [TranscriptItem] = []

        func close(isLast: Bool) {
            defer { turn = [] }
            let folds = head.map { !$0.text.hasPrefix("/") && !$0.text.hasPrefix("!") } ?? false
            guard folds, let lastWork = turn.lastIndex(where: { TranscriptLayout.work.contains($0.kind) }) else {
                rows += turn.map { TranscriptRow.item($0) }
                return
            }
            let worked = turn[...lastWork]
            let folded: [TranscriptItem] = worked.filter { $0.kind != .error }
            rows.append(.activity(ActivityGroup(id: folded[0].id, items: folded, live: isLast && running)))
            rows += worked.filter { $0.kind == .error }.map { TranscriptRow.item($0) }
            rows += turn[(lastWork + 1)...].map { TranscriptRow.item($0) }
        }

        for item in transcript {
            if item.kind == .user {
                close(isLast: false)
                rows.append(.item(item))
                head = item
            } else {
                turn.append(item)
            }
        }
        close(isLast: true)
        return rows
    }

    /// Whether a group is still working, so its header already shows the progress.
    static func hasLive(_ rows: [TranscriptRow]) -> Bool {
        rows.contains { row in
            if case .activity(let group) = row { return group.live }
            return false
        }
    }
}

extension TranscriptItem {
    /// A plan update from update_plan, shown as the plan rather than as a tool call.
    var isPlan: Bool { kind == .tool && title == Plan.toolName }
}

/// A turn's work under one quiet line: the mark turning and the time while it runs, a summary once done.
/// Tap it to unfold the steps; a streaming plan stays just above the composer.
private struct ActivityView: View {
    @Environment(AppModel.self) private var model
    let group: ActivityGroup
    let palette: Palette
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: toggle) { header }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Hide the steps" : "Show the steps")
            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(group.actions) { item in
                        TimelineToolRow(item: item, palette: palette)
                    }
                }
                ForEach(group.items.filter { $0.kind != .tool }) { item in
                    ItemView(item: item, palette: palette)
                }
            }
            if let plan = group.plan, !group.live || model.pendingApproval != nil {
                PlanCard(item: plan, live: group.live, palette: palette)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var working: Bool { group.live && model.pendingApproval == nil }

    private var summary: String {
        if working { return "Working" }
        let count = group.actions.count
        if count == 0 { return "Thought it through" }
        return count == 1 ? "1 step" : "\(count) steps"
    }

    private var header: some View {
        HStack(spacing: 8) {
            if working {
                Spark(color: palette.accent, size: 14, active: true)
            } else {
                Image(systemName: group.failures > 0 ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(group.failures > 0 ? palette.error : palette.faint)
            }
            HStack(spacing: 4) {
                Text(summary).foregroundStyle(palette.dim)
                if group.live {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(elapsed(at: context.date)).foregroundStyle(palette.faint).monospacedDigit()
                    }
                } else if let duration = completedDuration {
                    Text("· " + duration).foregroundStyle(palette.faint).monospacedDigit()
                }
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.faint)
                .rotationEffect(.degrees(expanded ? 90 : 0))
            Spacer(minLength: 0)
        }
        .font(palette.small)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityValue(group.live && model.pendingApproval != nil ? "Waiting for you" : "")
    }

    // Transcript items do not carry timestamps. Only the latest completed run has a measured
    // duration (the usage line); older turns must not inherit the current run's clock.
    private var completedDuration: String? {
        guard group.actions.last?.id == model.session.transcript.last(where: { $0.kind == .tool && !$0.isPlan })?.id,
              let tail = model.usageLine?.components(separatedBy: " · ").last,
              tail.hasSuffix("s"), let seconds = Int(tail.dropLast()) else { return nil }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func elapsed(at date: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(model.runStart)))
        return String(format: "· %d:%02d", seconds / 60, seconds % 60)
    }
}

/// A single flat step; its full output or the file diff opens in place on tap.
private struct TimelineToolRow: View {
    let item: TranscriptItem
    let palette: Palette
    @State private var showOutput = false

    private var isDiff: Bool {
        item.status != .failed && item.status != .denied
            && (item.title?.hasPrefix("edit ") == true || item.title?.hasPrefix("write ") == true)
            && item.text.split(separator: "\n").contains { $0.hasPrefix("+ ") || $0.hasPrefix("- ") }
    }
    private var summary: String {
        let title = item.title ?? "tool"
        // The place is already in the header: `ssh web1:app $ ls` reads as `$ ls`.
        if title.hasPrefix("ssh "), let marker = title.range(of: " $ "), marker.upperBound < title.endIndex {
            return "$ " + String(title[marker.upperBound...])
        }
        return isDiff ? title.replacingOccurrences(of: #" \(\d+ → \d+ lines\)$"#, with: "", options: .regularExpression) : title
    }
    private var additions: Int { item.text.split(separator: "\n").filter { $0.hasPrefix("+ ") }.count }
    private var deletions: Int { item.text.split(separator: "\n").filter { $0.hasPrefix("- ") }.count }
    private var preview: String? {
        item.text.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }
    private var color: Color {
        switch item.status {
        case .ok: return palette.faint
        case .running: return palette.accent
        case .failed: return palette.error
        case .denied, nil: return palette.dim
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            statusIcon.padding(.top, 13)
            VStack(alignment: .leading, spacing: 4) {
                Button { showOutput.toggle() } label: { summaryLabel }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the step's output")
                if showOutput { ToolBlock(item: item, palette: palette) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var summaryLabel: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                // A command keeps its monospaced face; what the other tools did reads as a plain line.
                Text(summary)
                    .font(summary.hasPrefix("$ ") ? palette.monoSmall : palette.small)
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if isDiff {
                    Text("+\(additions)").foregroundStyle(palette.success)
                    Text("−\(deletions)").foregroundStyle(palette.error)
                }
            }
            if !isDiff, let preview {
                Text(preview).foregroundStyle(palette.faint).lineLimit(1)
            }
        }
        .font(palette.monoSmall)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var statusIcon: some View {
        Group {
            if item.status == .running {
                ProgressView().controlSize(.mini).tint(color)
            } else {
                Image(systemName: item.status == .ok ? "checkmark" : item.status == .failed ? "xmark" : "minus")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(color)
            }
        }
        .frame(width: 14, height: 14)
        .accessibilityLabel(item.status?.rawValue ?? "unknown")
    }
}

/// A compact current step and progress rule; tap for the complete plan.
struct PlanCard: View {
    let item: TranscriptItem
    let live: Bool
    let palette: Palette
    @State private var expanded = false

    var body: some View {
        let steps: [PlanStep] = Plan.parse(item.text)
        let done: Int = steps.filter { $0.status == .completed }.count
        let current: PlanStep? = steps.first(where: { $0.status == .inProgress })
            ?? steps.first(where: { $0.status == .pending }) ?? steps.last
        // Once every step is done the plan steps back: a quiet line, no accent bar over the answer.
        let finished: Bool = !steps.isEmpty && done == steps.count
        return VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if finished {
                            Image(systemName: "checklist.checked").foregroundStyle(palette.faint)
                            Text("Plan done").foregroundStyle(palette.dim)
                        } else {
                            Text(current?.step ?? "Plan").foregroundStyle(palette.text).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text("\(done)/\(steps.count)").foregroundStyle(palette.faint).monospacedDigit()
                        if finished {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.faint)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                    }
                    .font(palette.small)
                    if !finished {
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(palette.faint.opacity(0.2))
                                Capsule().fill(palette.accent)
                                    .frame(width: geometry.size.width * CGFloat(done) / CGFloat(max(steps.count, 1)))
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Plan, \(done) of \(steps.count) done")
            .accessibilityHint(expanded ? "Hide plan steps" : "Show plan steps")
            if expanded {
                ForEach(steps.indices, id: \.self) { index in
                    stepRow(steps[index])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stepRow(_ step: PlanStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: step.status == .completed ? "checkmark" : "circle")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(step.status == .inProgress ? palette.accent : palette.faint)
                .frame(width: 14)
            Text(step.step)
                .font(step.status == .inProgress ? palette.small.weight(.semibold) : palette.small)
                .foregroundStyle(step.status == .completed ? palette.faint : palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// While a run has nothing folded to show: the mark, turning. It says it is thinking until the answer
/// starts to come in.
private struct WorkingLine: View {
    let palette: Palette
    /// The answer is being written above: the mark alone.
    var writing = false

    var body: some View {
        HStack(spacing: 8) {
            Spark(color: palette.accent, size: 16, active: true)
            if !writing {
                Text("Thinking…").font(palette.small).foregroundStyle(palette.dim)
            }
        }
        .frame(minHeight: 28)
    }
}

/// Once a run is over: the mark at rest under the answer, and what the run used.
private struct RestLine: View {
    let mark: Bool
    let usage: String?
    let palette: Palette

    var body: some View {
        if mark || usage != nil {
            HStack(spacing: 8) {
                if mark {
                    Spark(color: palette.accent, size: 18)
                }
                if let usage {
                    Text(usage).font(palette.small).foregroundStyle(palette.faint).monospacedDigit()
                }
            }
            .frame(minHeight: 22)
        }
    }
}

/// One row of the chat. The user's words sit in a bubble on the right; the answer is set across the
/// width in the reading face, with no bubble.
private struct ItemView: View {
    @Environment(AppModel.self) private var model
    let item: TranscriptItem
    let palette: Palette
    /// Copy and retry under an answer that stands on its own, not under notes inside a folded turn.
    var actions = false
    /// The newest answer: the one that can be asked for again.
    var latest = false

    var body: some View {
        switch item.kind {
        case .user:
            Text(item.text)
                .font(palette.message)
                .foregroundStyle(palette.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(palette.bubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20, style: .continuous))
                // A long press: change the message and go on from there, send it again, or copy it.
                .contextMenu { PromptMenu(item: item) }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 44)
        case .assistant:
            VStack(alignment: .leading, spacing: 4) {
                MarkdownText(text: item.text, palette: palette)
                // Not while it is still being written.
                if actions, !item.text.isEmpty, !(latest && model.isRunning) {
                    AnswerActions(text: item.text, retry: latest && !model.session.messages.isEmpty, palette: palette)
                }
            }
        case .tool:
            if item.isPlan, item.status != .failed {
                PlanCard(item: item, live: false, palette: palette)
            } else {
                ToolBlock(item: item, palette: palette)
            }
        case .thinking:
            ThinkingBlock(item: item, palette: palette)
        case .info:
            if item.text == AppModel.topicMark {
                TopicDivider(palette: palette)
            } else {
                // What a command printed is laid out in columns, so it keeps the monospaced face.
                Text(item.text)
                    .font(item.text.contains("\n") ? palette.monoSmall : palette.small)
                    .foregroundStyle(palette.dim)
                    .textSelection(.enabled)
            }
        case .error:
            Text(item.text).font(palette.small).foregroundStyle(palette.error).textSelection(.enabled)
        }
    }
}

/// The long-press menu of a sent message. Edit goes back to it: what came after leaves the chat and the
/// model's context, and the words return to the composer. The file changes made since can go with it.
private struct PromptMenu: View {
    @Environment(AppModel.self) private var model
    let item: TranscriptItem

    var body: some View {
        let plan = model.rewindPlan(for: item.id)
        if let plan {
            Button {
                Task { await model.rewind(to: item.id) }
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            if !plan.changes.isEmpty {
                Button(role: .destructive) {
                    Task { await model.rewind(to: item.id, undoFiles: true) }
                } label: {
                    Label("Edit and undo \(plan.changes.count) file change\(plan.changes.count == 1 ? "" : "s")",
                          systemImage: "arrow.uturn.backward")
                }
            }
        }
        Button {
            model.resend(item)
        } label: {
            Label("Send again", systemImage: "arrow.clockwise")
        }
        .disabled(model.changesBusy)
        Button {
            UIPasteboard.general.string = Rewind.promptText(item.text)
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
    }
}

/// Where a new topic starts: the chat goes on, the model's context is fresh from here.
private struct TopicDivider: View {
    let palette: Palette

    var body: some View {
        HStack(spacing: 10) {
            line
            Text("New topic").font(palette.small).foregroundStyle(palette.faint).fixedSize()
            line
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var line: some View {
        Rectangle().fill(palette.faint.opacity(0.3)).frame(height: 1)
    }
}

/// Under an answer: copy it, and for the newest one, ask again.
private struct AnswerActions: View {
    @Environment(AppModel.self) private var model
    let text: String
    let retry: Bool
    let palette: Palette
    @State private var copied = false

    var body: some View {
        HStack(spacing: 0) {
            Button {
                UIPasteboard.general.string = text
                copied = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Copy the answer")
            if retry {
                Button {
                    model.runCommand("retry", "")
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Try again")
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(palette.faint)
        .buttonStyle(.plain)
        .padding(.leading, -10)
    }
}

/// A step's title and what it printed, in a box. Edits and writes show their change as a coloured diff.
private struct ToolBlock: View {
    let item: TranscriptItem
    let palette: Palette

    private var glyph: (String, Color) {
        switch item.status {
        case .running: return ("…", palette.accent)
        case .ok: return ("✓", palette.success)
        case .failed: return ("✗", palette.error)
        case .denied: return ("⊘", palette.dim)
        case nil: return ("·", palette.dim)
        }
    }

    private var showsDiff: Bool {
        let title = item.title ?? ""
        return (title.hasPrefix("edit ") || title.hasPrefix("write ")) && (item.status == .ok || item.status == .running)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(glyph.0).foregroundStyle(glyph.1)
                Text(item.title ?? "tool").foregroundStyle(palette.text.opacity(0.85)).textSelection(.enabled)
            }
            .font(palette.monoSmall)
            if !item.text.isEmpty {
                if showsDiff {
                    DiffText(text: item.text, palette: palette)
                } else {
                    Text(item.text).font(palette.monoSmall).foregroundStyle(palette.dim).textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(palette.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The model's reasoning: dim, the last few lines while it streams; tap to see all of it.
private struct ThinkingBlock: View {
    let item: TranscriptItem
    let palette: Palette
    @State private var expanded = false

    var body: some View {
        Button { expanded.toggle() } label: {
            Text("Thinking: " + item.text)
                .italic()
                .font(palette.small)
                .foregroundStyle(palette.faint)
                .multilineTextAlignment(.leading)
                .lineLimit(expanded ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "Hide reasoning" : "Show reasoning")
    }
}

/// `+ ` lines in the success colour, `- ` lines in the error colour, context dimmed.
struct DiffText: View {
    let text: String
    let palette: Palette

    var body: some View {
        Text(attributed).font(palette.monoSmall).textSelection(.enabled)
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in lines.enumerated() {
            var piece = AttributedString(String(line) + (index < lines.count - 1 ? "\n" : ""))
            let color: Color = line.hasPrefix("+ ") ? palette.success : line.hasPrefix("- ") ? palette.error : palette.dim
            piece.foregroundColor = color
            if line.hasPrefix("+ ") { piece.backgroundColor = palette.success.opacity(0.1) }
            if line.hasPrefix("- ") { piece.backgroundColor = palette.error.opacity(0.1) }
            result += piece
        }
        return result
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
