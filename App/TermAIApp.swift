import SwiftUI
import TermCore

@main
struct TermAIApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { model.saveSessionNow() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .keychainWriteFailed)) { notification in
                    model.fail(notification.userInfo?["message"] as? String ?? "Could not save credential")
                }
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

    var background: Color { Color(hex: theme.background) }
    var text: Color { Color(hex: theme.text) }
    var dim: Color { Color(hex: theme.dim) }
    /// The third text level: timestamps, finished plan steps, hints.
    var faint: Color { theme.faint.map { Color(hex: $0) } ?? dim.opacity(0.7) }
    var accent: Color { Color(hex: theme.accent) }
    /// Text and icons on an accent fill.
    var onAccent: Color { theme.isDark ? background : .white }
    var error: Color { Color(hex: theme.error) }
    /// Warm warning text with sufficient contrast on light themes too.
    var warning: Color { theme.isDark ? .orange : Color(hex: 0x995100) }
    var success: Color { Color(hex: theme.success) }
    var code: Color { Color(hex: theme.codeBackground) }
    var sidebar: Color { Color(hex: theme.sidebar ?? theme.codeBackground) }
    /// A neutral raised surface for prompts and starter chips: a tone off the background, no accent tint.
    var surface: Color { text.opacity(theme.isDark ? 0.08 : 0.06) }
    /// Soft accent light behind the chat.
    var ambient: Bool { theme.ambient }

    /// Terminal themes are monospaced throughout; the others only for code and tool output.
    var monospaced: Bool { theme.monospacedUI }
    private var design: Font.Design { monospaced ? .monospaced : .default }

    var font: Font { .system(size: fontSize, design: design) }
    var small: Font { .system(size: max(fontSize - 2, 9), design: design) }
    var bold: Font { .system(size: fontSize, weight: .semibold, design: design) }
    /// Code, diffs and tool output.
    var mono: Font { monospaced ? font : .system(size: max(fontSize - 2, 9), design: .monospaced) }
    var monoSmall: Font { monospaced ? small : .system(size: max(fontSize - 3, 9), design: .monospaced) }
    /// The chips and menus around the input.
    var chip: Font { .system(size: 13, design: design) }
    var title: Font { monospaced ? bold : .system(size: 16, weight: .semibold) }
    var greeting: Font { monospaced ? .system(size: 24, weight: .semibold, design: .monospaced) : .system(size: 30, design: .serif) }
    /// The place on a new chat, `web1:~/app`, set like a prompt.
    var prompt: Font { .system(size: 26, weight: .semibold, design: .monospaced) }
}
