import SwiftUI
import TermCore
import TermSSH
import WebKit

/// A web app running on the SSH environment, opened in the app: a port on the server (`localhost:3000`) is
/// forwarded over SSH to a port on this iPhone, and a browser view loads it. What the agent started on the
/// server can be looked at and clicked through, as on a computer.
@MainActor
@Observable
final class PreviewController {
    enum Status: Equatable {
        case idle
        case connecting
        case open
        case failed(String)
    }

    let hostID: UUID
    let hostName: String
    var status: Status = .idle
    var port: Int?
    /// Ports the server listens on, from `ss` or `netstat`.
    var listening: [Int] = []
    var path = "/"
    var pageTitle = ""
    var canGoBack = false
    var canGoForward = false
    var loading = false
    @ObservationIgnored var connection: SSHConnection?
    @ObservationIgnored var forward: SSHPortForward?
    @ObservationIgnored let webView: WKWebView

    init(host: SSHHost) {
        hostID = host.id
        hostName = host.name
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = true
    }

    static let commonPorts = [3000, 5173, 8000, 8080, 4200, 5000]

    /// Connects once, lists the ports in use, and opens `port` (or the first one listening).
    func open(port wanted: Int?, model: AppModel) {
        guard let host = model.hosts.first(where: { $0.id == hostID }) else {
            status = .failed("The environment is gone.")
            return
        }
        if model.isDemoMode {
            listening = [3000, 8000]
            port = wanted ?? 8000
            status = .open
            webView.loadHTMLString(Self.demoPage, baseURL: URL(string: "http://127.0.0.1/"))
            pageTitle = "API status"
            return
        }
        status = .connecting
        Task {
            do {
                let connection: SSHConnection
                if let existing = self.connection, existing.isConnected {
                    connection = existing
                } else {
                    connection = try await model.openDedicatedConnection(to: host)
                    self.connection = connection
                }
                let found = await Self.listeningPorts(on: connection)
                listening = found
                guard let target = wanted ?? found.first(where: { Self.commonPorts.contains($0) }) ?? found.first else {
                    status = .failed("Nothing listens on \(hostName) yet. Start the app there (or ask the agent to), then refresh.")
                    return
                }
                if let old = forward { await old.close() }
                let next = try await connection.forwardLocalPort(toHost: "localhost", port: target)
                forward = next
                port = target
                status = .open
                load(path: path)
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }

    func load(path newPath: String) {
        guard let forward else { return }
        var clean = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.hasPrefix("/") { clean = "/" + clean }
        path = clean
        guard let url = URL(string: "http://127.0.0.1:\(forward.localPort)\(clean)") else { return }
        webView.load(URLRequest(url: url))
    }

    /// The page's path without the local port, for the address field.
    func syncFromWebView() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        loading = webView.isLoading
        pageTitle = webView.title ?? ""
        if let url = webView.url, url.host == "127.0.0.1" {
            var shown = url.path.isEmpty ? "/" : url.path
            if let query = url.query, !query.isEmpty { shown += "?" + query }
            path = shown
        }
    }

    func close() {
        let forward = self.forward
        let connection = self.connection
        self.forward = nil
        self.connection = nil
        status = .idle
        Task {
            await forward?.close()
            await connection?.close()
        }
    }

    private static func listeningPorts(on connection: SSHConnection) async -> [Int] {
        let output = OutputBox()
        _ = try? await connection.run(command: ListeningPorts.command, timeout: 10) { output.append($0) }
        return ListeningPorts.parse(output.text)
    }

    static let demoPage = """
    <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><title>API status</title>
    <style>body{font:16px -apple-system,sans-serif;margin:24px;color:#1f1e1d;background:#fff}
    h1{font-size:22px}code{background:#f0eee6;padding:2px 6px;border-radius:6px}
    .ok{color:#3f7d4a;font-weight:600}li{margin:8px 0}</style></head>
    <body><h1>app · API</h1><p>Status: <span class="ok">healthy</span></p>
    <ul><li><code>GET /health</code> → {"ok": true}</li><li><code>GET /users</code> → 12 users</li>
    <li><code>POST /login</code> → rate limited, 5/min</li></ul></body></html>
    """
}

/// Collects a command's output from the SSH callback.
private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""

    func append(_ chunk: String) {
        lock.lock()
        buffer += chunk
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }
}

/// The browser view; the controller keeps it, so the page stays as it was when the screen opens again.
struct PreviewWebView: UIViewRepresentable {
    let controller: PreviewController

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeUIView(context: Context) -> WKWebView {
        controller.webView.navigationDelegate = context.coordinator
        return controller.webView
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let controller: PreviewController

        init(controller: PreviewController) {
            self.controller = controller
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            MainActor.assumeIsolated { controller.syncFromWebView() }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            MainActor.assumeIsolated { controller.syncFromWebView() }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            MainActor.assumeIsolated { controller.syncFromWebView() }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            MainActor.assumeIsolated {
                controller.syncFromWebView()
                let code = (error as NSError).code
                if code != NSURLErrorCancelled {
                    controller.status = .failed("Could not load the page: \(error.localizedDescription)")
                }
            }
        }
    }
}

/// The preview, full screen over the chat: the page, and a bar with the port, the address and reload.
struct PreviewScreen: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss
    @State var address = ""
    @FocusState var addressFocused: Bool

    var body: some View {
        let palette = model.palette
        if let controller = model.previewController {
            VStack(spacing: 0) {
                bar(controller, palette: palette)
                ZStack {
                    PreviewWebView(controller: controller)
                        .opacity(controller.status == .open ? 1 : 0)
                    switch controller.status {
                    case .idle, .connecting:
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Connecting to \(controller.hostName)…")
                                .font(palette.small).foregroundStyle(palette.dim)
                        }
                    case .failed(let message):
                        failed(controller, message: message, palette: palette)
                    case .open:
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(palette.background.ignoresSafeArea())
            .onAppear {
                if controller.status == .idle { controller.open(port: controller.port, model: model) }
                address = controller.path
            }
            .onChange(of: controller.path) { _, path in
                if !addressFocused { address = path }
            }
        }
    }

    private func bar(_ controller: PreviewController, palette: Palette) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 2) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Close preview")
                portMenu(controller, palette: palette)
                HStack(spacing: 6) {
                    if controller.loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "lock.open").font(.system(size: 11)).foregroundStyle(palette.faint)
                    }
                    TextField("/", text: $address)
                        .font(palette.small.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .focused($addressFocused)
                        .onSubmit { controller.load(path: address) }
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(palette.surface, in: Capsule())
                Button {
                    if controller.status == .open { controller.webView.reload() } else { controller.open(port: controller.port, model: model) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Reload")
            }
            .foregroundStyle(palette.text)
            if controller.canGoBack || controller.canGoForward {
                HStack(spacing: 20) {
                    Button { controller.webView.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!controller.canGoBack)
                        .accessibilityLabel("Back")
                    Button { controller.webView.goForward() } label: { Image(systemName: "chevron.right") }
                        .disabled(!controller.canGoForward)
                        .accessibilityLabel("Forward")
                    Text(controller.pageTitle).font(palette.small).foregroundStyle(palette.faint).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.text)
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .background(palette.background)
    }

    private func portMenu(_ controller: PreviewController, palette: Palette) -> some View {
        Menu {
            if !controller.listening.isEmpty {
                Section("Listening on \(controller.hostName)") {
                    ForEach(controller.listening, id: \.self) { port in
                        Button {
                            controller.open(port: port, model: model)
                        } label: {
                            if port == controller.port {
                                Label(":\(port)", systemImage: "checkmark")
                            } else {
                                Text(":\(port)")
                            }
                        }
                    }
                }
            }
            Section("Common ports") {
                ForEach(PreviewController.commonPorts.filter { !controller.listening.contains($0) }, id: \.self) { port in
                    Button(":\(port)") { controller.open(port: port, model: model) }
                }
            }
            Button {
                controller.open(port: controller.port, model: model)
            } label: {
                Label("Look for ports again", systemImage: "arrow.clockwise")
            }
        } label: {
            HStack(spacing: 3) {
                Text(controller.port.map { "\(controller.hostName):\($0)" } ?? controller.hostName)
                    .font(palette.small.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(palette.text)
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Port")
    }

    private func failed(_ controller: PreviewController, message: String, palette: Palette) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "network.slash").font(.system(size: 30)).foregroundStyle(palette.faint)
            Text(message)
                .font(palette.small)
                .foregroundStyle(palette.dim)
                .multilineTextAlignment(.center)
            Button {
                controller.open(port: controller.port, model: model)
            } label: {
                Text("Try again")
                    .font(palette.bold)
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 44)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(32)
        .frame(maxWidth: 420)
    }
}

@MainActor
extension AppModel {
    /// Opens the preview of a web app on the chat's SSH environment.
    func openPreview(port: Int? = nil) {
        closeMenu()
        guard let host = activeHost else {
            composerNotice = ComposerNotice(text: "The preview opens a port on a server: pick an SSH environment in the header first.", isError: true)
            return
        }
        if let controller = previewController, controller.hostID != host.id {
            controller.close()
            previewController = nil
        }
        let controller = previewController ?? PreviewController(host: host)
        previewController = controller
        if let port, port != controller.port {
            controller.port = port
            controller.status = .idle
        }
        presentCover(.preview)
    }
}
