import SwiftUI
import TermCore
import UIKit

@main
@MainActor
struct TermAIApp: App {
    @UIApplicationDelegateAdaptor(TermAIApplicationDelegate.self) private var applicationDelegate
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel()
        // The automatic appearance is right from the first frame: light or dark, as iOS is.
        model.systemDark = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        // One chat: the app opens where it was left, not on a new chat.
        model.restoreChat()
        _model = State(initialValue: model)
        // Attach before launch callbacks: a background notification action may never show a window.
        ApprovalNotificationDelegate.shared.attach(model)
        // A Live Activity cannot outlive the run it showed.
        RunActivityController.shared.endStale()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { model.saveSessionNow() }
                    if phase == .background { model.commitPendingChatDeletions() }
                    if phase == .active {
                        model.connectionRevision += 1
                        // A window iOS has rebuilt takes the chosen appearance again.
                        model.applyAppearance()
                        // A call or another app may have stopped the silent audio that keeps a run going.
                        if model.isRunning, Prefs.shared.keepAlive { BackgroundKeepAlive.shared.start() }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIContentSizeCategory.didChangeNotification)) { _ in
                    model.contentSizeCategory = UIApplication.shared.preferredContentSizeCategory
                }
                .onReceive(NotificationCenter.default.publisher(for: .keychainWriteFailed)) { notification in
                    model.fail(notification.userInfo?["message"] as? String ?? "Could not save credential")
                }
        }
        .commands { AppCommands(model: model) }
    }
}

/// Shortcuts for a hardware keyboard (iPad, or an iPhone with a keyboard): holding ⌘ lists them.
@MainActor
struct AppCommands: SwiftUI.Commands {
    let model: AppModel

    var body: some SwiftUI.Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") { model.newChat() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(model.isRunning)
            Button("Chats") { model.showChats() }
                .keyboardShortcut("k", modifiers: .command)
        }
        CommandMenu("Agent") {
            Button("Send") { model.submit() }
                .keyboardShortcut(.return, modifiers: .command)
            Button("Stop") { model.cancel() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!model.isRunning)
            Button("New Topic") { model.newSession() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.isRunning)
            Button("Edit Last Message") { model.editLastPrompt() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(model.isRunning)
            Divider()
            Button("Allow") { model.resolveApproval(.allow) }
                .keyboardShortcut("y", modifiers: .command)
                .disabled(model.pendingApproval == nil)
            Button("Deny") { model.resolveApproval(.deny) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(model.pendingApproval == nil)
        }
        CommandMenu("Go") {
            Button("Menu") { model.toggleMenu() }
                .keyboardShortcut("0", modifiers: .command)
            Button("Files") { model.sheet = .files }
                .keyboardShortcut("o", modifiers: .command)
            Button("Changes") { model.sheet = .changes }
                .keyboardShortcut("d", modifiers: [.command, .option])
            Button("Terminal") { model.openTerminal() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(model.activeHost == nil)
            Button("Preview") { model.openPreview() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.activeHost == nil)
            Button("Connectors") { model.sheet = .connectors }
            Button("Settings") { model.sheet = .settings }
                .keyboardShortcut(",", modifiers: .command)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

/// SwiftUI colours and fonts for the active theme.
struct Palette {
    let theme: Theme
    let fontSize: Double
    var textScale: Double = 1
    var contentSizeCategory: UIContentSizeCategory = .large

    var background: Color { Color(hex: theme.background) }
    var text: Color { Color(hex: theme.text) }
    var dim: Color { Color(hex: theme.dim) }
    /// The third text level: timestamps, finished plan steps, hints.
    var faint: Color { theme.faint.map { Color(hex: $0) } ?? dim.opacity(0.7) }
    var accent: Color { Color(hex: theme.accent) }
    /// Text and icons on an accent fill.
    var onAccent: Color { theme.onAccent.map { Color(hex: $0) } ?? (theme.isDark ? background : Color.white) }
    var error: Color { Color(hex: theme.error) }
    /// Warm warning text with sufficient contrast on light themes too.
    var warning: Color { theme.isDark ? .orange : Color(hex: 0x995100) }
    var success: Color { Color(hex: theme.success) }
    var code: Color { Color(hex: theme.codeBackground) }
    var sidebar: Color { Color(hex: theme.sidebar ?? theme.codeBackground) }
    /// A neutral raised surface for chips and starter rows: a tone off the background, no accent tint.
    var surface: Color { text.opacity(theme.isDark ? 0.08 : 0.06) }
    /// The user's message bubble.
    var bubble: Color { theme.bubble.map { Color(hex: $0) } ?? surface }
    /// Soft accent light behind the chat.
    var ambient: Bool { theme.ambient }

    /// The chat themes keep the monospaced face for code and tool output only.
    var monospaced: Bool { theme.monospacedUI }
    private var design: Font.Design { monospaced ? .monospaced : .default }

    /// UIKit metrics use the live system category; the in-app multiplier is applied first.
    /// All faces, including code, retain their design while growing with Dynamic Type.
    private func scaled(_ points: Double, weight: Font.Weight = .regular,
                        design: Font.Design? = nil) -> Font {
        let base = points * min(1.3, max(0.85, textScale))
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let size = UIFontMetrics.default.scaledValue(for: CGFloat(base), compatibleWith: traits)
        return .system(size: size, weight: weight, design: design ?? self.design)
    }

    var font: Font { scaled(fontSize) }
    var small: Font { scaled(max(fontSize - 2, 9)) }
    var bold: Font { scaled(fontSize, weight: .semibold) }
    var mono: Font { monospaced ? font : scaled(max(fontSize - 2, 9), design: .monospaced) }
    var monoSmall: Font { monospaced ? small : scaled(max(fontSize - 3, 9), design: .monospaced) }
    var chip: Font { scaled(13) }
    var title: Font { monospaced ? bold : scaled(16, weight: .semibold) }
    var greeting: Font { monospaced ? scaled(24, weight: .semibold, design: .monospaced) : scaled(30, design: .serif) }
    /// What the user writes: the message bubble and the input.
    var message: Font { scaled(max(fontSize, 16)) }
    /// The reading face. Answers are set in a serif, like a page; the interface stays in the system face.
    var reading: Font { monospaced ? font : scaled(17, design: .serif) }
    /// The app's name in the menu.
    var wordmark: Font { scaled(22, weight: .semibold, design: .serif) }
    /// A screen's own title: the folder in Files.
    var display: Font { scaled(26, weight: .semibold, design: .serif) }

    /// Headings inside an answer.
    func heading(_ level: Int) -> Font {
        if monospaced { return bold }
        switch level {
        case 1: return scaled(23, weight: .semibold, design: .serif)
        case 2: return scaled(20, weight: .semibold, design: .serif)
        default: return scaled(17, weight: .semibold, design: .serif)
        }
    }
}
