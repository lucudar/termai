import SwiftUI

// Forms and lists in the app's look: the theme's page behind rows grouped on cards, so a sheet or a pushed
// editor does not fall back to the system's cool greys next to the warm chat.

extension Palette {
    /// Rows grouped on a page: settings, editors, connectors, chats. One tone above the page.
    var card: Color { theme.isDark ? Color(hex: 0x302F2C) : Color(hex: 0xFFFFFF) }
}

/// A `Form` on the theme's page with its rows on cards.
struct ThemedForm<Content: View>: View {
    @Environment(AppModel.self) var model
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        Form {
            Group { content }
                .listRowBackground(model.palette.card)
        }
        .scrollContentBackground(.hidden)
        .background(model.palette.background)
    }
}

/// A `List` on the theme's page with its rows on cards.
struct ThemedList<Content: View>: View {
    @Environment(AppModel.self) var model
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        List {
            Group { content }
                .listRowBackground(model.palette.card)
        }
        .scrollContentBackground(.hidden)
        .background(model.palette.background)
    }
}
