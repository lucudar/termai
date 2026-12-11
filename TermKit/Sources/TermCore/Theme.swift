import Foundation

/// Colour palette as 0xRRGGBB values so the core stays UI-framework free.
public struct Theme: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var isDark: Bool
    public var background: UInt32
    public var text: UInt32
    public var dim: UInt32
    public var accent: UInt32
    public var error: UInt32
    public var success: UInt32
    public var codeBackground: UInt32
    /// Phosphor-style glow behind text.
    public var glow: Bool
    /// Terminal themes set everything in a monospaced face; false keeps it for code and tool output.
    public var monospacedUI: Bool = true
    /// Sidebar colour; nil uses `codeBackground`.
    public var sidebar: UInt32? = nil
    /// A third text level for timestamps, done plan steps and hints; nil mixes `dim` into the background.
    public var faint: UInt32? = nil
    /// Soft accent light behind the chat. Off for themes whose surfaces should stay flat.
    public var ambient: Bool = true
    /// The fill of the user's message bubble; nil mixes the text colour into the background.
    public var bubble: UInt32? = nil
    /// Text and icons on an accent fill; nil is white on light themes and the background on dark ones.
    public var onAccent: UInt32? = nil

    /// Warm paper with a clay accent: the light half of the chat look from 0.10.
    /// The app uses only this theme and `dusk`; the older ones stay so saved settings keep loading.
    public static let paper = Theme(
        id: "paper", name: "Light", isDark: false,
        background: 0xFAF9F5, text: 0x1F1E1D, dim: 0x6B6A64, accent: 0xC6613F,
        error: 0xB3352F, success: 0x3F7D4A, codeBackground: 0xF0EEE6, glow: false,
        monospacedUI: false, sidebar: 0xF3F1E9, faint: 0x8C8A81, ambient: false,
        bubble: 0xF0EEE6, onAccent: 0xFFFFFF)

    /// Warm charcoal with the same clay accent: the dark half.
    public static let dusk = Theme(
        id: "dusk", name: "Dark", isDark: true,
        background: 0x262624, text: 0xF3F1EA, dim: 0xB4B2A8, accent: 0xD97757,
        error: 0xE8736B, success: 0x86C794, codeBackground: 0x1D1C1A, glow: false,
        monospacedUI: false, sidebar: 0x1F1E1D, faint: 0x8B897F, ambient: false,
        bubble: 0x1A1918, onAccent: 0xFFFFFF)

    /// Warm and dark, in the style of desktop AI apps.
    public static let desktop = Theme(
        id: "desktop", name: "Desktop Dark", isDark: true,
        background: 0x262624, text: 0xECEAE4, dim: 0x9A988F, accent: 0xD97757,
        error: 0xF0717A, success: 0x7FD38B, codeBackground: 0x30302E, glow: false,
        monospacedUI: false, sidebar: 0x1F1E1D)

    /// Cool graphite under system glass, with an ice-cyan accent saved for the main action. The default from 0.6.
    public static let graphite = Theme(
        id: "graphite", name: "Graphite", isDark: true,
        background: 0x16181C, text: 0xECEEF1, dim: 0xA0A7B2, accent: 0x5CD6F5,
        error: 0xFF7A7A, success: 0x7EE2A8, codeBackground: 0x1F2227, glow: false,
        monospacedUI: false, sidebar: 0x111316, faint: 0x6C737E, ambient: false)

    /// Light and cool: white surfaces, a cobalt accent.
    public static let frost = Theme(
        id: "frost", name: "Frost", isDark: false,
        background: 0xEEF1F5, text: 0x15171A, dim: 0x5A6170, accent: 0x2F5BFF,
        error: 0xC8323A, success: 0x17864A, codeBackground: 0xF8F9FB, glow: false,
        monospacedUI: false, sidebar: 0xE4E8EE, faint: 0x8D94A1, ambient: false)

    public static let minimalDark = Theme(
        id: "dark", name: "Minimal Dark", isDark: true,
        background: 0x0D0E11, text: 0xE4E4E7, dim: 0x7C7F88, accent: 0xD9825F,
        error: 0xF0717A, success: 0x7FD38B, codeBackground: 0x17191E, glow: false)

    public static let crtGreen = Theme(
        id: "crt-green", name: "CRT Green", isDark: true,
        background: 0x020A04, text: 0x4AF07A, dim: 0x24914A, accent: 0xB6FFC8,
        error: 0xFF6B5E, success: 0x4AF07A, codeBackground: 0x06180B, glow: true)

    public static let crtAmber = Theme(
        id: "crt-amber", name: "CRT Amber", isDark: true,
        background: 0x0B0700, text: 0xFFB43C, dim: 0xA06A14, accent: 0xFFE2A8,
        error: 0xFF6B5E, success: 0xFFB43C, codeBackground: 0x1A1103, glow: true)

    public static let light = Theme(
        id: "light", name: "Paper Light", isDark: false,
        background: 0xFAF9F6, text: 0x1F2328, dim: 0x7A7F87, accent: 0xB4532A,
        error: 0xC62839, success: 0x1E7F3C, codeBackground: 0xEFEDE7, glow: false)

    public static let all: [Theme] = [.desktop, .graphite, .frost, .minimalDark, .crtGreen, .crtAmber, .light, .paper, .dusk]

    public static func named(_ id: String) -> Theme {
        all.first { $0.id == id } ?? .desktop
    }
}
