import SwiftUI

@main
struct ZoojoyApp: App {
    @StateObject private var auth = AuthStore()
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
                .preferredColorScheme(scheme)
                .task { await auth.bootstrap() }
        }
    }
}
