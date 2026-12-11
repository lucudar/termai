import SwiftUI
import TermCore

/// The menu that slides in from the left: a new topic, the project's files and changes, connectors,
/// the latest chats, and Settings at the bottom.
struct DrawerView: View {
    @Environment(AppModel.self) var model

    var body: some View {
        let palette = model.palette
        let recents = Array(model.recentSessions.prefix(14))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Spark(color: palette.accent, size: 22)
                Text("TermAI")
                    .font(palette.wordmark)
                    .foregroundStyle(palette.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    DrawerRow(title: "New topic", symbol: "square.and.pencil", palette: palette) {
                        model.closeMenu()
                        model.newSession()
                    }
                    .disabled(model.session.messages.isEmpty || model.isRunning)
                    DrawerRow(title: "Files", symbol: "folder", detail: model.folderName, palette: palette) {
                        show(.files)
                    }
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
                        .font(palette.small)
                        .foregroundStyle(palette.faint)
                        .padding(.horizontal, 12)
                        .padding(.top, 20)
                        .padding(.bottom, 4)
                    if recents.isEmpty {
                        Text("Earlier chats show up here.")
                            .font(palette.small)
                            .foregroundStyle(palette.dim)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                    ForEach(recents) { summary in
                        RecentRow(summary: summary, current: summary.id == model.session.id, palette: palette) {
                            model.closeMenu()
                            model.openSession(summary.id)
                        }
                        .disabled(model.isRunning)
                    }
                    if !recents.isEmpty {
                        DrawerRow(title: "All chats", symbol: "clock.arrow.circlepath", palette: palette) {
                            model.closeMenu()
                            model.showChats()
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }

            Rectangle()
                .fill(palette.faint.opacity(0.25))
                .frame(height: 0.5)
            DrawerRow(title: "Settings", symbol: "gearshape", detail: "\(AppInfo.version)", palette: palette) {
                show(.settings)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.sidebar.ignoresSafeArea())
    }

    private func show(_ sheet: AppSheet) {
        model.closeMenu()
        model.sheet = sheet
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
                    .font(.system(size: 16))
                    .foregroundStyle(palette.dim)
                    .frame(width: 24)
                Text(title)
                    .font(palette.font)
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
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A chat in the menu: its title and when it was last touched. The open one is marked.
struct RecentRow: View {
    @Environment(\.isEnabled) var isEnabled
    let summary: SessionSummary
    let current: Bool
    let palette: Palette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title)
                    .font(palette.font)
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Text(summary.updatedAt.formatted(.relative(presentation: .named)))
                    .font(palette.small)
                    .foregroundStyle(palette.faint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(current ? palette.surface : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled || current ? 1 : 0.5)
    }
}
