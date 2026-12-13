import SwiftUI
import TermCore

/// One screen, the chat. The menu slides in over it from the left, and every sheet is presented from here.
struct RootView: View {
    @Environment(AppModel.self) var model
    @Environment(\.colorScheme) var colorScheme

    static let menuWidth: CGFloat = 308

    var body: some View {
        @Bindable var model = model
        let palette = model.palette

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
                .frame(width: Self.menuWidth)
                .offset(x: model.menuOpen ? 0 : -(Self.menuWidth + 60))
                .gesture(DragGesture(minimumDistance: 16).onEnded { value in
                    if value.translation.width < -36 { model.closeMenu() }
                })
                .allowsHitTesting(model.menuOpen)
                .accessibilityHidden(!model.menuOpen)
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
}
