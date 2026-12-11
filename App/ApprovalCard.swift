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
    /// The agent finished planning and asks to start building.
    private var isPlan: Bool { call?.name == PlanMode.exitToolName }
    private var command: String { call?.string("command") ?? approval.summary }
    private var commands: [String] { command.components(separatedBy: "\n") }
    private var question: String {
        if isPlan { return "Start building?" }
        if isFile {
            let path = call?.string("path") ?? "file"
            return (call?.name == "edit_file" ? "Edit " : "Write ") + (path as NSString).lastPathComponent + "?"
        }
        if call?.name == "ssh_exec" {
            let count = commands.count
            return "Run " + (count == 1 ? "command" : "\(count) commands") + "?"
        }
        return "Allow this action?"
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
    private var denyTitle: String {
        if isPlan { return "Keep planning" }
        return palette.monospaced ? "[n] Deny" : "Deny"
    }
    private var allowTitle: String {
        if isPlan { return "Build" }
        return palette.monospaced ? "[y] Allow" : "Allow"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            // Hug the content and only scroll once it is taller than 270 points, so a
            // short request does not leave an empty gap above the buttons.
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    commandBlock
                    if !tags.isEmpty { riskTags }
                    if let reason = call?.string("reason") ?? call?.string("explanation"), !reason.isEmpty {
                        Text(reason).font(palette.small).foregroundStyle(palette.faint)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { detailHeight = $0 }
            }
            .frame(height: min(max(detailHeight, 1), 270))
            .scrollBounceBehavior(.basedOnSize)
            actions
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.code, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(palette.dim.opacity(0.25), lineWidth: 0.5))
    }

    private var header: some View {
        Text(question).font(palette.bold).foregroundStyle(palette.text)
    }

    private var riskTags: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Label(tags.map { $0.title }.joined(separator: " · "), systemImage: "exclamationmark.triangle")
                .font(palette.small)
                .foregroundStyle(palette.warning)
                .lineLimit(1)
        }
        .accessibilityLabel(tags.map { $0.title }.joined(separator: ", "))
    }

    private var commandBlock: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 8) {
                if call?.name == "ssh_exec" {
                    Text(command)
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
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.sidebar, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHint("Scroll to read the full action")
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button { model.resolveApproval(.deny) } label: {
                Text(denyTitle)
                    .font(palette.bold).foregroundStyle(palette.text)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.surface, in: Capsule())
            }
            Button { model.resolveApproval(.allow) } label: {
                Text(allowTitle)
                    .font(palette.bold).foregroundStyle(palette.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.accent, in: Capsule())
            }
            .accessibilityLabel(isPlan ? "Build" : "Allow once")
            if let rule = offeredRule {
                Button { model.allowAlways() } label: {
                    Text(palette.monospaced ? "[a] Always" : "Always")
                        .font(palette.small).foregroundStyle(palette.dim)
                        .frame(minWidth: 44, minHeight: 46)
                }
                .accessibilityLabel(rule.title + " · " + scopeDescription)
            }
        }
        .buttonStyle(.plain)
    }

    private var scopeDescription: String {
        guard let environment = model.pendingApprovalEnvironment else { return model.placeName + " · this chat" }
        return environment.label + ":" + environment.directory + " · this chat"
    }

}
