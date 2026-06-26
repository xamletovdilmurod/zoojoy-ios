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
/// Telegram/WeChat mini-app. Uses a native TabView — on iOS 26 the tab bar
/// renders as Liquid Glass and pages scroll UNDER it (it floats over content),
/// matching the main Zoojoy app. Each tab owns its own NavigationStack + ✕.
struct WorkMiniAppView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab = 0

    /// Insights (behaviour analytics) is admin-only — moderators don't see it.
    private var isWorkAdmin: Bool {
        if case let .signedIn(u) = auth.phase { return u.isWorkAdmin }
        return false
    }
    /// Entrance: the coral icon springs in, then dissolves outward as the
    /// workspace reveals (scale + blur + fade). The cover itself is presented
    /// with its system slide disabled, so this IS the entrance.
    @State private var splashIn = false
    @State private var revealed = false

    var body: some View {
        ZStack {
            Color.zjBackground.ignoresSafeArea()

            TabView(selection: $tab) {
                WorkHubView()
                    .tabItem { Label(t("work.tabHome", "Главная"), systemImage: "house.fill") }.tag(0)
                WorkBoardView()
                    .tabItem { Label(t("work.board", "Доска"), systemImage: "square.grid.2x2.fill") }.tag(1)
                WorkTeamView()
                    .tabItem { Label(t("work.team", "Команда"), systemImage: "person.3.fill") }.tag(2)
                WorkChatListView()
                    .tabItem { Label(t("work.chat", "Чаты"), systemImage: "bubble.left.and.bubble.right.fill") }.tag(3)
                if isWorkAdmin {
                    WorkInsightsView()
                        .tabItem { Label(t("work.insights", "Инсайты"), systemImage: "chart.bar.xaxis") }.tag(4)
                }
            }
            .tint(WorkPalette.coral)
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

private struct WorkOpaqueCover: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(Color.zjBackground)
        } else {
            content
        }
    }
}
