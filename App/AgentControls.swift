import SwiftUI
import TermCore

/// How the agent works, as one choice in the composer.
enum AgentMode {
    /// It asks before each command, edit and web request.
    case ask
    /// It looks around and writes a plan before it may change anything.
    case plan
    /// It acts without asking.
    case bypass
}

@MainActor
extension AppModel {
    /// The mode that is on. Plan mode sits on top of the permissions chosen before it.
    var agentMode: AgentMode {
        if Prefs.shared.planMode { return .plan }
        return settings.approvalMode == .auto || alwaysAllow ? .bypass : .ask
    }

    /// Plan mode keeps the permissions that were on before it, and the agent builds with them once the
    /// plan is ready. The other two turn plan mode off.
    func setMode(_ mode: AgentMode) {
        switch mode {
        case .ask:
            if Prefs.shared.planMode { setPlanMode(false) }
            setApproval(.ask)
        case .plan:
            setPlanMode(true)
        case .bypass:
            if Prefs.shared.planMode { setPlanMode(false) }
            setApproval(.auto)
        }
    }
}

/// What the chip shows for the mode that is on.
private struct ModeLook {
    let symbol: String
    let title: String
    let tint: Color
    let spoken: String
}

/// How the agent works, next to + in the composer: ask before acting, plan mode or bypass permissions,
/// one choice in one menu. The same menu shows how full the context window is and compacts it.
struct ModeChip: View {
    @Environment(AppModel.self) var model
    let palette: Palette

    var body: some View {
        let prefs = Prefs.shared
        let mode = model.agentMode
        let bypass = model.settings.approvalMode == .auto || model.alwaysAllow
        let fraction = model.contextFraction
        let look = appearance(of: mode)
        Menu {
            Section("How the agent works") {
                choice("Ask before acting", .ask, current: mode)
                choice("Plan mode", .plan, current: mode)
                choice("Bypass permissions", .bypass, current: mode)
            }
            if prefs.planMode {
                Section {
                    Toggle("After planning, build by itself", isOn: Binding(
                        get: { prefs.autoBuild },
                        set: { prefs.setAutoBuild($0) }))
                    Text(bypass ? "It builds without asking" : "It asks before each change while it builds")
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
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: look.symbol)
                        .font(.system(size: 12, weight: .medium))
                    Text(look.title)
                        .font(palette.chip)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(look.tint)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(palette.surface, in: Capsule())
                if fraction >= 0.6 {
                    ZStack {
                        Circle().stroke(palette.faint.opacity(0.5), lineWidth: 2)
                        Circle()
                            .trim(from: 0, to: CGFloat(fraction))
                            .stroke(fraction >= 0.85 ? palette.error : palette.dim,
                                    style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 12, height: 12)
                    Text(verbatim: "\(model.contextPercent)%")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.faint)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 4)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .layoutPriority(1)
        .accessibilityLabel("\(look.spoken), context \(model.contextPercent)%")
        .accessibilityHint("Switches between asking, planning first and bypassing permissions")
    }

    /// The chip's symbol, word and colour. A run under plan mode shows Build once the plan is done.
    private func appearance(of mode: AgentMode) -> ModeLook {
        switch mode {
        case .plan:
            if Prefs.shared.phase == .building {
                return ModeLook(symbol: "hammer", title: "Build", tint: palette.accent, spoken: "Plan mode, building")
            }
            return ModeLook(symbol: "list.bullet.clipboard", title: "Plan", tint: palette.accent, spoken: "Plan mode")
        case .bypass:
            return ModeLook(symbol: "bolt.shield", title: "Bypass", tint: palette.error, spoken: "Bypassing permissions")
        case .ask:
            let rules = model.activeApprovalRules.count
            return ModeLook(symbol: rules == 0 ? "hand.raised" : "checkmark.shield",
                            title: rules == 0 ? "Ask" : model.shortPermissionSummary,
                            tint: palette.dim, spoken: model.permissionSummary)
        }
    }

    private func choice(_ title: String, _ mode: AgentMode, current: AgentMode) -> some View {
        Button {
            model.setMode(mode)
        } label: {
            if mode == current {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

/// The agent's long-term notes, one per line.
struct MemoryEditor: View {
    @Environment(AppModel.self) var model
    @State var text = ""
    @State var loaded = false

    var body: some View {
        let palette = model.palette
        VStack(alignment: .leading, spacing: 8) {
            Text("One note per line. The agent adds notes with remember when you state something lasting, and sees them at the start of every request.")
                .font(palette.small)
                .foregroundStyle(palette.dim)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            TextEditor(text: $text)
                .font(palette.mono)
                .foregroundStyle(palette.text)
                .scrollContentBackground(.hidden)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 8)
        }
        .background(palette.background)
        .navigationTitle("Memory")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            text = model.memoryStore.load()
        }
        .onDisappear { model.memoryStore.save(text) }
    }
}
