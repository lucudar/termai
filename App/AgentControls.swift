import SwiftUI
import TermCore

/// Plan or Build, in the composer. With Plan first the agent looks around and writes a plan before it may
/// change anything; then it builds, by itself or once the plan is confirmed.
struct ModeChip: View {
    @Environment(AppModel.self) var model
    let palette: Palette

    var body: some View {
        let prefs = Prefs.shared
        let planning = prefs.phase == .planning || (prefs.phase == nil && prefs.planMode)
        Menu {
            Section("Plan first: look around, write a plan, then build.") {
                Button {
                    model.setPlanMode(true)
                } label: {
                    if prefs.planMode {
                        Label("Plan first", systemImage: "checkmark")
                    } else {
                        Text("Plan first")
                    }
                }
                Button {
                    model.setPlanMode(false)
                } label: {
                    if prefs.planMode {
                        Text("Build straight away")
                    } else {
                        Label("Build straight away", systemImage: "checkmark")
                    }
                }
            }
            Section {
                Toggle("After planning, build by itself", isOn: Binding(
                    get: { prefs.autoBuild },
                    set: { prefs.setAutoBuild($0) }))
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: planning ? "list.bullet.clipboard" : "hammer")
                    .font(.system(size: 13, weight: .medium))
                if prefs.planMode {
                    Text(planning ? "Plan" : "Build").lineLimit(1)
                }
            }
            .font(palette.chip)
            .foregroundStyle(prefs.planMode ? palette.accent : palette.faint)
            .padding(.horizontal, 8)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel(planning ? "Plan mode" : "Build mode")
        .accessibilityHint("Switches between planning first and building straight away")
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
