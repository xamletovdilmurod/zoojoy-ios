import SwiftUI
import UIKit

/// One tab in the UIKit shell. `makeRoot` builds the tab's root SwiftUI view,
/// receiving the tab's `Router` (inject it into the tree only for converted
/// tabs). `hidesNavBar` hides the UIKit nav bar so an as-yet-unconverted tab's
/// own inner SwiftUI `NavigationStack` keeps owning the chrome — no double bar.
struct AppTab {
    let tag: Int
    let title: String
    let systemImage: String
    let hidesNavBar: Bool
    let makeRoot: (Router) -> AnyView
}

/// The app shell: a real UIKit `UITabBarController` hosting one
/// `UINavigationController` per tab. The iOS 26 floating Liquid Glass tab bar is
/// kept as a PERSISTENT layer — pushed pages do not hide it (the floating bar
/// can't be slid in lockstep with an interactive pop, so instead of fighting it
/// the bar simply stays and pages render with it in place).
struct AppShell: UIViewControllerRepresentable {
    @Binding var selection: Int
    let env: AppEnvironment
    let tabs: [AppTab]
    let badge: (Int) -> String?

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIViewController(context: Context) -> UITabBarController {
        let tabBarController = UITabBarController()
        tabBarController.delegate = context.coordinator
        // Keep the iOS 26 floating Liquid Glass bar (no appearance override). It
        // stays visible as a persistent layer; pushed pages render with it in
        // place rather than hiding it.

        var controllers: [UIViewController] = []
        for tab in tabs {
            let router = Router(env: env)
            let host = UIHostingController(rootView: tab.makeRoot(router))
            let nav = AppNavController(rootViewController: host)
            router.nav = nav
            context.coordinator.routers.append(router)
            nav.setNavigationBarHidden(tab.hidesNavBar, animated: false)
            nav.tabBarItem = UITabBarItem(title: tab.title,
                                          image: UIImage(systemName: tab.systemImage),
                                          tag: tab.tag)
            controllers.append(nav)
        }
        tabBarController.setViewControllers(controllers, animated: false)
        tabBarController.selectedIndex = min(max(selection, 0), max(controllers.count - 1, 0))
        context.coordinator.tabBarController = tabBarController
        return tabBarController
    }

    func updateUIViewController(_ tabBarController: UITabBarController, context: Context) {
        if tabBarController.selectedIndex != selection,
           selection >= 0, selection < (tabBarController.viewControllers?.count ?? 0) {
            tabBarController.selectedIndex = selection
        }
        for (i, item) in (tabBarController.tabBar.items ?? []).enumerated() where i < tabs.count {
            item.badgeValue = badge(tabs[i].tag)
        }
    }

    final class Coordinator: NSObject, UITabBarControllerDelegate {

        @Binding var selection: Int
        weak var tabBarController: UITabBarController?
        var routers: [Router] = []
        private let feedback = UISelectionFeedbackGenerator()

        init(selection: Binding<Int>) { _selection = selection }

        func tabBarController(_ tabBarController: UITabBarController,
                              didSelect viewController: UIViewController) {
            feedback.selectionChanged()
            let idx = tabBarController.selectedIndex
            if selection != idx { selection = idx }
        }
    }
}

/// Per-tab navigation controller. Hardens the interactive edge-swipe-back so it
/// never sticks (the documented frozen-gesture bug), keeping the system back
/// chevron + free right-slide. The tab bar is persistent (not hidden on push),
/// so the pushed page just slides off on back, revealing the list under the bar.
final class AppNavController: UINavigationController, UIGestureRecognizerDelegate, UINavigationControllerDelegate {
    private var duringPush = false

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        interactivePopGestureRecognizer?.delegate = self
    }

    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        duringPush = true
        super.pushViewController(viewController, animated: animated)
    }

    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController, animated: Bool) {
        duringPush = false
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer == interactivePopGestureRecognizer else { return true }
        return viewControllers.count > 1 && !duringPush
    }
}
