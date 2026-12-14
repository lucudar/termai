import SwiftUI
import TermCore

/// The menu that slides in from the left. It reads like a workbench: where the agent works, a new chat,
/// the tools of a computer (files, terminal, preview, changes) as tiles, the chats by day with a search,
/// and Settings at the bottom.
struct DrawerView: View {
    @Environment(AppModel.self) var model
    @State var query = ""
    @FocusState var searching: Bool

    var body: some View {
        let palette = model.palette
        VStack(alignment: .leading, spacing: 0) {
            DrawerHeader(palette: palette)
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 10)

            SearchField(query: $query, focused: $searching, palette: palette)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if query.isEmpty {
                        PlaceCard(palette: palette)
                            .padding(.bottom, 10)
                        NewChatButton(palette: palette) {
                            model.closeMenu()
                            model.newChat()
                        }
                        .disabled(model.isRunning)
                        .padding(.bottom, 12)
                        ToolGrid(palette: palette)
                            .padding(.bottom, 4)
                        DrawerRow(title: "Connectors", symbol: "puzzlepiece.extension",
                                  detail: model.connectors.isEmpty ? nil : "\(model.enabledConnectorCount) on",
                                  palette: palette) {
                            show(.connectors)
                        }
                    }
                    ChatList(query: query, palette: palette)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.immediately)

            Rectangle()
                .fill(palette.faint.opacity(0.22))
                .frame(height: 0.5)
            SettingsRow(palette: palette) { show(.settings) }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            // A soft shadow lifts the menu off the chat it covers.
            palette.sidebar
                .ignoresSafeArea()
                .shadow(color: Color.black.opacity(palette.theme.isDark ? 0.45 : 0.14), radius: 18, x: 6, y: 0)
        }
        .onChange(of: model.menuOpen) { _, open in
            if !open { query = ""; searching = false }
        }
    }

    private func show(_ sheet: AppSheet) {
        model.closeMenu()
        model.sheet = sheet
    }
}

/// The mark and the name, with the light and dark switch on the right.
private struct DrawerHeader: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        HStack(spacing: 10) {
            Spark(color: palette.accent, size: 24, active: model.isRunning)
            Text("TermAI")
                .font(palette.wordmark)
                .foregroundStyle(palette.text)
            Spacer(minLength: 0)
            Button {
                model.setAppearance(palette.theme.isDark ? Theme.paper.id : Theme.dusk.id)
            } label: {
                Image(systemName: palette.theme.isDark ? "sun.max" : "moon")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.dim)
                    .frame(width: 40, height: 40)
                    .background(palette.surface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(palette.theme.isDark ? "Light appearance" : "Dark appearance")
        }
    }
}

private struct SearchField: View {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    let palette: Palette

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.faint)
            TextField("Search chats", text: $query)
                .font(palette.font)
                .foregroundStyle(palette.text)
                .focused(focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.faint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(palette.surface, in: Capsule())
    }
}

/// Where the agent works: the server (or this iPhone), the folder and the model. Tapping it switches.
private struct PlaceCard: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        Menu {
            EnvironmentMenuContent()
            if model.activeHost != nil {
                Divider()
                FolderMenuContent()
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.accent.opacity(palette.theme.isDark ? 0.22 : 0.13))
                    Image(systemName: model.activeHost == nil ? "iphone" : "server.rack")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(palette.accent)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("WORKING ON")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(palette.faint)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.placeAvailable ? palette.success : palette.faint)
                            .frame(width: 7, height: 7)
                        Text(model.environmentName)
                            .font(palette.bold)
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                    }
                    Text(model.folderName + "  ·  " + model.activeModelShortName)
                        .font(palette.small)
                        .foregroundStyle(palette.dim)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.faint)
            }
            .padding(12)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.text.opacity(palette.theme.isDark ? 0.08 : 0.06), lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Working on \(model.placeName), \(model.activeModelShortName). Change")
    }
}

/// The one filled button in the menu.
struct NewChatButton: View {
    @Environment(\.isEnabled) var isEnabled
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold))
                Text("New chat")
                    .font(palette.bold)
                Spacer(minLength: 0)
            }
            .foregroundStyle(palette.onAccent)
            .padding(.horizontal, 18)
            .frame(height: 50)
            .background(palette.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressScale())
        .opacity(isEnabled ? 1 : 0.45)
    }
}

/// The computer's tools, two by two: big enough to hit with a thumb.
private struct ToolGrid: View {
    @Environment(AppModel.self) private var model
    let palette: Palette

    var body: some View {
        let hostless = model.activeHost == nil
        let changes = model.changedFiles.count
        let terminalLive = model.terminalController?.isLive == true
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ToolTile(title: "Files", symbol: "folder", detail: model.folderName, palette: palette) {
                show(.files)
            }
            ToolTile(title: "Terminal", symbol: "apple.terminal",
                     detail: hostless ? "Needs a server" : (terminalLive ? "Running" : model.environmentName),
                     live: terminalLive, palette: palette) {
                model.openTerminal()
            }
            .disabled(hostless)
            ToolTile(title: "Preview", symbol: "safari",
                     detail: hostless ? "Needs a server" : (model.previewController?.port.map { "Port \($0)" } ?? "Open a site"),
                     palette: palette) {
                model.openPreview()
            }
            .disabled(hostless)
            ToolTile(title: "Changes", symbol: "plus.forwardslash.minus",
                     detail: changes == 0 ? "Nothing yet" : "\(changes) file\(changes == 1 ? "" : "s")",
                     badge: changes == 0 ? nil : "\(changes)", palette: palette) {
                show(.changes)
            }
            .disabled(changes == 0)
        }
    }

    private func show(_ sheet: AppSheet) {
        model.closeMenu()
        model.sheet = sheet
    }
}

private struct ToolTile: View {
    @Environment(\.isEnabled) var isEnabled
    let title: String
    let symbol: String
    let detail: String
    var live = false
    var badge: String? = nil
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.accent.opacity(palette.theme.isDark ? 0.22 : 0.13))
                        .frame(width: 36, height: 36)
                        .overlay(Image(systemName: symbol)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(palette.accent))
                    if live {
                        Circle().fill(palette.success)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(palette.card, lineWidth: 2))
                            .offset(x: 3, y: -3)
                    } else if let badge {
                        Text(badge)
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(palette.accent, in: Capsule())
                            .overlay(Capsule().stroke(palette.card, lineWidth: 2))
                            .offset(x: 7, y: -7)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(palette.bold)
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(detail)
                        .font(palette.small)
                        .foregroundStyle(palette.faint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(minHeight: 60)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(palette.text.opacity(palette.theme.isDark ? 0.08 : 0.06), lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressScale())
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel("\(title), \(detail)")
    }
}

/// The chats by day; a search filters them by title. The open one has the accent mark.
private struct ChatList: View {
    @Environment(AppModel.self) private var model
    let query: String
    let palette: Palette

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let all = model.recentSessions
        let shown = needle.isEmpty ? Array(all.prefix(20)) : all.filter { $0.title.localizedCaseInsensitiveContains(needle) }
        let groups = Self.grouped(shown)
        VStack(alignment: .leading, spacing: 2) {
            if needle.isEmpty {
                HStack {
                    Text("Chats")
                        .font(palette.bold)
                        .foregroundStyle(palette.text)
                    Spacer()
                    Button {
                        model.closeMenu()
                        model.showChats()
                    } label: {
                        HStack(spacing: 3) {
                            Text("All")
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        }
                        .font(palette.small)
                        .foregroundStyle(palette.accent)
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
                .padding(.top, 14)
            }
            if shown.isEmpty {
                Text(needle.isEmpty ? "Earlier chats show up here." : "No chat called “\(needle)”.")
                    .font(palette.small)
                    .foregroundStyle(palette.dim)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
            }
            ForEach(groups) { group in
                Text(group.title.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(palette.faint)
                    .padding(.horizontal, 6)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                ForEach(group.sessions) { summary in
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
        }
    }

    struct DayGroup: Identifiable {
        let title: String
        var sessions: [SessionSummary]
        var id: String { title }
    }

    /// Today, Yesterday, This week, Earlier: in that order, empty groups left out.
    static func grouped(_ sessions: [SessionSummary], now: Date = Date()) -> [DayGroup] {
        let calendar = Calendar.current
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)) ?? now
        var buckets = ["Today", "Yesterday", "This week", "Earlier"].map { DayGroup(title: $0, sessions: []) }
        for session in sessions {
            let index: Int
            if calendar.isDateInToday(session.updatedAt) { index = 0 }
            else if calendar.isDateInYesterday(session.updatedAt) { index = 1 }
            else if session.updatedAt >= weekAgo { index = 2 }
            else { index = 3 }
            buckets[index].sessions.append(session)
        }
        return buckets.filter { !$0.sessions.isEmpty }
    }
}

/// One line of the menu: a symbol, a title and, on the right, a quiet detail.
struct DrawerRow: View {
    @Environment(\.isEnabled) var isEnabled
    let title: String
    let symbol: String
    var detail: String? = nil
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 17))
                    .foregroundStyle(palette.text.opacity(0.78))
                    .frame(width: 28, height: 28)
                Text(title)
                    .font(palette.message)
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .font(palette.small)
                        .foregroundStyle(palette.faint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.faint.opacity(0.7))
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A chat in the menu: its title, and how long ago on the right. The open one is marked with the accent.
struct RecentRow: View {
    @Environment(\.isEnabled) var isEnabled
    let summary: SessionSummary
    let current: Bool
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Capsule()
                    .fill(current ? palette.accent : Color.clear)
                    .frame(width: 3, height: 20)
                Text(summary.title)
                    .font(palette.message)
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(Self.age(summary.updatedAt))
                    .font(palette.small)
                    .monospacedDigit()
                    .foregroundStyle(palette.faint)
            }
            .padding(.trailing, 10)
            .padding(.leading, 4)
            .frame(minHeight: 46)
            .background(current ? palette.text.opacity(palette.theme.isDark ? 0.10 : 0.06) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled || current ? 1 : 0.5)
        .accessibilityLabel(summary.title + (current ? ", open" : ""))
    }

    /// `now`, `5m`, `3h`, `2d`, then the date.
    static func age(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h" }
        if seconds < 7 * 86_400 { return "\(Int(seconds / 86_400))d" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

private struct SettingsRow: View {
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.text.opacity(0.8))
                    .frame(width: 36, height: 36)
                    .background(palette.surface, in: Circle())
                Text("Settings")
                    .font(palette.message)
                    .foregroundStyle(palette.text)
                Spacer(minLength: 8)
                Text(AppInfo.version)
                    .font(palette.small)
                    .foregroundStyle(palette.faint)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A press that gives way a little, for the tiles and the new chat button.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}
