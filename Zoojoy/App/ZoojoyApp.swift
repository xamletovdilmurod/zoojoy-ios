import SwiftUI
import UIKit

@main
struct ZoojoyApp: App {
    /// Telegram-night list backing. iOS dark renders List/Form (UICollectionView-
    /// backed on iOS 16+) and UITableView backgrounds as pure black, which the
    /// per-screen `.zjScreen()` can't recolour for `.plain` lists or empty/loading
    /// states shown instead of the list. Set the UIKit backing colour globally so
    /// every list surface matches. Light keeps the system grouped colour.
    init() {
        let bg = UIColor { tc in
            tc.userInterfaceStyle == .dark
                ? UIColor(red: 0.090, green: 0.129, blue: 0.169, alpha: 1)   // #17212B
                : UIColor.systemGroupedBackground
        }
        UICollectionView.appearance().backgroundColor = bg
        UITableView.appearance().backgroundColor = bg
    }

    @StateObject private var auth = AuthStore()
    /// App language (RU/UZ). Keying the root on `loc.lang` rebuilds the tree
    /// when the language changes so every `t(...)` re-resolves live.
    @StateObject private var loc = LocStore.shared
    /// Theme picked in Settings (pref.theme = light/dark/system). Read here
    /// so the choice actually applies app-wide — otherwise the picker did
    /// nothing visible.
    @AppStorage("pref.theme") private var theme = "system"
    /// Over-the-air updater (ad-hoc beta channel). Polls our origin on
    /// foreground; harmless/no-op in the App Store build.
    @StateObject private var updater = UpdateChecker.shared
    @Environment(\.scenePhase) private var scenePhase

    private var scheme: ColorScheme? {
        switch theme {
        case "light": return .light
        case "dark": return .dark
        default: return nil   // system
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .environmentObject(loc)
                .environmentObject(RealtimeStore.shared)
                .preferredColorScheme(scheme)
                .id(loc.lang)
                .task {
                    NetworkMonitor.shared.start()
                    await auth.bootstrap()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { updater.checkIfDue() }
                }
                .alert(t("update.available", "Доступно обновление"), isPresented: Binding(
                    get: { updater.available != nil },
                    set: { if !$0 { updater.available = nil } }
                )) {
                    Button(t("update.install", "Обновить")) {
                        if let v = updater.available { updater.install(v) }
                    }
                    Button(t("common.later", "Позже"), role: .cancel) { updater.available = nil }
                } message: {
                    if let v = updater.available {
                        Text("Zoojoy \(v.shortVersion)" + (v.notes.map { "\n\($0)" } ?? ""))
                    }
                }
        }
    }
}
