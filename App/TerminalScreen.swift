import SwiftTerm
import SwiftUI
import TermCore
import TermSSH
import UIKit

/// A real terminal on the SSH environment: a login shell on a pseudo-terminal, drawn by SwiftTerm, so vim,
/// htop, less, tmux and interactive git work as they do on a computer. The key row over the keyboard has
/// esc, ctrl, tab and the arrows; a hardware keyboard works as is.
///
/// The shell keeps running when the screen is closed and is there again when it opens, until it exits or
/// the environment changes. It has a connection of its own, apart from the agent's.
@MainActor
@Observable
final class TerminalController: TerminalViewDelegate {
    enum Status: Equatable {
        case idle
        case connecting
        case connected
        case ended(String)
    }

    var status: Status = .idle
    /// What the shell set as the window title (`user@host: ~/app`), or the environment's name.
    var title: String
    let hostID: UUID?
    let hostName: String
    let view: TerminalView
    @ObservationIgnored var connection: SSHConnection?
    @ObservationIgnored var session: SSHTerminalSession?
    @ObservationIgnored var fontSize: CGFloat
    /// A command from `!vim notes.txt` in the chat, typed into the shell once it is open.
    @ObservationIgnored var pendingCommand: String?
    /// Which shell is current: the end of an older one (after Reconnect) must not end the new one.
    @ObservationIgnored var generation = UUID()

    static let fontKey = "terminal.fontSize"

    init(host: SSHHost?) {
        hostID = host?.id
        hostName = host?.name ?? "This iPhone"
        title = host?.name ?? "Terminal"
        let stored = UserDefaults.standard.double(forKey: Self.fontKey)
        fontSize = stored >= 9 ? CGFloat(stored) : 13
        view = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600),
                            font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular))
        view.terminalDelegate = self
        Self.style(view)
    }

    /// Warm charcoal in both looks: the colours programs expect from a terminal read best on dark.
    static let background = UIColor(red: 0x1D / 255, green: 0x1C / 255, blue: 0x1A / 255, alpha: 1)

    private static func style(_ view: TerminalView) {
        view.nativeBackgroundColor = background
        view.nativeForegroundColor = UIColor(red: 0xF3 / 255, green: 0xF1 / 255, blue: 0xEA / 255, alpha: 1)
        view.caretColor = UIColor(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)
        view.selectedTextBackgroundColor = UIColor(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 0.35)
        view.keyboardAppearance = .dark
        view.backgroundColor = background
        view.installColors(ansi.map { hex in
            SwiftTerm.Color(red: UInt16((hex >> 16) & 0xFF) * 257, green: UInt16((hex >> 8) & 0xFF) * 257,
                            blue: UInt16(hex & 0xFF) * 257)
        })
    }

    /// The 16 ANSI colours, warm and bright enough on the charcoal: the stock blue is hard to read on it.
    static let ansi: [UInt32] = [
        0x3A3835, 0xE06C5A, 0x8FBF6A, 0xE2B45C, 0x7AA7E0, 0xC99AD8, 0x6FC2BC, 0xD9D5CC,
        0x6B6760, 0xF08A78, 0xA9D785, 0xF0CA78, 0x9CC0F0, 0xDDB4EA, 0x8FD8D2, 0xF7F5EF,
    ]

    var isLive: Bool { status == .connecting || status == .connected }

    // MARK: Session

    func start(model: AppModel) {
        guard !isLive else { return }
        guard let host = model.hosts.first(where: { $0.id == hostID }) else {
            status = .ended("Pick an SSH environment for the terminal.")
            return
        }
        if model.isDemoMode {
            feedDemo(host: host)
            return
        }
        status = .connecting
        let current = UUID()
        generation = current
        view.feed(text: "\u{1B}[2mConnecting to \(host.address)…\u{1B}[0m\r\n")
        Task { @MainActor in
            do {
                let connection = try await model.openDedicatedConnection(to: host)
                guard generation == current else {
                    await connection.close()
                    return
                }
                self.connection = connection
                let terminal = view.getTerminal()
                session = connection.openTerminal(
                    cols: terminal.cols, rows: terminal.rows, directory: host.workingDirectory,
                    onOutput: { [weak self] bytes in
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated { self?.view.feed(byteArray: bytes[...]) }
                        }
                    },
                    onExit: { [weak self] error in
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated {
                                guard let self, self.generation == current else { return }
                                self.ended(error)
                            }
                        }
                    })
                status = .connected
                runPendingCommand()
            } catch {
                if generation == current { ended(error) }
            }
        }
    }

    func ended(_ error: Error?) {
        guard status != .idle else { return }
        let message = error.map { "Disconnected: \($0.localizedDescription)" } ?? "The shell ended."
        view.feed(text: "\r\n\u{1B}[2m[\(message)]\u{1B}[0m\r\n")
        status = .ended(message)
        session = nil
        let old = connection
        connection = nil
        Task { await old?.close() }
    }

    /// Ends the shell and its connection.
    func stop() {
        generation = UUID()
        session?.close()
        session = nil
        let old = connection
        connection = nil
        status = .idle
        Task { await old?.close() }
    }

    func restart(model: AppModel) {
        stop()
        view.feed(text: "\u{1B}[2J\u{1B}[H")
        start(model: model)
    }

    func runPendingCommand() {
        guard let command = pendingCommand, let session else { return }
        pendingCommand = nil
        session.write(command + "\n")
    }

    /// Text typed somewhere else (a snippet button, paste): sent as if typed.
    func send(_ text: String) {
        session?.write(text)
    }

    func setFontSize(_ size: CGFloat) {
        let clamped = min(24, max(9, size))
        fontSize = clamped
        UserDefaults.standard.set(Double(clamped), forKey: Self.fontKey)
        view.font = UIFont.monospacedSystemFont(ofSize: clamped, weight: .regular)
    }

    /// Screenshot mode: a shell as it looks after a few commands.
    private func feedDemo(host: SSHHost) {
        status = .connected
        let prompt = "\u{1B}[32mdeploy@web1\u{1B}[0m:\u{1B}[34m~/app\u{1B}[0m$ "
        let lines = [
            prompt + "git status -sb",
            "## main...origin/main [ahead 1]",
            " \u{1B}[31mM\u{1B}[0m config.py",
            " \u{1B}[31mM\u{1B}[0m .env",
            prompt + "systemctl status app --no-pager | head -3",
            "\u{1B}[32m●\u{1B}[0m app.service - API server",
            "     Loaded: loaded (/etc/systemd/system/app.service; enabled)",
            "     Active: \u{1B}[1;32mactive (running)\u{1B}[0m since Sun 2026-12-13 14:02:11 UTC; 3min ago",
            prompt + "curl -s localhost:8000/health",
            "{\"ok\": true}",
            prompt,
        ]
        view.feed(text: lines.joined(separator: "\r\n"))
        title = "\(host.username)@\(host.name): ~/app"
    }

    // MARK: TerminalViewDelegate (SwiftTerm calls these on the main thread)

    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated { session?.resize(cols: newCols, rows: newRows) }
    }

    nonisolated func setTerminalTitle(source: TerminalView, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        MainActor.assumeIsolated { self.title = trimmed.isEmpty ? hostName : trimmed }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        MainActor.assumeIsolated { session?.write(bytes) }
    }

    nonisolated func scrolled(source: TerminalView, position: Double) {}

    nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return }
        MainActor.assumeIsolated { UIApplication.shared.open(url) }
    }

    nonisolated func clipboardCopy(source: TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8) else { return }
        MainActor.assumeIsolated { UIPasteboard.general.string = text }
    }

    nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    nonisolated func bell(source: TerminalView) {
        MainActor.assumeIsolated { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }
}

/// SwiftTerm's view in SwiftUI. The view is owned by the controller, so the screen can close and open again
/// without losing what the terminal shows.
struct TerminalHostView: UIViewRepresentable {
    let controller: TerminalController

    func makeUIView(context: Context) -> TerminalView {
        controller.view
    }

    func updateUIView(_ view: TerminalView, context: Context) {}
}

/// The terminal, full screen over the chat.
struct TerminalScreen: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss

    var body: some View {
        let palette = model.palette
        if let controller = model.terminalController {
            VStack(spacing: 0) {
                bar(controller, palette: palette)
                ZStack {
                    SwiftUI.Color(uiColor: TerminalController.background).ignoresSafeArea(edges: .bottom)
                    TerminalHostView(controller: controller)
                        .padding(.horizontal, 10)
                    if case .ended(let message) = controller.status {
                        ended(controller, message: message, palette: palette)
                    }
                }
            }
            .background(SwiftUI.Color(uiColor: TerminalController.background).ignoresSafeArea())
            .preferredColorScheme(.dark)
            .onAppear {
                controller.start(model: model)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    _ = controller.view.becomeFirstResponder()
                }
            }
        } else {
            ContentUnavailableView {
                Label("No SSH environment", systemImage: "terminal")
            } description: {
                Text("The terminal runs on a server. Add an SSH environment in Settings, then pick it in the chat's header.")
            } actions: {
                Button("Close") { dismiss() }
            }
        }
    }

    private func bar(_ controller: TerminalController, palette: Palette) -> some View {
        HStack(spacing: 4) {
            Button {
                Keyboard.hide()
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close terminal")
            VStack(spacing: 1) {
                Text(controller.title)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 4) {
                    Circle()
                        .fill(controller.status == .connected ? SwiftUI.Color.green : SwiftUI.Color.gray)
                        .frame(width: 6, height: 6)
                    Text(statusText(controller))
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            Menu {
                Button {
                    model.askAboutTerminal()
                } label: {
                    Label("Ask the agent about the screen", systemImage: "bubble.left.and.text.bubble.right")
                }
                Button {
                    if let text = UIPasteboard.general.string { controller.send(text) }
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                .disabled(!UIPasteboard.general.hasStrings)
                Section("Text size") {
                    Button {
                        controller.setFontSize(controller.fontSize + 1)
                    } label: {
                        Label("Larger", systemImage: "textformat.size.larger")
                    }
                    Button {
                        controller.setFontSize(controller.fontSize - 1)
                    } label: {
                        Label("Smaller", systemImage: "textformat.size.smaller")
                    }
                }
                Section {
                    Button {
                        controller.restart(model: model)
                    } label: {
                        Label("Reconnect", systemImage: "arrow.clockwise")
                    }
                    Button(role: .destructive) {
                        controller.stop()
                        model.terminalController = nil
                        dismiss()
                    } label: {
                        Label("End session", systemImage: "xmark.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Terminal actions")
        }
        .foregroundStyle(SwiftUI.Color(white: 0.92))
        .padding(.horizontal, 6)
        .background(SwiftUI.Color(uiColor: TerminalController.background))
    }

    private func statusText(_ controller: TerminalController) -> String {
        switch controller.status {
        case .idle: return controller.hostName
        case .connecting: return "Connecting to \(controller.hostName)…"
        case .connected: return controller.hostName
        case .ended: return "Not connected"
        }
    }

    private func ended(_ controller: TerminalController, message: String, palette: Palette) -> some View {
        VStack(spacing: 12) {
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(SwiftUI.Color(white: 0.85))
                .multilineTextAlignment(.center)
            Button {
                controller.restart(model: model)
            } label: {
                Text("Reconnect")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 44)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .background(SwiftUI.Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(24)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

extension AppModel {
    /// Opens the terminal on the chat's SSH environment. A shell already running there is shown again; on
    /// another environment the old shell ends and a new one starts.
    func openTerminal(running command: String? = nil) {
        closeMenu()
        guard let host = activeHost else {
            composerNotice = ComposerNotice(text: "The terminal runs on a server: pick an SSH environment in the header first.", isError: true)
            return
        }
        if let controller = terminalController, controller.hostID != host.id {
            controller.stop()
            terminalController = nil
        }
        if terminalController == nil {
            terminalController = TerminalController(host: host)
        }
        if let command, let controller = terminalController {
            // Typed once the shell is up: the session queues input until then.
            controller.pendingCommand = command
            controller.runPendingCommand()
        }
        presentCover(.terminal)
    }

    /// The screen's text goes to the chat as an attachment-like quote, so the agent can read it.
    func askAboutTerminal() {
        guard let controller = terminalController else { return }
        let terminal = controller.view.getTerminal()
        var lines: [String] = []
        for row in 0..<terminal.rows {
            guard let line = terminal.getLine(row: row) else { continue }
            lines.append(line.translateToString(trimRight: true))
        }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        let screen = lines.joined(separator: "\n")
        cover = nil
        input = "About this terminal output on \(controller.hostName):\n```\n\(screen)\n```\n"
    }
}
