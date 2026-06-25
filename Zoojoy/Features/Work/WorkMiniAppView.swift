import SwiftUI

/// The Работа mini-app shell. Launched full-screen (a fullScreenCover) from the
/// «Ещё» menu — it takes over the whole screen with its OWN bottom tab bar and
/// its own close (✕), the way a Telegram/WeChat mini-app does, instead of being
/// just another pushed page. Each tab owns a self-contained NavigationStack.
struct WorkMiniAppView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            miniTab(0, t("work.tabHome", "Главная"), "house.fill") { WorkHubView() }
            miniTab(1, t("work.board", "Доска"), "square.grid.2x2.fill") { WorkBoardView() }
            miniTab(2, t("work.team", "Команда"), "person.3.fill") { WorkTeamView() }
            miniTab(3, t("work.chat", "Чаты"), "bubble.left.and.bubble.right.fill") { WorkChatListView() }
        }
        .tint(WorkPalette.coral)
        .background(Color.zjBackground.ignoresSafeArea())
        .modifier(WorkOpaqueCover())
    }

    /// One mini-app tab: a self-contained NavigationStack whose root carries the
    /// ✕ that closes the whole mini-app (at the root there's nothing to pop, so
    /// dismiss exits the cover; a pushed detail shows its own Back instead).
    @ViewBuilder
    private func miniTab<Content: View>(_ tag: Int, _ title: String, _ icon: String,
                                        @ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .tint(.primary)
                    }
                }
        }
        .tabItem { Label(title, systemImage: icon) }
        .tag(tag)
    }
}

/// Opaque presentation background so the host (UIKit tab shell) never bleeds
/// through the cover (the documented iOS fullScreenCover-over-tabs fix).
private struct WorkOpaqueCover: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(Color.zjBackground)
        } else {
            content
        }
    }
}
