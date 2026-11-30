import SwiftUI
import TermCore
import UIKit

/// The input card with its + menu, permissions and context, model menu and send button, on Liquid Glass.
/// The place (environment and folder) moved to the chat header in 0.6.
struct Composer: View {
    @Environment(AppModel.self) var model
    var inputFocused: FocusState<Bool>.Binding

    var body: some View {
        let palette = model.palette

        GlassGroup(spacing: 4) {
            VStack(spacing: 10) {
                if !model.queuedMessages.isEmpty { QueuedMessageChips(palette: palette) }
                if !model.changedFiles.isEmpty {
                    Button { model.sheet = .changes } label: {
                        ChipLabel(title: "\(model.changedFiles.count) files changed · Review", symbol: "arrow.triangle.branch",
                                  color: palette.accent, palette: palette)
                    }
                    .buttonStyle(.plain)
                }
                if let approval = model.pendingApproval {
                    ApprovalBar(approval: approval, palette: palette, inputFocused: inputFocused)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if !model.suggestions.isEmpty {
                    SuggestionList(palette: palette)
                }

                if model.pendingApproval == nil {
                    VStack(alignment: .leading, spacing: 10) {
                        if let notice = model.composerNotice {
                            NoticeLine(notice: notice, palette: palette)
                        }
                        if !model.attachments.isEmpty || !model.attachmentsLoading.isEmpty {
                            AttachmentStrip(palette: palette)
                        }
                        inputRow

                        HStack(spacing: 2) {
                            PlusMenu(palette: palette)
                            ModelMenu(palette: palette)
                            Spacer(minLength: 4)
                            AgentChip(palette: palette)
                            SendButton(palette: palette, send: send)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 10)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                }
            }
        }
        .animation(.spring(duration: 0.3), value: model.pendingApproval)
        .animation(.spring(duration: 0.25), value: model.composerNotice)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var inputRow: some View {
        @Bindable var model = model
        let palette = model.palette
        return HStack(alignment: .bottom, spacing: 4) {
            Group {
                if model.inputIsSecret {
                    SecureField("", text: $model.input, prompt: Text(model.placeholder).foregroundStyle(palette.faint))
                } else {
                    TextField("", text: $model.input, prompt: Text(model.placeholder).foregroundStyle(palette.faint), axis: .vertical)
                        .lineLimit(1...8)
                }
            }
            .font(palette.font)
            .foregroundStyle(palette.text)
            .tint(palette.accent)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.send)
            .focused(inputFocused)
            .onSubmit(send)
            .frame(minHeight: 44)
            if model.isRunning {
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
                    model.openTerminal()
                } label: {
                    Label("Open terminal", systemImage: "apple.terminal")
                }
            }
            Section {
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
                .background(palette.text.opacity(0.08), in: Circle())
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
            HStack(spacing: 5) {
                Text(model.activeModelShortName.replacingOccurrences(of: "claude-", with: "")).foregroundStyle(palette.text)
                Text("·").foregroundStyle(palette.dim)
                Text(model.effort?.title ?? "Auto").foregroundStyle(palette.faint)
            }
            .font(palette.chip)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(palette.text.opacity(0.06), in: Capsule())
            .frame(minWidth: 44, maxWidth: 150, minHeight: 44, alignment: .leading)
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

/// The primary button stays Stop for the entire run. The input-row button queues another prompt.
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
            ZStack {
                Circle().fill(stops ? Color.clear : palette.accent)
                if stops { Circle().stroke(palette.accent, lineWidth: 1.5) }
                Image(systemName: stops ? "stop" : "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(stops ? palette.accent : palette.onAccent)
            }
            .frame(width: 30, height: 30)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!stops && !ready)
        .opacity(stops || ready ? 1 : 0.6)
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

/// How freely the agent acts and how full its context window is, compact inside the card. The menu
/// switches permissions and compacts the session.
private struct AgentChip: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        let bypass = model.settings.approvalMode == .auto || model.alwaysAllow
        let fraction = model.contextFraction
        let ring = fraction >= 0.85 ? palette.error : palette.dim
        Menu {
            Section("Permissions") {
                Button {
                    model.setApproval(.ask)
                } label: {
                    if bypass {
                        Text("Ask before acting")
                    } else {
                        Label(model.permissionSummary, systemImage: "checkmark")
                    }
                }
                Button {
                    model.setApproval(.auto)
                } label: {
                    if bypass {
                        Label("Bypass permissions", systemImage: "checkmark")
                    } else {
                        Text("Bypass permissions")
                    }
                }
            }
            Section {
                Button {
                    model.compactSession()
                } label: {
                    Label("Compact the session", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .disabled(model.session.messages.isEmpty || model.isRunning)
            } header: {
                Text(verbatim: "Context window: \(model.contextSummary) (\(model.contextPercent)%)")
            }
        } label: {
            HStack(spacing: 5) {
                HStack(spacing: 4) {
                    Image(systemName: bypass ? "bolt.shield" : "checkmark.shield")
                        .font(.system(size: 12, weight: .medium))
                    Text(model.shortPermissionSummary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(bypass ? palette.error : palette.dim)
                .padding(.horizontal, 6).padding(.vertical, 6)
                .background(palette.surface, in: Capsule())
                ZStack {
                    Circle().stroke(palette.faint.opacity(0.5), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: CGFloat(fraction))
                        .stroke(ring, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 12, height: 12)
                Text(verbatim: "\(model.contextPercent)%")
                    .foregroundStyle(palette.faint)
                    .monospacedDigit()
            }
            .font(.system(size: 12))
            .padding(.horizontal, 6)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.permissionSummary), context \(model.contextPercent)%")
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
