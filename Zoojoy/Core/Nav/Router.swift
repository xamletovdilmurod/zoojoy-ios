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
        push(destination, hidesBar: Self.hidesBar(for: V.self), animated: animated)
    }

    func push<V: View>(_ destination: V, hidesBar: Bool, animated: Bool = true) {
        let injected = env.inject(destination).environment(\.router, self)
        let host = UIHostingController(rootView: injected)
        host.hidesBottomBarWhenPushed = hidesBar
        nav?.pushViewController(host, animated: animated)
    }

    func pop(animated: Bool = true) { nav?.popViewController(animated: animated) }
    func popToRoot(animated: Bool = true) { nav?.popToRootViewController(animated: animated) }

    /// Screens that must hide the tab bar when pushed. A SwiftUI
    /// `.toolbar(.hidden, for: .tabBar)` does NOTHING under the UIKit shell, so
    /// any new full-screen pushed screen that needs the bar gone must be listed
    /// here. ChannelView is intentionally absent — it is only ever presented as
    /// a fullScreenCover (modal), never pushed through this router.
    static func hidesBar<V>(for type: V.Type) -> Bool {
        type == ConversationView.self || type == SupportView.self
    }
}
