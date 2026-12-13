import SwiftUI
import TermCore

/// One screen, the chat. The menu slides in over it from the left, and every sheet is presented from here.
struct RootView: View {
    @Environment(AppModel.self) var model
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.horizontalSizeClass) var sizeClass

    static let menuWidth: CGFloat = 340
    /// On a phone the menu takes most of the screen, leaving a strip of the chat to tap to close it.
    static func phoneMenuWidth(_ screen: CGFloat) -> CGFloat { min(max(screen * 0.86, 300), 420) }

    var body: some View {
        @Bindable var model = model
        let palette = model.palette

        Group {
            if sizeClass == .regular {
                // iPad and wide windows: the menu stays beside the chat, like a sidebar on a computer.
                HStack(spacing: 0) {
                    if !model.sidebarCollapsed {
                        DrawerView()
                            .frame(width: Self.menuWidth)
                            .transition(.move(edge: .leading))
                        Rectangle().fill(palette.faint.opacity(0.2)).frame(width: 0.5).ignoresSafeArea()
                    }
                    ChatScreen()
                        .disabled(model.changesBusy)
                }
                .animation(.snappy(duration: 0.25), value: model.sidebarCollapsed)
            } else {
                overlayMenu(palette)
            }
        }
        .safeAreaInset(edge: .bottom) { ChatDeletionBanner() }
        // Dragging the transcript or any list puts the keyboard away.
        .scrollDismissesKeyboard(.interactively)
        .tint(palette.accent)
        .onAppear { model.applyAppearance() }
        // The automatic appearance follows iOS: the windows are left alone, and this reads what they are in.
        .onChange(of: colorScheme, initial: true) { _, scheme in
            model.systemDark = scheme == .dark
        }
        .onChange(of: sizeClass, initial: true) { _, size in
            model.wideLayout = size == .regular
            if size == .regular { model.menuOpen = false }
        }
        .fullScreenCover(item: $model.cover) { cover in
            Group {
                switch cover {
                case .terminal:
                    TerminalScreen()
                case .preview:
                    PreviewScreen()
                }
            }
            .environment(model)
            .tint(palette.accent)
        }
        .sheet(item: $model.sheet) { sheet in
            Group {
                switch sheet {
                case .share(let text):
                    ShareSheet(text: text)
                case .host(let host):
                    NavigationStack {
                        HostEditor(host: host, secret: "", passphrase: "", isNew: true)
                    }
                case .folder:
                    FolderSheet()
                case .connectors:
                    ConnectorsView()
                case .chats:
                    ChatsView()
                case .changes:
                    ChangesScreen()
                case .settings:
                    SettingsView()
                case .files:
                    FilesScreen()
                }
            }
            .environment(model)
            .scrollDismissesKeyboard(.interactively)
            .tint(palette.accent)
            // Solid, in the theme: at the medium height iOS 26 makes a sheet see-through, and the chat
            // under it showed through the list of chats.
            .presentationBackground(palette.background)
        }
    }

    /// iPhone: the menu slides in over the chat from the left.
    private func overlayMenu(_ palette: Palette) -> some View {
        GeometryReader { geometry in
            overlayMenu(palette, width: Self.phoneMenuWidth(geometry.size.width))
        }
    }

    private func overlayMenu(_ palette: Palette, width menuWidth: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ChatScreen()
                .disabled(model.changesBusy)
            // A strip along the left edge: dragging it to the right opens the menu.
            Color.clear
                .frame(width: 20)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                    if value.translation.width > 36 { model.openMenu() }
                })
                .accessibilityHidden(true)
            if model.menuOpen {
                Color.black.opacity(palette.theme.isDark ? 0.5 : 0.25)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeMenu() }
                    .transition(.opacity)
                    .accessibilityLabel("Close menu")
                    .accessibilityAddTraits(.isButton)
            }
            DrawerView()
                .frame(width: menuWidth)
                .offset(x: model.menuOpen ? 0 : -(menuWidth + 60))
                .gesture(DragGesture(minimumDistance: 16).onEnded { value in
                    if value.translation.width < -36 { model.closeMenu() }
                })
                .allowsHitTesting(model.menuOpen)
                .accessibilityHidden(!model.menuOpen)
        }
    }
}
