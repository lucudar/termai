import SwiftUI
import TermCore

/// Bottom approval card. It shares the normal input routing, including typed y/n/a and redirection.
struct ApprovalBar: View {
    @Environment(AppModel.self) var model
    @State private var detailHeight: CGFloat = 160
    let approval: PendingApproval
    let palette: Palette
    var inputFocused: FocusState<Bool>.Binding

    private var call: ToolCall? { approval.call }
    private var isFile: Bool { call?.name == "edit_file" || call?.name == "write_file" }
    private var command: String { call?.string("command") ?? approval.summary }
    private var commands: [String] { command.components(separatedBy: "\n") }
    private var question: String {
        if isFile {
            let path = call?.string("path") ?? "file"
            return (call?.name == "edit_file" ? "Edit " : "Write ") + (path as NSString).lastPathComponent + "?"
        }
        if call?.name == "ssh_exec" {
            let count = commands.count
            return "Run " + (count == 1 ? "command" : "\(count) commands") + " on \(model.environmentName)?"
        }
        return "Allow this action?"
    }
    private var subtitle: String {
        let steps: [PlanStep] = model.session.transcript.last(where: { $0.isPlan }).map { Plan.parse($0.text) } ?? []
        let current = steps.firstIndex(where: { $0.status == .inProgress })
        return "in " + model.promptFolder + (current.map { " · plan step \($0 + 1) of \(steps.count)" } ?? "")
    }
    private var tags: [RiskTag] {
        guard let call else { return [] }
        return ActionRisk.tags(for: call, projectDirectory: model.pendingApprovalEnvironment?.directory)
    }
    private var offeredRule: ApprovalRule? {
        guard let call else { return approval.alwaysRule }
        guard ApprovalRule.canOfferAlways(for: call, projectDirectory: model.pendingApprovalEnvironment?.directory) else { return nil }
        return approval.alwaysRule
    }
    private var fullDetail: String? {
        guard let call else { return approval.detail }
        if call.name == "edit_file" {
            let old = call.string("old_string") ?? ""
            let new = call.string("new_string") ?? ""
            return TextEdit.preview(old: old, new: new, maxLines: Int.max)
        }
        if call.name == "write_file" { return TextLines.addedPreview(call.string("content") ?? "", maxLines: Int.max) }
        return call.name == "ssh_exec" ? nil : approval.detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            // Hug the content and only scroll once it is taller than 270 points, so a
            // short request does not leave an empty gap above the buttons.
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    riskTags
                    commandBlock
                    if let reason = call?.string("reason") ?? call?.string("explanation"), !reason.isEmpty {
                        Text(reason).font(palette.small).foregroundStyle(palette.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { detailHeight = $0 }
            }
            .frame(height: min(max(detailHeight, 1), 270))
            .scrollBounceBehavior(.basedOnSize)
            actions
            alwaysRow
            redirectField
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.code, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(palette.dim.opacity(0.25), lineWidth: 0.5))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: isFile ? "doc.badge.gearshape" : "terminal")
                .foregroundStyle(palette.warning)
                .frame(width: 40, height: 40)
                .background(palette.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(question).font(palette.bold).foregroundStyle(palette.text)
                Text(subtitle).font(palette.small).foregroundStyle(palette.dim)
            }
        }
    }

    private var riskTags: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tags) { tag in
                    Text(tag.title).font(palette.small)
                        .foregroundStyle(palette.warning)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(palette.warning.opacity(0.12), in: Capsule())
                }
            }
        }
        .accessibilityLabel(tags.map { $0.title }.joined(separator: ", "))
    }

    private var commandBlock: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 8) {
                if call?.name == "ssh_exec" {
                    Text(commands.count > 1 ? TextLines.numbered(command, from: 1) : command)
                        .font(palette.monoSmall).foregroundStyle(palette.text).textSelection(.enabled)
                } else {
                    Text(approval.summary).font(palette.monoSmall).foregroundStyle(palette.text).textSelection(.enabled)
                }
                if let detail = fullDetail, !detail.isEmpty {
                    DiffText(text: detail, palette: palette)
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 180, alignment: .leading)
        .background(palette.sidebar, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHint("Scroll to read the full action")
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button { model.resolveApproval(.deny) } label: {
                Text(palette.monospaced ? "[n] Deny" : "Deny")
                    .font(palette.bold).foregroundStyle(palette.text)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.surface, in: Capsule())
            }
            Button { model.resolveApproval(.allow) } label: {
                Text(palette.monospaced ? "[y] Allow once" : "Allow once")
                    .font(palette.bold).foregroundStyle(palette.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.accent, in: Capsule())
            }
        }
        .buttonStyle(.plain)
    }

    private var alwaysRow: some View {
        Group {
            if let rule = offeredRule {
                Button { model.allowAlways() } label: {
                    Label(rule.title + " · " + scopeDescription, systemImage: "checkmark.shield")
                        .font(palette.small).foregroundStyle(palette.dim)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Label("Always is off for this one — never offered for sudo, chained or redirected commands", systemImage: "lock")
                    .font(palette.small).foregroundStyle(palette.dim)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
    }

    private var scopeDescription: String {
        guard let environment = model.pendingApprovalEnvironment else { return model.placeName + " · this chat" }
        return environment.label + ":" + environment.directory + " · this chat"
    }

    private var redirectField: some View {
        @Bindable var model = model
        return HStack(spacing: 4) {
            TextField("Or tell the agent what to do instead…", text: $model.input)
                .font(palette.small).foregroundStyle(palette.text)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused(inputFocused).submitLabel(.send).onSubmit { model.submit() }
            Button { model.submit() } label: {
                Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.onAccent)
                    .frame(width: 28, height: 28).background(palette.accent, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Send reply to agent")
        }
        .padding(.leading, 12)
        .background(palette.surface, in: Capsule())
    }
}
