import SwiftUI
import TermCore

/// The menu that slides in from the left, laid out like a chat app's sidebar: the name, *New chat*, the
/// places to go (chats, files, terminal, preview, changes, connectors), the recent chats, and the account
/// line with the gateway and model at the bottom, which opens Settings.
struct DrawerView: View {
    @Environment(AppModel.self) var model

    var body: some View {
        let palette = model.palette
        let recents = Array(model.recentSessions.prefix(30))
        let hostless = model.activeHost == nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("TermAI")
                    .font(palette.wordmark)
                    .foregroundStyle(palette.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    NewChatRow(palette: palette) {
                        model.closeMenu()
                        model.newChat()
                    }
                    .disabled(model.isRunning)
                    DrawerRow(title: "Chats", symbol: "bubble.left.and.bubble.right", palette: palette) {
                        model.closeMenu()
                        model.showChats()
                    }
                    DrawerRow(title: "Files", symbol: "folder", detail: model.folderName, palette: palette) {
                        show(.files)
                    }
                    // A shell and a browser on the server: what a computer would be used for.
                    DrawerRow(title: "Terminal", symbol: "apple.terminal",
                              detail: model.terminalController?.isLive == true ? "Running" : nil,
                              live: model.terminalController?.isLive == true, palette: palette) {
                        model.openTerminal()
                    }
                    .disabled(hostless)
                    DrawerRow(title: "Preview", symbol: "safari",
                              detail: model.previewController?.port.map { ":\($0)" }, palette: palette) {
                        model.openPreview()
                    }
                    .disabled(hostless)
                    if !model.changedFiles.isEmpty {
                        DrawerRow(title: "Changes", symbol: "plus.forwardslash.minus",
                                  detail: "\(model.changedFiles.count)", palette: palette) {
                            show(.changes)
                        }
                    }
                    DrawerRow(title: "Connectors", symbol: "puzzlepiece.extension",
                              detail: model.connectors.isEmpty ? nil : "\(model.enabledConnectorCount) on",
                              palette: palette) {
                        show(.connectors)
                    }

                    Text("Recents")
                        .font(palette.small.weight(.medium))
                        .foregroundStyle(palette.faint)
                        .padding(.horizontal, 14)
                        .padding(.top, 22)
                        .padding(.bottom, 6)
                    if recents.isEmpty {
                        Text("Your chats show up here.")
                            .font(palette.small)
                            .foregroundStyle(palette.dim)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    }
                    ForEach(recents) { summary in
                        RecentRow(summary: summary, current: summary.id == model.session.id, palette: palette) {
                            model.closeMenu()
                            model.openSession(summary.id)
                        }
                        .disabled(model.isRunning)
                        // A long press deletes the chat. Deleting the open one starts a new chat.
                        .contextMenu {
                            Button(role: .destructive) {
                                model.deleteChat(summary.id)
                            } label: {
                                Label("Delete chat", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }

            AccountRow(palette: palette) { show(.settings) }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)
                .overlay(alignment: .top) {
                    Rectangle().fill(palette.faint.opacity(0.2)).frame(height: 0.5)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            palette.sidebar
                .ignoresSafeArea()
                .shadow(color: Color.black.opacity(palette.theme.isDark ? 0.45 : 0.12), radius: 18, x: 6, y: 0)
        }
    }

    private func show(_ sheet: AppSheet) {
        model.closeMenu()
        model.sheet = sheet
    }
}

extension Palette {
    /// The menu's lines: a size up from the interface text.
    var menuItem: Font { .system(size: 17) }
    var menuItemBold: Font { .system(size: 17, weight: .semibold) }
}

/// The menu's first line: a new chat, the accent on its round symbol.
struct NewChatRow: View {
    @Environment(\.isEnabled) var isEnabled
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(palette.accent)
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                }
                .frame(width: 28, height: 28)
                Text("New chat")
                    .font(palette.menuItemBold)
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuPress(palette: palette))
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// One line of the menu: a symbol, a title and, on the right, a quiet detail.
struct DrawerRow: View {
    @Environment(\.isEnabled) var isEnabled
    let title: String
    let symbol: String
    var detail: String? = nil
    var live = false
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                // Every symbol sits in the same box, in the text colour, so the lines read as one column.
                Image(systemName: symbol)
                    .font(.system(size: 19))
                    .foregroundStyle(palette.text.opacity(0.85))
                    .frame(width: 28, height: 28)
                Text(title)
                    .font(palette.menuItem)
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if live {
                    Circle().fill(palette.success).frame(width: 7, height: 7)
                }
                if let detail {
                    Text(detail)
                        .font(palette.small)
                        .foregroundStyle(palette.faint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuPress(palette: palette))
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A chat in the menu: its title on one line. The open one sits on a soft tone.
struct RecentRow: View {
    @Environment(\.isEnabled) var isEnabled
    let summary: SessionSummary
    let current: Bool
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(summary.title)
                .font(palette.menuItem)
                .foregroundStyle(palette.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(current ? palette.text.opacity(palette.theme.isDark ? 0.10 : 0.07) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(MenuPress(palette: palette))
        .opacity(isEnabled || current ? 1 : 0.5)
        .accessibilityLabel(summary.title + (current ? ", open" : ""))
    }
}

/// The bottom line: a round mark with the gateway's initial, the gateway and the model. Opens Settings.
private struct AccountRow: View {
    @Environment(AppModel.self) private var model
    let palette: Palette
    let action: () -> Void

    var body: some View {
        let name = model.activeProfile?.name ?? "No gateway"
        Button(action: action) {
            HStack(spacing: 12) {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.background)
                    .frame(width: 36, height: 36)
                    .background(palette.text.opacity(0.85), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(palette.menuItem)
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(model.activeModelShortName)
                        .font(palette.small)
                        .foregroundStyle(palette.faint)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "gearshape")
                    .font(.system(size: 18))
                    .foregroundStyle(palette.dim)
                    .frame(width: 44, height: 44)
            }
            .padding(.leading, 4)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings, \(name), \(model.activeModelShortName)")
    }
}

/// A press shows as a soft tone behind the line.
struct MenuPress: ButtonStyle {
    let palette: Palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? palette.text.opacity(0.06) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
