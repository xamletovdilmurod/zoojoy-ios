import SwiftUI
import UIKit

/// Drives one tab's UIKit navigation stack. Screens call `push`/`pop` (or use
/// `RouterLink`); the router re-injects the app environment + itself onto every
/// pushed host (a fresh UIHostingController inherits no SwiftUI environment) and
/// sets `hidesBottomBarWhenPushed` for the screens that must hide the tab bar —
/// which is the ONLY way to hide it under the UIKit `UITabBarController` shell
/// (a SwiftUI `.toolbar(.hidden, for: .tabBar)` is a no-op there).
@MainActor
final class Router: ObservableObject {
    weak var nav: UINavigationController?
    let env: AppEnvironment

    init(env: AppEnvironment) { self.env = env }

    func push<V: View>(_ destination: V, animated: Bool = true) {
        let injected = env.inject(destination).environment(\.router, self)
        let host = UIHostingController(rootView: injected)
        // EVERY pushed page floats OVER the bottom menu — it goes full-screen and
        // covers the bar (the bar belongs to the tab roots only). So opening any
        // page (chat, detail, profile, settings…) slides in over the menu, and
        // sliding back reveals it. The bar is never on top of a page.
        host.hidesBottomBarWhenPushed = true
        nav?.pushViewController(host, animated: animated)
    }

    func pop(animated: Bool = true) { nav?.popViewController(animated: animated) }
    func popToRoot(animated: Bool = true) { nav?.popToRootViewController(animated: animated) }
}
