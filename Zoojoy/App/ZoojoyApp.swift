import SwiftUI

@main
struct ZoojoyApp: App {
    @StateObject private var auth = AuthStore()
    /// App language (RU/UZ). Keying the root on `loc.lang` rebuilds the tree
    /// when the language changes so every `t(...)` re-resolves live.
    @StateObject private var loc = LocStore.shared
    /// Theme picked in Settings (pref.theme = light/dark/system). Read here
    /// so the choice actually applies app-wide — otherwise the picker did
    /// nothing visible.
    @AppStorage("pref.theme") private var theme = "system"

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
        }
    }
}
