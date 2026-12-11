import SwiftUI
import TermCore
import TermSSH

/// Connection state, this chat's permissions, what a running task shows, the look and the agent's switches.
struct SettingsView: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss

    private var palette: Palette { model.palette }

    var body: some View {
        NavigationStack {
            Form {
                gateways
                environments
                alwaysAllowed
                notifications
                appearance
                agent
                connectors
                Section {
                    HStack {
                        Text("TermAI")
                        Spacer()
                        Text(Self.version).foregroundStyle(palette.faint)
                    }
                }
                .listRowBackground(palette.background)
            }
            .font(palette.font)
            .foregroundStyle(palette.text)
            .scrollContentBackground(.hidden)
            .background(palette.background)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { model.refreshSettingsStatus() }
            .alert("Notifications", isPresented: Binding(
                get: { model.notificationMessage != nil },
                set: { if !$0 { model.notificationMessage = nil } })) {
                    Button("OK", role: .cancel) { model.notificationMessage = nil }
                } message: {
                    Text(model.notificationMessage ?? "")
                }
        }
    }

    private var gateways: some View {
        Section("Gateways") {
            ForEach(model.profiles) { profile in
                NavigationLink {
                    GatewayEditor(profile: profile, apiKey: model.apiKey(for: profile), isNew: false)
                } label: {
                    SettingsStatusLabel(title: profile.name, detail: model.gatewayDetail(profile),
                        online: model.gatewayStatuses[profile.id].map { $0.count != nil }, palette: palette)
                }
            }
            NavigationLink {
                // The address starts empty: whatever is typed is the address.
                GatewayEditor(profile: Profile(name: "", baseURL: ""), apiKey: "", isNew: true)
            } label: {
                Label("Add gateway", systemImage: "plus").foregroundStyle(palette.accent)
            }
        }
        .listRowBackground(palette.background)
    }

    private var environments: some View {
        Section("Environments") {
            ForEach(model.hosts) { host in
                NavigationLink {
                    HostEditor(host: host, secret: model.hostSecret(for: host),
                               passphrase: model.hostPassphrase(for: host), isNew: false)
                } label: {
                    SettingsStatusLabel(title: host.name, detail: model.environmentDetail(host),
                                        online: model.environmentConnected(host), palette: palette)
                }
            }
            NavigationLink {
                HostEditor(host: SSHHost(name: "", host: "", username: ""), secret: "", passphrase: "", isNew: true)
            } label: {
                Label("Add SSH environment", systemImage: "plus").foregroundStyle(palette.accent)
            }
        }
        .listRowBackground(palette.background)
    }

    private var alwaysAllowed: some View {
        Section {
            if model.activeApprovalRules.isEmpty {
                Text("Nothing is always allowed in this chat")
                    .font(palette.small).foregroundStyle(palette.dim)
            }
            ForEach(model.activeApprovalRules) { rule in
                HStack(alignment: .center, spacing: 8) {
                    Text(rule.description).font(palette.monoSmall).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Revoke") { model.revokeApprovalRule(id: rule.id) }
                        .font(palette.small).foregroundStyle(palette.error)
                        .frame(minWidth: 44, minHeight: 44)
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Revoke " + rule.description)
                }
            }
        } header: {
            HStack {
                Text("Always allowed")
                Spacer()
                if !model.activeApprovalRules.isEmpty {
                    Button("Revoke all") { model.revokeAllApprovalRules() }
                        .foregroundStyle(palette.accent)
                        .frame(minHeight: 44)
                }
            }
            .textCase(nil)
        }
        .listRowBackground(palette.background)
    }

    /// What a running task shows outside the app, and whether it goes on there.
    private var notifications: some View {
        let prefs = Prefs.shared
        // Read here, so the section follows the switches.
        let live = prefs.liveActivity
        let keep = prefs.keepAlive
        return Section {
            Toggle(isOn: Binding(
                get: { model.settings.notificationsEnabled ?? false },
                set: { model.setTaskNotifications($0) })) {
                    Text("Task notifications")
                }
                .disabled(model.notificationPermissionPending)
            Toggle("Dynamic Island and Lock Screen", isOn: Binding(
                get: { live }, set: { prefs.setLiveActivity($0) }))
            Toggle("Keep working in the background", isOn: Binding(
                get: { keep }, set: { prefs.setKeepAlive($0) }))
        } header: {
            Text("While a task runs")
        } footer: {
            Text("The Dynamic Island and the Lock Screen show the step the agent is on and how far the plan is. To keep working in the background TermAI plays silence while a task runs; music and calls are not interrupted.")
        }
        .listRowBackground(palette.background)
    }

    /// Light, dark, or whatever iOS is in, and the text size.
    private var appearance: some View {
        Section("Appearance") {
            Picker("Theme", selection: Binding(
                get: { model.appearanceID }, set: { model.setAppearance($0) })) {
                    Text("System").tag(AppModel.autoAppearance)
                    Text("Light").tag(Theme.paper.id)
                    Text("Dark").tag(Theme.dusk.id)
                }
                .tint(palette.faint)
            NavigationLink {
                Form {
                    HStack {
                        Text("Text size")
                        Spacer()
                        Text(textSizeValue).monospacedDigit().foregroundStyle(palette.faint)
                    }
                    Slider(value: Binding(
                        get: { min(1.3, max(0.85, model.settings.textSizeMultiplier ?? 1)) },
                        set: { value in model.update { $0.textSizeMultiplier = value } }), in: 0.85...1.3, step: 0.05)
                        .accessibilityLabel("Text size").accessibilityValue(textSizeValue)
                }
                .navigationTitle("Text size").navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack {
                    Text("Text size")
                    Spacer()
                    Text(textSizeValue).foregroundStyle(palette.faint)
                }
            }
        }
        .listRowBackground(palette.background)
    }

    private var textSizeValue: String {
        "\(Int(((model.settings.textSizeMultiplier ?? 1) * 100).rounded()))%"
    }

    private var agent: some View {
        let prefs = Prefs.shared
        // Read here, so the section follows the switches and the mode chip in the composer.
        let planFirst = prefs.planMode
        let autoBuild = prefs.autoBuild
        let autoCompact = prefs.autoCompact
        return Section {
            Picker("Permissions", selection: Binding(
                get: { model.settings.approvalMode }, set: { model.setApproval($0) })) {
                    Text("Ask before acting").tag(ApprovalMode.ask)
                    Text("Bypass permissions").tag(ApprovalMode.auto)
                }
            Toggle("Plan first", isOn: Binding(
                get: { planFirst }, set: { model.setPlanMode($0) }))
            Toggle("After planning, build by itself", isOn: Binding(
                get: { autoBuild }, set: { prefs.setAutoBuild($0) }))
            Toggle("Compact a full context by itself", isOn: Binding(
                get: { autoCompact }, set: { prefs.setAutoCompact($0) }))
            Toggle("New topics start with the default model", isOn: Binding(
                get: { model.settings.alwaysStartWithDefault ?? false },
                set: { value in model.update { $0.alwaysStartWithDefault = value } }))
            NavigationLink("Memory") {
                MemoryEditor()
            }
            NavigationLink("System prompt") {
                TextEditor(text: binding(\.systemPrompt))
                    .font(palette.mono).padding(8)
                    .navigationTitle("System prompt").navigationBarTitleDisplayMode(.inline)
            }
        } header: {
            Text("Agent")
        } footer: {
            Text("With Plan first the agent only reads and searches until it has a plan, then it switches to building. Memory holds what it should know in every topic.")
        }
        .listRowBackground(palette.background)
    }

    private var connectors: some View {
        Section("Connectors") {
            Button { model.present(.connectors) } label: {
                HStack {
                    Text("Manage connectors").foregroundStyle(palette.text)
                    Spacer()
                    Text(model.connectors.isEmpty ? "None" : "\(model.enabledConnectorCount) of \(model.connectors.count) on")
                        .font(palette.small).foregroundStyle(palette.faint)
                }
            }
        }
        .listRowBackground(palette.background)
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: keyPath] },
                set: { value in model.update { $0[keyPath: keyPath] = value } })
    }
}

private struct SettingsStatusLabel: View {
    let title: String
    let detail: String
    let online: Bool?
    let palette: Palette

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(online == true ? palette.success : palette.faint).frame(width: 6, height: 6)
            Text(title).font(palette.font).lineLimit(1)
            Spacer(minLength: 8)
            Text(detail).font(palette.small).foregroundStyle(palette.faint)
                .lineLimit(1).multilineTextAlignment(.trailing).layoutPriority(-1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One gateway, laid out like a desktop app's third-party inference settings.
private struct GatewayEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var profile: Profile
    @State var apiKey: String
    let isNew: Bool
    @State private var modelsText = ""
    @State private var contextText = ""
    @State private var timeoutText = ""
    @State private var maxTokensText = ""
    @State private var headers: [HeaderRow] = []
    @State private var loaded = false
    @State private var showKey = false
    @State private var isFetching = false
    @State private var fetchMessage: String?

    struct HeaderRow: Identifiable {
        let id = UUID()
        var name: String
        var value: String
    }

    private var modelIDs: [String] {
        var seen = Set<String>()
        return modelsText.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// What the default-model picker can offer: the list, or what discovery found.
    private var candidates: [String] { modelIDs.isEmpty ? (profile.discoveredModels ?? []) : modelIDs }

    private var cleanHeaders: [HTTPHeader] {
        headers.map { HTTPHeader(name: $0.name.trimmingCharacters(in: .whitespaces), value: $0.value.trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.name.isEmpty }
    }

    /// The address as it is saved and used: `https://` is put in front when none is typed.
    private var address: String { AppModel.normalizedBaseURL(profile.baseURL) }

    private var canSave: Bool {
        !profile.name.trimmingCharacters(in: .whitespaces).isEmpty && URL(string: address)?.host != nil
    }

    /// The gateway as the form has it now: what Save stores and what a model test talks to.
    private var draft: Profile {
        var saved = profile
        saved.name = saved.name.trimmingCharacters(in: .whitespaces)
        saved.baseURL = address
        saved.models = modelIDs
        saved.contextWindow = Profile.parseContextWindow(contextText)
        saved.idleTimeout = Double(timeoutText.trimmingCharacters(in: .whitespaces)).flatMap { $0 >= 5 ? $0 : nil }
        saved.maxTokens = Int(maxTokensText.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
        let list = cleanHeaders
        saved.headers = list.isEmpty ? nil : list
        if let chosen = saved.defaultModel, !saved.pickerModels.contains(chosen) { saved.defaultModel = nil }
        return saved
    }

    var body: some View {
        Form {
            Section {
                TextField("Name, e.g. openrouter", text: $profile.name)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("API format", selection: Binding(
                    get: { profile.format },
                    set: { profile.apiFormat = $0 })) {
                    ForEach(APIFormat.allCases, id: \.self) { format in
                        Text(format.title).tag(format)
                    }
                }
                LabeledContent("Credential kind", value: "Static API key")
                TextField("Base URL, e.g. llm-gateway.example.com/v1", text: $profile.baseURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                HStack {
                    Group {
                        if showKey {
                            TextField("API key", text: $apiKey)
                        } else {
                            SecureField("API key", text: $apiKey)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    Button {
                        showKey.toggle()
                    } label: {
                        Image(systemName: showKey ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(showKey ? "Hide key" : "Show key")
                }
                Picker("Auth scheme", selection: Binding(
                    get: { profile.auth },
                    set: { profile.authScheme = $0 })) {
                    ForEach(AuthScheme.allCases, id: \.self) { scheme in
                        Text(scheme.title).tag(scheme)
                    }
                }
            } header: {
                Text("Gateway credentials")
            } footer: {
                Text("Type the address as it is. If it has no scheme, https:// is put in front when it is saved.")
            }

            Section {
                ForEach($headers) { $row in
                    HStack {
                        TextField("Header", text: $row.name)
                        TextField("Value", text: $row.value)
                    }
                    .font(.system(.callout, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                .onDelete { headers.remove(atOffsets: $0) }
                Button {
                    headers.append(HeaderRow(name: "", value: ""))
                } label: {
                    Label("Add header", systemImage: "plus")
                }
            } header: {
                Text("Custom headers")
            }

            Section {
                HStack {
                    Text("Stream idle timeout")
                    Spacer()
                    TextField("300", text: $timeoutText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    Text("s").foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Model discovery", isOn: Binding(
                    get: { profile.discoverModels ?? true },
                    set: { profile.discoverModels = $0 }))
                TextEditor(text: $modelsText)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 110)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    fetchModels()
                } label: {
                    HStack {
                        Text("Fetch from gateway")
                        if isFetching {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isFetching || !canSave)
                if let fetchMessage {
                    Text(fetchMessage).font(.caption).foregroundStyle(.secondary)
                }
                // One short request to every model: which ones answer, and how fast.
                NavigationLink {
                    ModelTestView(profile: draft, apiKey: apiKey, models: candidates,
                                  pick: { id in profile.defaultModel = id })
                } label: {
                    HStack {
                        Text("Test models")
                        Spacer()
                        Text(candidates.isEmpty ? "fetch the list first" : "\(candidates.count)")
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(candidates.isEmpty || !canSave)
            } header: {
                Text("Models")
            }

            Section {
                if !candidates.isEmpty {
                    Picker("Default model", selection: Binding(
                        get: { profile.defaultModel.flatMap { candidates.contains($0) ? $0 : nil } ?? candidates[0] },
                        set: { profile.defaultModel = $0 })) {
                        ForEach(candidates, id: \.self) { Text($0).tag($0) }
                    }
                }
                Picker("Default effort", selection: Binding(
                    get: { profile.defaultEffort },
                    set: { profile.defaultEffort = $0 })) {
                    Text("Auto").tag(Effort?.none)
                    ForEach(Effort.allCases, id: \.self) { effort in
                        Text(effort.title).tag(Effort?.some(effort))
                    }
                }
                TextField("Context window, e.g. 200k", text: $contextText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if profile.format == .anthropic {
                    TextField("Max output tokens, default 32000", text: $maxTokensText)
                        .keyboardType(.numberPad)
                }
            }

            if !isNew {
                Section {
                    Button("Delete gateway", role: .destructive) {
                        model.deleteProfile(profile)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "New gateway" : profile.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(!canSave)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            modelsText = profile.models.joined(separator: "\n")
            contextText = profile.contextWindow.map { String($0) } ?? ""
            timeoutText = profile.idleTimeout.map { String(Int($0)) } ?? ""
            maxTokensText = profile.maxTokens.map { String($0) } ?? ""
            headers = (profile.headers ?? []).map { HeaderRow(name: $0.name, value: $0.value) }
        }
    }

    private func save() {
        model.saveProfile(draft, apiKey: apiKey)
        dismiss()
    }

    private func fetchModels() {
        guard !model.isDemoMode else { fetchMessage = "Demo mode is offline"; return }
        isFetching = true
        fetchMessage = nil
        let baseURL = address
        let key = apiKey
        let scheme = profile.auth
        let format = profile.format
        let extra = cleanHeaders
        let keepList = !modelIDs.isEmpty
        Task {
            do {
                let fetched = try await OpenAIClient().listModels(baseURL: baseURL, apiKey: key, authScheme: scheme,
                                                                  headers: extra, format: format)
                profile.discoveredModels = fetched
                if keepList {
                    let existing = Set(modelIDs)
                    let added = fetched.filter { !existing.contains($0) }
                    modelsText = (modelIDs + added).joined(separator: "\n")
                    fetchMessage = "\(fetched.count) models found, \(added.count) added to the list."
                } else {
                    fetchMessage = "\(fetched.count) models found."
                }
            } catch {
                fetchMessage = "Failed: \(error.localizedDescription)"
            }
            isFetching = false
        }
    }
}

struct HostEditor: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss
    @State var host: SSHHost
    @State var secret: String
    @State var passphrase: String
    let isNew: Bool

    private var canSave: Bool {
        ![host.name, host.host, host.username].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
            && (1...65_535).contains(host.port)
    }

    var body: some View {
        Form {
            Section("Server") {
                TextField("Name, e.g. web1", text: $host.name)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Hostname or IP", text: $host.host)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Port", value: $host.port, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                TextField("Username", text: $host.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }

            Section {
                TextField("~/app or /srv/app", text: Binding(
                    get: { host.workingDirectory ?? "" },
                    set: { host.workingDirectory = $0.isEmpty ? nil : $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Project folder")
            }

            Section {
                Picker("Method", selection: $host.auth) {
                    Text("Password").tag(SSHHost.Auth.password)
                    Text("Private key").tag(SSHHost.Auth.privateKey)
                }
                .pickerStyle(.segmented)
                .onChange(of: host.auth) {
                    secret = ""
                    passphrase = ""
                }
                if host.auth == .password {
                    SecureField("Password", text: $secret)
                } else {
                    TextEditor(text: $secret)
                        .font(.system(.caption2, design: .monospaced))
                        .frame(minHeight: 120)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Passphrase (if the key has one)", text: $passphrase)
                }
            } header: {
                Text("Authentication")
            }

            if let key = host.trustedHostKey {
                Section {
                    Text(SSHKeys.fingerprint(ofOpenSSHKey: key)).font(.system(.caption, design: .monospaced))
                    Button("Forget host key", role: .destructive) { host.trustedHostKey = nil }
                } header: {
                    Text("Trusted host key")
                }
            }

            if !isNew {
                Section {
                    Button("Delete environment", role: .destructive) {
                        model.deleteHost(host)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "New SSH environment" : host.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var saved = host
                    saved.name = saved.name.trimmingCharacters(in: .whitespaces)
                    saved.host = saved.host.trimmingCharacters(in: .whitespaces)
                    saved.username = saved.username.trimmingCharacters(in: .whitespaces)
                    saved.workingDirectory = saved.workingDirectory?.trimmingCharacters(in: .whitespaces)
                    if saved.workingDirectory?.isEmpty == true { saved.workingDirectory = nil }
                    model.saveHost(saved, secret: secret, passphrase: passphrase)
                    if isNew { model.selectHost(saved.id) }
                    dismiss()
                }
                .disabled(!canSave)
            }
        }
    }
}
