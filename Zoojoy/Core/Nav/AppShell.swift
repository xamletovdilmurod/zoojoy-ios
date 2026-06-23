import SwiftUI
import UIKit

/// One tab in the UIKit shell. `makeRoot` builds the tab's root SwiftUI view,
/// receiving the shared `Router` (inject it into the tree only for converted
/// tabs). `hidesNavBar` hides the per-tab nav bar so an as-yet-unconverted tab's
/// own inner SwiftUI `NavigationStack` keeps owning the chrome — no double bar.
struct AppTab {
    let tag: Int
    let title: String
    let systemImage: String
    let hidesNavBar: Bool
    let makeRoot: (Router) -> AnyView
}

/// The app shell: a `UITabBarController` (the persistent tab bar lives here, on
/// the tab roots) wrapped in an OUTER `UINavigationController`. Detail pages
/// (chats, etc.) are pushed onto the OUTER nav, so each opens as a NEW PAGE that
/// slides in over the whole tab shell — covering the tab bar, which stays static
/// behind it — and the system back-swipe slides it off to reveal the bar again.
struct AppShell: UIViewControllerRepresentable {
    @Binding var selection: Int
    let env: AppEnvironment
    let tabs: [AppTab]
    let badge: (Int) -> String?

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIViewController(context: Context) -> AppNavController {
        let tabBarController = UITabBarController()
        tabBarController.delegate = context.coordinator

        // ONE router that pushes every detail onto the OUTER nav (over the whole
        // tab shell). Tabs share it, so a page opened from any tab slides in over
        // the static bar.
        let outerNav = AppNavController()
        let router = Router(env: env)
        router.nav = outerNav
        context.coordinator.router = router

        var controllers: [UIViewController] = []
        for tab in tabs {
            let host = UIHostingController(rootView: tab.makeRoot(router))
            // A per-tab nav purely carries the tab ROOT's title/toolbar; it never
            // pushes (all pushes go to the outer nav).
            let nav = UINavigationController(rootViewController: host)
            nav.setNavigationBarHidden(tab.hidesNavBar, animated: false)
            nav.tabBarItem = UITabBarItem(title: tab.title,
                                          image: UIImage(systemName: tab.systemImage),
                                          tag: tab.tag)
            controllers.append(nav)
        }
        tabBarController.setViewControllers(controllers, animated: false)
        tabBarController.selectedIndex = min(max(selection, 0), max(controllers.count - 1, 0))
        context.coordinator.tabBarController = tabBarController

        outerNav.tabShellRoot = tabBarController
        outerNav.setViewControllers([tabBarController], animated: false)
        outerNav.setNavigationBarHidden(true, animated: false)
        return outerNav
    }

    func updateUIViewController(_ outerNav: AppNavController, context: Context) {
        guard let tabBarController = context.coordinator.tabBarController else { return }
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
        var router: Router?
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

/// The OUTER navigation controller. Its root is the tab shell (where the nav bar
/// is hidden so the tabs own their chrome); pushed detail pages show its nav bar
/// (back chevron + title) and cover the tab shell. Hardens the interactive
/// edge-swipe-back so it never sticks (the documented frozen-gesture bug).
final class AppNavController: UINavigationController, UIGestureRecognizerDelegate, UINavigationControllerDelegate {
    weak var tabShellRoot: UIViewController?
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
                              willShow viewController: UIViewController, animated: Bool) {
        // No bar over the tab shell (the tabs own their chrome); show the bar for
        // pushed detail pages so they get a back chevron + title.
        setNavigationBarHidden(viewController === tabShellRoot, animated: animated)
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
