import PhotosUI
import SwiftUI
import TermCore
import UIKit

/// The Chat tab: a new chat or the transcript, the composer floating over it, the chat and its place in
/// the header (a menu to switch environment and folder), chats and new chat on the right.
struct ChatScreen: View {
    @Environment(AppModel.self) var model
    @FocusState var inputFocused: Bool
    @State var photoItems: [PhotosPickerItem] = []

    var body: some View {
        @Bindable var model = model
        let palette = model.palette
        let title = model.showsHome ? "New chat" : model.session.title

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
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    PlaceHeader(title: title, palette: palette)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { model.sheet = .changes } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                    }
                    .accessibilityLabel("Review changes")
                    Button {
                        inputFocused = false
                        model.showChats()
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel("Chats")
                    Button {
                        model.newSession()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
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

/// The chat title over where it runs, `web1 · app`. Tapping it switches environment or folder.
private struct PlaceHeader: View {
    @Environment(AppModel.self) private var model
    let title: String
    let palette: Palette

    var body: some View {
        Menu {
            EnvironmentMenuContent()
            if model.activeHost != nil {
                Divider()
                FolderMenuContent()
            }
        } label: {
            VStack(spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: palette.monospaced ? .monospaced : .default))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    TimelineView(.periodic(from: .now, by: 10)) { _ in
                        Circle().fill(model.placeAvailable ? palette.success : palette.dim)
                    }
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(model.placeAvailable ? "Connected or available" : "Offline or unknown")
                    Text(model.promptHost + " · " + model.promptFolder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 11))
                .foregroundStyle(palette.dim)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(palette.surface, in: Capsule())
            }
            .frame(minHeight: 44)
            .frame(maxWidth: 230)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), in \(model.placeName)")
        .accessibilityHint("Switches environment and folder")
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
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(rows) { row in
                            switch row {
                            case .item(let item):
                                ItemView(item: item, palette: palette)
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
                            WorkingLine(palette: palette)
                        } else if !model.isRunning, let usage = model.usageLine {
                            Text(usage).font(palette.small).foregroundStyle(palette.faint).monospacedDigit()
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    // A short transcript starts at the top, like a fresh terminal, rather than hugging the input.
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .topLeading)
                    .shadow(color: model.theme.glow ? palette.text.opacity(0.55) : .clear, radius: 3)
                }
                // Stay pinned to the newest output while it streams, unless the user scrolls up.
                .defaultScrollAnchor(.bottom)
                .softScrollEdge()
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

/// A turn's work under one line: a spinner and what it is doing while it runs, a summary once done.
/// Tap it to unfold the tool timeline; the plan stays visible in either state.
private struct ActivityView: View {
    @Environment(AppModel.self) private var model
    let group: ActivityGroup
    let palette: Palette
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    if group.live && model.pendingApproval == nil {
                        ProgressView().controlSize(.mini).tint(palette.accent)
                    } else {
                        Image(systemName: group.live ? "clock" : (group.failures > 0 ? "exclamationmark.circle" : "checkmark.circle"))
                            .foregroundStyle(group.live ? palette.accent : (group.failures > 0 ? palette.error : palette.success))
                    }
                    Text(group.live ? (model.pendingApproval == nil ? "Working" : "Waiting for you") : "Worked").foregroundStyle(palette.text)
                    Text("· \(group.actions.count) actions").foregroundStyle(palette.dim)
                    if group.live && model.pendingApproval == nil {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(elapsed(at: context.date)).foregroundStyle(palette.dim).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .foregroundStyle(palette.dim)
                }
                .font(palette.small)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "Hide the steps" : "Show the steps")

            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(group.actions) { item in
                        TimelineToolRow(item: item, palette: palette, last: group.actions.last?.id == item.id)
                    }
                }
                // Keep reasoning and the agent's notes available without repeating plan/tool blocks.
                ForEach(group.items.filter { $0.kind != .tool }) { item in
                    ItemView(item: item, palette: palette)
                }
            }
            if let plan = group.plan {
                PlanCard(item: plan, live: group.live, palette: palette)
                    .padding(.top, 4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func elapsed(at date: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(model.runStart)))
        return String(format: "· %d:%02d", seconds / 60, seconds % 60)
    }
}

/// A compact timeline row. Tap for the existing full tool output card.
private struct TimelineToolRow: View {
    let item: TranscriptItem
    let palette: Palette
    let last: Bool
    @State private var showOutput = false

    private var isDiff: Bool {
        item.status != .failed && item.status != .denied
            && (item.title?.hasPrefix("edit ") == true || item.title?.hasPrefix("write ") == true)
            && item.text.split(separator: "\n").contains { $0.hasPrefix("+ ") || $0.hasPrefix("- ") }
    }
    private var preview: String {
        let lines = item.text.split(separator: "\n")
        if item.status == .failed {
            return lines.first(where: { $0.localizedCaseInsensitiveContains("error") || $0.localizedCaseInsensitiveContains("stderr")
                || $0.localizedCaseInsensitiveContains("denied") || $0.localizedCaseInsensitiveContains("not found")
                || $0.localizedCaseInsensitiveContains("fatal:") || $0.localizedCaseInsensitiveContains("failed") })
                .map(String.init) ?? lines.first.map(String.init) ?? "Command failed"
        }
        return lines.first.map(String.init) ?? (item.status == .running ? "Running…" : "No output")
    }
    private var miniDiff: String {
        let lines: [Substring] = item.text.split(separator: "\n")
        return lines.filter { $0.hasPrefix("+ ") || $0.hasPrefix("- ") }.prefix(3).joined(separator: "\n")
    }
    private var color: Color {
        switch item.status {
        case .ok: return palette.success
        case .running: return palette.accent
        case .failed: return palette.error
        case .denied, nil: return palette.dim
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 3) {
                statusCircle
                if !last { Rectangle().fill(palette.dim.opacity(0.25)).frame(width: 1) }
            }
            .frame(width: 20)
            VStack(alignment: .leading, spacing: 5) {
                Button { showOutput.toggle() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title ?? "tool").font(palette.monoSmall).foregroundStyle(palette.text)
                            .lineLimit(2)
                        if !isDiff {
                            Text(preview).font(palette.monoSmall)
                                .foregroundStyle(item.status == .failed ? palette.error : palette.dim)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows tool output")
                if isDiff {
                    DiffText(text: miniDiff, palette: palette)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                        .background(palette.code, in: RoundedRectangle(cornerRadius: 6))
                }
                if showOutput { ToolBlock(item: item, palette: palette) }
            }
            .padding(.bottom, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var statusCircle: some View {
        ZStack {
            Circle().fill(color.opacity(0.12))
            if item.status == .running {
                Circle().stroke(color, lineWidth: 1.5).padding(3)
            } else {
                Image(systemName: item.status == .ok ? "checkmark" : item.status == .failed ? "xmark" : "minus")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(color)
            }
        }
        .frame(width: 20, height: 20)
        .padding(.top, 3)
        .accessibilityLabel(item.status?.rawValue ?? "unknown")
    }
}

/// The agent's plan for a long task: finished steps quiet with a tick, the current one in full weight with
/// an accent ring, the rest waiting. No strike-through: colour and weight already say it.
struct PlanCard: View {
    let item: TranscriptItem
    let live: Bool
    let palette: Palette

    var body: some View {
        let steps = Plan.parse(item.text)
        let done = steps.filter { $0.status == .completed }.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Plan").foregroundStyle(palette.dim)
                Spacer()
                Text(verbatim: "\(done) of \(steps.count)").foregroundStyle(palette.faint).monospacedDigit()
            }
            .font(palette.small.weight(.semibold))
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.dim.opacity(0.2))
                    Capsule().fill(palette.accent)
                        .frame(width: geometry.size.width * CGFloat(done) / CGFloat(max(steps.count, 1)))
                }
            }
            .frame(height: 2)
            ForEach(steps.indices, id: \.self) { index in
                let step: PlanStep = steps[index]
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol(step.status))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color(step.status))
                        .frame(width: 14)
                        .symbolEffect(.pulse, isActive: live && step.status == .inProgress)
                    Text(step.step)
                        .foregroundStyle(textColor(step.status))
                        .fontWeight(step.status == .inProgress ? .semibold : .regular)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(palette.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Plan, \(done) of \(steps.count) done")
    }

    private func symbol(_ status: PlanStep.Status) -> String {
        switch status {
        case .completed: return "checkmark"
        case .inProgress: return "circle"
        case .pending: return "circle"
        }
    }

    private func color(_ status: PlanStep.Status) -> Color {
        switch status {
        case .completed: return palette.success
        case .inProgress: return palette.accent
        case .pending: return palette.faint
        }
    }

    private func textColor(_ status: PlanStep.Status) -> Color {
        switch status {
        case .completed: return palette.faint
        case .inProgress: return palette.text
        case .pending: return palette.dim
        }
    }
}

/// While a run starts, before anything arrives that could be folded.
private struct WorkingLine: View {
    let palette: Palette

    var body: some View {
        if palette.monospaced {
            Text("▍").font(palette.font).foregroundStyle(palette.accent)
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(palette.dim)
                Text("Working…").font(palette.small).foregroundStyle(palette.dim)
            }
        }
    }
}

private struct ItemView: View {
    let item: TranscriptItem
    let palette: Palette

    var body: some View {
        switch item.kind {
        case .user:
            if palette.monospaced {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("❯").foregroundStyle(palette.accent)
                    Text(item.text).foregroundStyle(palette.text).textSelection(.enabled)
                }
                .font(palette.bold)
            } else {
                // The prompt in a neutral bubble on the right; the accent stays for actions.
                Text(item.text)
                    .font(palette.font)
                    .foregroundStyle(palette.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.leading, 36)
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(Markdown.segments(item.text).enumerated()), id: \.offset) { _, segment in
                    if segment.isCode {
                        CodeBlock(code: segment.text, palette: palette)
                    } else {
                        Text(InlineMarkdown.attributed(segment.text))
                            .font(palette.font)
                            .foregroundStyle(palette.text)
                            .tint(palette.accent)
                            .textSelection(.enabled)
                    }
                }
            }
        case .tool:
            if item.isPlan, item.status != .failed {
                PlanCard(item: item, live: false, palette: palette)
                    .padding(10)
                    .background(palette.code, in: RoundedRectangle(cornerRadius: palette.monospaced ? 6 : 14, style: .continuous))
            } else {
                ToolBlock(item: item, palette: palette)
            }
        case .thinking:
            ThinkingBlock(item: item, palette: palette)
        case .info:
            Text(item.text).font(palette.monospaced ? palette.font : palette.small)
                .foregroundStyle(palette.dim).textSelection(.enabled)
        case .error:
            Text(item.text).font(palette.monospaced ? palette.font : palette.small)
                .foregroundStyle(palette.error).textSelection(.enabled)
        }
    }
}

private struct CodeBlock: View {
    let code: String
    let palette: Palette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(code).font(palette.mono).foregroundStyle(palette.text).textSelection(.enabled)
                .padding(.vertical, 8)
                .padding(.leading, 10)
                .padding(.trailing, 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.code, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            Button {
                UIPasteboard.general.string = code
            } label: {
                Image(systemName: "doc.on.doc").font(.system(size: 12)).foregroundStyle(palette.dim).padding(8)
            }
            .accessibilityLabel("Copy code")
        }
    }
}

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

    /// Long output is shown from the end, where the result usually is.
    private var tail: String {
        let lines = item.text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > 40 else { return item.text }
        return "… \(lines.count - 40) earlier lines\n" + lines.suffix(40).joined(separator: "\n")
    }

    /// Edits and writes show their change as a coloured diff.
    private var showsDiff: Bool {
        let title = item.title ?? ""
        return (title.hasPrefix("edit ") || title.hasPrefix("write ")) && (item.status == .ok || item.status == .running)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(glyph.0).foregroundStyle(glyph.1)
                Text(item.title ?? "tool").foregroundStyle(palette.text.opacity(0.85)).textSelection(.enabled)
            }
            .font(palette.monoSmall)
            if !item.text.isEmpty {
                if showsDiff {
                    DiffText(text: tail, palette: palette)
                } else {
                    Text(tail).font(palette.monoSmall).foregroundStyle(palette.dim).textSelection(.enabled)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.code, in: RoundedRectangle(cornerRadius: palette.monospaced ? 6 : 14, style: .continuous))
    }
}

/// The model's reasoning: dim, the last few lines while it streams; tap to see all of it.
private struct ThinkingBlock: View {
    let item: TranscriptItem
    let palette: Palette
    @State private var expanded = false

    private var shown: String {
        if expanded { return item.text }
        let lines = item.text.split(separator: "\n", omittingEmptySubsequences: true)
        return lines.suffix(3).joined(separator: "\n")
    }

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("✻").foregroundStyle(palette.faint)
                    Text(expanded ? "thinking ▾" : "thinking ▸").foregroundStyle(palette.dim)
                }
                if !shown.isEmpty {
                    Text(shown).italic().foregroundStyle(palette.dim).multilineTextAlignment(.leading)
                }
            }
            .font(palette.small)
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

/// Inline Markdown for answers: bold, italics, code and links; headings become bold lines, list
/// markers become bullets. Code blocks are split off before this by `Markdown.segments`.
enum InlineMarkdown {
    static func attributed(_ text: String) -> AttributedString {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var line = String(line)
            if let range = line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                let heading = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                line = heading.isEmpty ? "" : "**" + heading + "**"
            } else if line.range(of: #"^\s*[-*+]\s+"#, options: .regularExpression) != nil {
                line = line.replacingOccurrences(of: #"^(\s*)[-*+]\s+"#, with: "$1• ", options: .regularExpression)
            }
            return line
        }
        let source = lines.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(text)
    }
}
