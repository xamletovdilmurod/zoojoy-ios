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
        // Persistent tab bar: pushed pages do NOT hide it. The iOS 26 floating
        // Liquid Glass bar stays put as a layer; the page renders with it in
        // place (content flows above it). This embraces the iOS 26 behavior
        // instead of fighting the un-slideable hide/restore.
        nav?.pushViewController(host, animated: animated)
    }

    func pop(animated: Bool = true) { nav?.popViewController(animated: animated) }
    func popToRoot(animated: Bool = true) { nav?.popToRootViewController(animated: animated) }
}
