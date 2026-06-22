import SwiftUI

/// Everything a freshly created `UIHostingController` must be re-injected with,
/// because a UIKit-hosted SwiftUI view inherits NO SwiftUI environment from its
/// pushing context. Built once in `SignedInView` from the live stores + the
/// current theme, and re-applied by the `Router` to every pushed screen.
/// `loc.lang` is not carried as data: a language switch rebuilds the whole shell
/// via the existing `.id(loc.lang)` at the app root, tearing down the routers
/// and nav stacks with it.
struct AppEnvironment {
    let auth: AuthStore
    let realtime: RealtimeStore
    let profile: ProfileStore
    let loc: LocStore
    let colorScheme: ColorScheme?

    /// Wrap a SwiftUI view with the full app environment + theme, mirroring what
    /// ZoojoyApp/RootView inject at the top of the tree. Used for every tab root
    /// host and every Router push.
    @ViewBuilder
    func inject<V: View>(_ view: V) -> some View {
        view
            .environmentObject(auth)
            .environmentObject(realtime)
            .environmentObject(profile)
            .environmentObject(loc)
            .preferredColorScheme(colorScheme)
    }
}
