import SwiftUI
import TermCore

/// "Test models": one short request to every model of a gateway, and how fast each one answered.
struct ModelTestView: View {
    @Environment(AppModel.self) var model
    let profile: Profile
    let apiKey: String
    let models: [String]
    /// Makes a model that answered the gateway's default.
    var pick: (String) -> Void = { _ in }

    @State var results: [String: ModelProbeResult] = [:]
    /// The models of the test that is going, or of the last one.
    @State var targets: [String] = []
    @State var running = false
    @State var runID = 0
    @State var filter = ""
    @State var picked: String?
    @State var opened = false

    /// What the filter leaves: the models a test covers.
    var matching: [String] {
        let text = filter.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(text) }
    }

    /// Fastest answers first, then the ones still waiting, then the failures.
    var ordered: [String] {
        let answered = matching.filter { results[$0]?.succeeded == true }
            .sorted { (results[$0]?.total ?? 0) < (results[$1]?.total ?? 0) }
        let waiting = matching.filter { results[$0] == nil }
        let failed = matching.filter { results[$0]?.succeeded == false }
        return answered + waiting + failed
    }

    var summary: String {
        guard !targets.isEmpty else {
            return "\(matching.count) models on \(profile.name.isEmpty ? "this gateway" : profile.name)"
        }
        let done = targets.filter { results[$0] != nil }
        let answered = done.filter { results[$0]?.succeeded == true }
        var text = running ? "\(done.count) of \(targets.count) tested" : "\(answered.count) of \(targets.count) answered"
        if let fastest = answered.min(by: { (results[$0]?.total ?? 0) < (results[$1]?.total ?? 0) }),
           let total = results[fastest]?.total {
            text += " · fastest: \(fastest) in \(Self.seconds(total))"
        }
        return text
    }

    var body: some View {
        let palette = model.palette
        List {
            Section {
                Text(summary).font(palette.small).foregroundStyle(palette.dim)
                Button(running ? "Stop" : (results.isEmpty ? "Test \(matching.count) models" : "Test again")) {
                    if running { stop() } else { start() }
                }
                .disabled(matching.isEmpty)
            }
            .listRowBackground(palette.background)
            Section {
                ForEach(ordered, id: \.self) { id in
                    row(id, palette)
                }
            } footer: {
                Text("Every model gets one short request, a few at a time. Tap one that answered to make it the default model.")
            }
            .listRowBackground(palette.background)
        }
        .font(palette.font)
        .foregroundStyle(palette.text)
        .scrollContentBackground(.hidden)
        .background(palette.background)
        .searchable(text: $filter, prompt: "Filter models")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle("Test models")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: runID) { await run() }
        .onAppear {
            guard !opened else { return }
            opened = true
            // A long list waits for the button: each request is billed like any other.
            if models.count <= 40 { start() }
        }
    }

    @ViewBuilder
    func row(_ id: String, _ palette: Palette) -> some View {
        let result = results[id]
        Button {
            guard result?.succeeded == true else { return }
            picked = id
            pick(id)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(id).font(palette.mono).foregroundStyle(palette.text).lineLimit(2)
                    if let error = result?.error {
                        Text(error).font(palette.small).foregroundStyle(palette.error).lineLimit(3)
                    } else if picked == id {
                        Text("Default model").font(palette.small).foregroundStyle(palette.accent)
                    }
                }
                Spacer(minLength: 8)
                status(id, result, palette)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func status(_ id: String, _ result: ModelProbeResult?, _ palette: Palette) -> some View {
        if let result {
            if let total = result.total, result.error == nil {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Self.seconds(total)).font(palette.bold).foregroundStyle(palette.success).monospacedDigit()
                    if let first = result.firstToken {
                        Text("first " + Self.seconds(first)).font(palette.small).foregroundStyle(palette.faint).monospacedDigit()
                    } else {
                        Text("empty answer").font(palette.small).foregroundStyle(palette.warning)
                    }
                }
            } else {
                Image(systemName: "xmark").foregroundStyle(palette.error)
            }
        } else if running, targets.contains(id) {
            ProgressView().controlSize(.small)
        } else {
            Text("not tested").font(palette.small).foregroundStyle(palette.faint)
        }
    }

    static func seconds(_ value: Double) -> String {
        String(format: "%.2f s", value)
    }

    func start() {
        guard !model.isDemoMode else { return }
        results = [:]
        targets = matching
        running = !targets.isEmpty
        runID += 1
    }

    func stop() {
        running = false
        runID += 1
    }

    func run() async {
        guard running, !targets.isEmpty else { return }
        for await result in ModelProbe.probeAll(targets, profile: profile, apiKey: apiKey) {
            results[result.model] = result
        }
        if !Task.isCancelled { running = false }
    }
}
