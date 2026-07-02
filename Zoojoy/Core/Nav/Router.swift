import SwiftUI
import UIKit

/// Drives the OUTER navigation stack (the one that wraps the tab shell). Screens
/// call `push`/`pop` (or use `RouterLink`); the router re-injects the app
/// environment + itself onto every pushed host (a fresh UIHostingController
/// inherits no SwiftUI environment). Because pushes land on the outer nav — above
/// the `UITabBarController` — each opens as a NEW PAGE that slides in over the
/// whole tab shell, covering the static bar; back-swipe slides it off to reveal
/// the bar again. No `hidesBottomBarWhenPushed` needed (the bar lives inside the
/// covered root, so a full-screen outer push hides it inherently).
@MainActor
final class Router: ObservableObject {
    weak var nav: UINavigationController?
    let env: AppEnvironment

    init(env: AppEnvironment) { self.env = env }

    func push<V: View>(_ destination: V, ownsChrome: Bool = false, animated: Bool = true) {
        let injected = env.inject(destination).environment(\.router, self)
        // `ownsChrome` = the pushed page brings its OWN NavigationStack/bar
        // (a SectionPage); the outer nav hides its bar for it so there is
        // exactly one bar on screen.
        let host: UIHostingController<some View> =
            ownsChrome ? ChromeOwningHostingController(rootView: injected)
                       : UIHostingController(rootView: injected)
        // Opaque themed backing so a pushed screen whose content is transparent
        // (e.g. a bare VStack with no .zjScreen()) never renders as black over
        // the outer nav. Screens with their own background just paint over it.
        host.view.backgroundColor = UIColor(Color.zjGroupedBackground)
        nav?.pushViewController(host, animated: animated)
    }

    func pop(animated: Bool = true) { nav?.popViewController(animated: animated) }
    func popToRoot(animated: Bool = true) { nav?.popToRootViewController(animated: animated) }
}
