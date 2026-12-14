import SwiftUI
import TermCore
import UIKit

/// The input card: the text on top and the controls under it: what to add, how the agent works, the model
/// and send. Queued prompts show only when relevant. The place (environment and folder) is in the chat header.
struct Composer: View {
    @Environment(AppModel.self) var model
    var inputFocused: FocusState<Bool>.Binding

    var body: some View {
        let palette = model.palette
        GlassGroup(spacing: 4) {
            VStack(alignment: .leading, spacing: 8) {
                if let approval = model.pendingApproval {
                    ApprovalBar(approval: approval, palette: palette, inputFocused: inputFocused)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if !model.suggestions.isEmpty {
                    SuggestionList(palette: palette)
                }
                if let plan = livePlan {
                    PlanCard(item: plan, live: true, palette: palette)
                        .padding(.horizontal, 4)
                }
                if model.showsHome, !model.profiles.isEmpty, model.input.isEmpty, model.attachments.isEmpty,
                   model.pendingApproval == nil, model.suggestions.isEmpty {
                    StarterChips(palette: palette)
                        .padding(.horizontal, -12)
                        .padding(.bottom, 2)
                }
                if model.rewoundFrom != nil { RewindPill(palette: palette) }
                if !model.changedFiles.isEmpty { ChangesPill(palette: palette) }
                if !model.queuedMessages.isEmpty { QueuedMessageChips(palette: palette) }
                inputSurface(palette)
            }
        }
        .animation(.spring(duration: 0.3), value: model.pendingApproval)
        .animation(.spring(duration: 0.25), value: model.composerNotice)
        .animation(.spring(duration: 0.25), value: model.rewoundFrom == nil)
        .frame(maxWidth: 760)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    /// Keep the current turn's plan above the composer while work streams. A waiting approval
    /// leaves its plan in the transcript instead, so the approval and input can hug the bottom.
    private var livePlan: TranscriptItem? {
        guard model.isRunning, model.pendingApproval == nil else { return nil }
        let visible: [TranscriptItem] = model.session.transcript.filter { !model.queuedTranscriptIDs.contains($0.id) }
        let rows: [TranscriptRow] = TranscriptLayout.rows(visible, running: true)
        for row in rows.reversed() {
            if case .activity(let group) = row, group.live { return group.plan }
        }
        return nil
    }

    /// Two rows in one card: the text has the full width, and the controls sit under it. Left: what to
    /// add and how the agent works (ask, plan or bypass). Right: the model and send.
    private func inputSurface(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let notice = model.composerNotice {
                NoticeLine(notice: notice, palette: palette)
                    .padding(.leading, 12)
            }
            if !model.attachments.isEmpty || !model.attachmentsLoading.isEmpty {
                AttachmentStrip(palette: palette)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
            }
            inputRow
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.top, 2)
            HStack(alignment: .center, spacing: 0) {
                PlusMenu(palette: palette)
                ModeChip(palette: palette)
                Spacer(minLength: 4)
                if !model.isRunning && model.pendingApproval == nil { ModelMenu(palette: palette) }
                SendButton(palette: palette, send: send)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .padding(.bottom, 2)
        // A solid card with a hairline edge and a soft lift, the input's usual look in a chat app.
        .background(palette.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(palette.text.opacity(palette.theme.isDark ? 0.10 : 0.09), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(palette.theme.isDark ? 0.30 : 0.06), radius: 12, x: 0, y: 4)
    }

    private var inputRow: some View {
        @Bindable var model = model
        let palette = model.palette
        // Commands, shell lines and the setup steps are typed as they are; a message gets the keyboard's
        // usual help with capitals and spelling.
        let literal = model.setup != nil || model.input.hasPrefix("/") || model.input.hasPrefix("!")
        return HStack(alignment: .bottom, spacing: 4) {
            Group {
                if model.inputIsSecret {
                    SecureField("", text: $model.input, prompt: Text(model.placeholder).foregroundStyle(palette.faint))
                } else {
                    TextField("", text: $model.input, prompt: Text(model.placeholder).foregroundStyle(palette.faint), axis: .vertical)
                        .lineLimit(1...8)
                }
            }
            .font(palette.message)
            .foregroundStyle(palette.text)
            .tint(palette.accent)
            .textInputAutocapitalization(literal ? .never : .sentences)
            .autocorrectionDisabled(literal)
            .submitLabel(.send)
            .focused(inputFocused)
            .onSubmit(send)
            .frame(minHeight: 40)
            if model.isRunning && model.pendingApproval == nil
                && (!model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.attachments.isEmpty) {
                Button(action: send) {
                    Image(systemName: "text.badge.plus")
                        .foregroundStyle(palette.accent)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.attachments.isEmpty)
                .accessibilityLabel("Queue message")
            }
        }
    }

    private func send() {
        model.submit()
        // Submitting drops focus; keep the keyboard up for the next message.
        DispatchQueue.main.async { inputFocused.wrappedValue = true }
    }
}

/// After going back to a message: the chat after it is gone until the next send, and Undo brings it back.
private struct RewindPill: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward").foregroundStyle(palette.accent)
            Text("Editing an earlier message").foregroundStyle(palette.dim).lineLimit(1)
            Spacer(minLength: 4)
            Button("Undo") { model.undoRewind() }
                .font(palette.small.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(minWidth: 44, minHeight: 36)
        }
        .font(palette.small)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 40)
        .background(palette.surface, in: Capsule())
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Tracked changes for this chat, using the same consolidated diffs as ChangesScreen.
private struct ChangesPill: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        let files: [FileChange] = model.changedFiles
        let diffs: [FileDiff] = files.compactMap { $0.diff }
        let additions: Int = diffs.reduce(0) { $0 + $1.additions }
        let deletions: Int = diffs.reduce(0) { $0 + $1.deletions }
        let names: String = files.count <= 2
            ? files.map { ($0.path as NSString).lastPathComponent }.joined(separator: " · ")
            : "\(files.count) files"
        return Button { model.sheet = .changes } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.forwardslash.minus").foregroundStyle(palette.faint)
                Text(names).foregroundStyle(palette.dim).lineLimit(1).truncationMode(.middle)
                Text("+\(additions)").foregroundStyle(palette.success)
                Text("−\(deletions)").foregroundStyle(palette.error)
            }
            .font(palette.small)
            .monospacedDigit()
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(palette.surface, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Review changes, \(names), \(additions) additions, \(deletions) deletions")
    }
}

/// A chip on its own over content: a small glass capsule.
struct ChipLabel: View {
    let title: String
    let symbol: String?
    let color: Color
    let palette: Palette

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) }
            Text(title).lineLimit(1).truncationMode(.middle)
        }
        .font(palette.chip)
        .foregroundStyle(color)
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .contentShape(Capsule())
        .liquidGlass(in: Capsule(), interactive: true)
    }
}

// MARK: Inside the card

/// What to add to the next message: photos, files, a folder, a slash command, a connector. How the agent
/// works is the chip next to it; chats, files and settings are in the bar and the menu.
private struct PlusMenu: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        Menu {
            Section {
                Button {
                    model.presentPhotos()
                } label: {
                    Label("Add photos", systemImage: "photo.on.rectangle")
                }
                Button {
                    model.pickFiles()
                } label: {
                    Label("Add files", systemImage: "paperclip")
                }
                Button {
                    model.present(.folder)
                } label: {
                    Label("Open folder…", systemImage: "folder.badge.plus")
                }
                .disabled(model.activeHost == nil)
            }
            Section {
                Button {
                    model.input = "/"
                } label: {
                    Label("Slash commands", systemImage: "slash.circle")
                }
                Button {
                    model.present(.connectors)
                } label: {
                    Label(model.connectors.isEmpty ? "Manage connectors" : "Manage connectors (\(model.enabledConnectorCount) on)",
                          systemImage: "puzzlepiece.extension")
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(palette.text)
                .frame(width: 28, height: 28)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Add")
    }
}

/// Models of every gateway, the effort submenu, and a way to refresh the list.
private struct ModelMenu: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        Menu {
            ForEach(model.profiles) { profile in
                Section(profile.name) {
                    ForEach(profile.pickerModels, id: \.self) { id in
                        Button {
                            model.select(model: id, in: profile.id)
                        } label: {
                            if profile.id == model.activeProfile?.id, id == model.activeModel {
                                Label(id, systemImage: "checkmark")
                            } else {
                                Text(id)
                            }
                        }
                    }
                    if profile.pickerModels.isEmpty {
                        Text("No models yet: refresh, or list some in Settings")
                    }
                }
            }
            Menu {
                Section("Higher effort means more thorough answers, but it takes longer and uses more tokens.") {
                    effortButton(nil)
                    ForEach(Effort.allCases, id: \.self) { effort in
                        effortButton(effort)
                    }
                }
            } label: {
                Label("Effort: \(model.effort?.title ?? "Auto")", systemImage: "speedometer")
            }
            Button {
                model.refreshModels()
            } label: {
                Label("Refresh models", systemImage: "arrow.clockwise")
            }
            Button {
                model.showSettings = true
            } label: {
                Label("Gateways…", systemImage: "network")
            }
        } label: {
            HStack(spacing: 4) {
                Text(model.activeModelShortName.replacingOccurrences(of: "claude-", with: ""))
                    .font(palette.chip)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(palette.dim)
            .padding(.horizontal, 6)
            .frame(minWidth: 44, maxWidth: 170, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
        }
        // A plain label: iOS 26 would otherwise draw its own tinted capsule around every menu.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Model and effort")
    }

    private func effortButton(_ effort: Effort?) -> some View {
        Button {
            model.setEffort(effort)
        } label: {
            if model.effort == effort {
                Label(effort?.title ?? "Auto", systemImage: "checkmark")
            } else {
                Text(effort?.title ?? "Auto")
            }
        }
    }
}

/// The round button in the accent colour: send, and Stop for the entire run. The input-row button
/// queues another prompt meanwhile.
private struct SendButton: View {
    @Environment(AppModel.self) private var model
    let palette: Palette
    let send: () -> Void

    var body: some View {
        let ready = !model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.attachments.isEmpty
        let stops = model.isRunning && model.pendingApproval == nil
        Button {
            if stops { model.cancel() } else { send() }
        } label: {
            // Nothing to send: a quiet grey circle, so the accent only ever marks an action that is ready.
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(stops || ready ? palette.accent : palette.accent.opacity(palette.theme.isDark ? 0.35 : 0.30))
                Image(systemName: stops ? "stop.fill" : "arrow.up")
                    .font(.system(size: stops ? 12 : 16, weight: .semibold))
                    .foregroundStyle(palette.onAccent.opacity(stops || ready ? 1 : 0.85))
            }
            .frame(width: 34, height: 34)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: ready)
        }
        .buttonStyle(.plain)
        .disabled(!stops && !ready)
        .accessibilityLabel(stops ? "Stop" : "Send")

    }
}

/// What goes with the next prompt: a chip per file or photo, and one per file still being read.
private struct AttachmentStrip: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.attachments) { attachment in
                    HStack(spacing: 8) {
                        Image(systemName: attachment.symbol)
                            .font(.system(size: 15))
                            .foregroundStyle(palette.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(attachment.name)
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                            if !attachment.detail.isEmpty {
                                Text(attachment.detail)
                                    .font(.caption2)
                                    .foregroundStyle(palette.dim)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: 190, alignment: .leading)
                        Button {
                            model.removeAttachment(attachment.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(palette.dim)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(attachment.name)")
                    }
                    .font(palette.small)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(palette.text.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
                ForEach(Array(model.attachmentsLoading.enumerated()), id: \.offset) { _, name in
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(palette.accent)
                        Text("Reading \(name)…")
                            .foregroundStyle(palette.dim)
                            .lineLimit(1)
                            .frame(maxWidth: 190, alignment: .leading)
                    }
                    .font(palette.small)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(palette.text.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .animation(.spring(duration: 0.25), value: model.attachments)
            .animation(.spring(duration: 0.25), value: model.attachmentsLoading)
        }
    }
}

/// How adding files went: attached, saved to the workspace, or the error.
private struct NoticeLine: View {
    @Environment(AppModel.self) private var model
    let notice: ComposerNotice
    let palette: Palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            Text(notice.text)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                model.composerNotice = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .font(palette.small)
        .foregroundStyle(notice.isError ? palette.error : palette.success)
        .transition(.opacity)
    }
}

private struct SuggestionList: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.suggestions.prefix(6), id: \.name) { command in
                Button {
                    model.input = "/\(command.name) "
                } label: {
                    HStack(spacing: 10) {
                        Text("/\(command.name)").foregroundStyle(palette.accent)
                        Text(command.help).foregroundStyle(palette.dim).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(palette.small)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Pending prompts use the 0.6 queue; removing a chip removes its exact queued transcript entry too.
private struct QueuedMessageChips: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        VStack(spacing: 6) {
            ForEach(model.queuedMessages.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    Image(systemName: "text.bubble")
                    Text("Next: " + model.queuedMessages[index].content)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Button { model.removeQueuedMessage(at: index) } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove queued message")
                }
                .font(palette.small)
                .foregroundStyle(palette.accent)
                .padding(.leading, 12)
                .background(palette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
        }
    }
}
