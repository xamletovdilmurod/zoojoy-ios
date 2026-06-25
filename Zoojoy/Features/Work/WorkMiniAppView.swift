import SwiftUI

// MARK: - Mini-app navigation plumbing

/// Closes the whole mini-app (dismisses the cover). Injected by WorkMiniAppView
/// so each tab's ✕ can exit regardless of how deep its NavigationStack is.
private struct WorkCloseKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    var workClose: () -> Void {
        get { self[WorkCloseKey.self] }
        set { self[WorkCloseKey.self] = newValue }
    }
}

extension View {
    /// Adds the leading ✕ that closes the mini-app. Put on each tab's root.
    func workCloseToolbar() -> some View { modifier(WorkCloseToolbar()) }
}

private struct WorkCloseToolbar: ViewModifier {
    @Environment(\.workClose) private var close
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { close() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold))
                }
                .tint(.primary)
            }
        }
    }
}

/// A NavigationStack path with a short re-entrancy lock, so a double-tap on a
/// row pushes the destination ONCE instead of stacking two duplicate pages.
@MainActor
final class WorkNavLock: ObservableObject {
    @Published var path = NavigationPath()
    private var locked = false
    func push<V: Hashable>(_ value: V) {
        guard !locked else { return }
        locked = true
        path.append(value)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.locked = false }
    }
}

// MARK: - Mini-app shell

/// The Работа mini-app shell. Launched full-screen (a fullScreenCover) from the
/// «Ещё» menu and the home feed — its own bottom tab bar + ✕ close, like a
/// Telegram/WeChat mini-app. The tab bar is laid out BELOW the content in a
/// VStack, so pages never hide behind it and content never bleeds through it.
struct WorkMiniAppView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab = 0
    /// Entrance: the coral icon springs in, then dissolves outward as the
    /// workspace reveals (scale + blur + fade). The cover itself is presented
    /// with its system slide disabled, so this IS the entrance.
    @State private var splashIn = false
    @State private var revealed = false

    var body: some View {
        ZStack {
            Color.zjBackground.ignoresSafeArea()

            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    Group {
                        switch tab {
                        case 0:  WorkHubView()
                        case 1:  WorkBoardView()
                        case 2:  WorkTeamView()
                        default: WorkChatListView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    WorkMiniTabBar(tab: $tab)
                }
            }
            .opacity(revealed ? 1 : 0)
            .scaleEffect(revealed ? 1 : 0.96)
            .blur(radius: revealed ? 0 : 6)

            if !reduceMotion {
                VStack(spacing: 16) {
                    WorkAppIcon(size: 92)
                        .scaleEffect(revealed ? 1.35 : (splashIn ? 1 : 0.6))
                        .shadow(color: WorkPalette.coral.opacity(0.5), radius: 24, y: 8)
                    Text(t("work.title", "Работа"))
                        .font(.title.weight(.bold)).foregroundStyle(.primary)
                        .opacity(splashIn ? 1 : 0)
                }
                .opacity(revealed ? 0 : 1)
                .allowsHitTesting(false)
            }
        }
        .environment(\.workClose, { dismiss() })
        .modifier(WorkOpaqueCover())
        .onAppear(perform: runEntrance)
    }

    private func runEntrance() {
        guard !reduceMotion else { revealed = true; return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.6)) { splashIn = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { revealed = true }
        }
    }
}

/// Solid bottom tab bar. Lives below the content (not floating over it); its
/// material extends into the home-indicator area while the buttons sit above it.
private struct WorkMiniTabBar: View {
    @Binding var tab: Int

    private var items: [(Int, String, String)] {
        [(0, t("work.tabHome", "Главная"), "house.fill"),
         (1, t("work.board", "Доска"), "square.grid.2x2.fill"),
         (2, t("work.team", "Команда"), "person.3.fill"),
         (3, t("work.chat", "Чаты"), "bubble.left.and.bubble.right.fill")]
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { item in
                Button { tab = item.0 } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.2).font(.system(size: 18, weight: .semibold))
                        Text(item.1).font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(tab == item.0 ? WorkPalette.coral : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 9)
        .padding(.bottom, 3)
        .background(
            Rectangle()
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
                .overlay(Color.white.opacity(0.06).frame(height: 0.5), alignment: .top)
                .ignoresSafeArea(edges: .bottom)
        )
    }
}

private struct WorkOpaqueCover: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(Color.zjBackground)
        } else {
            content
        }
    }
}
