import SwiftUI

@main
struct ZoojoyApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate
    @StateObject private var auth = AuthStore()
    /// App language (RU/UZ). Keying the root on `loc.lang` rebuilds the tree
    /// when the language changes so every `t(...)` re-resolves live.
    @StateObject private var loc = LocStore.shared
    /// Theme picked in Settings (pref.theme = light/dark/system). Read here
    /// so the choice actually applies app-wide — otherwise the picker did
    /// nothing visible.
    @AppStorage("pref.theme") private var theme = "system"
    /// Over-the-air updater (ad-hoc beta channel only). Compiled out of the
    /// App Store build behind `ALLOW_OTA` so the store binary never contains the
    /// `itms-services://` install scheme (Guideline 2.5.2).
    #if ALLOW_OTA
    @StateObject private var updater = UpdateChecker.shared
    #endif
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
                .task {
                    #if DEBUG
                    await ZoyaLocalEngine.shared.selfTestIfRequested()
                    #endif
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        RemoteConfig.shared.refreshIfDue()
                        #if ALLOW_OTA
                        updater.checkIfDue()
                        #endif
                    }
                }
                .onOpenURL { url in
                    Task { await auth.handleDeepLink(url) }
                }
                #if ALLOW_OTA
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
                #endif
        }
    }
}
