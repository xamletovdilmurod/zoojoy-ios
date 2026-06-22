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

/// The app shell: a real UIKit `UITabBarController` (so `hidesBottomBarWhenPushed`
/// works — SwiftUI's `TabView` is not a `UITabBarController` on iOS 26) hosting
/// one `UINavigationController` per tab. The tab bar uses a classic opaque
/// `UITabBarAppearance` (not the iOS 26 floating Liquid Glass pill) so UIKit
/// slides it in lockstep with `hidesBottomBarWhenPushed` on the interactive pop.
struct AppShell: UIViewControllerRepresentable {
    @Binding var selection: Int
    let env: AppEnvironment
    let tabs: [AppTab]
    let badge: (Int) -> String?

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIViewController(context: Context) -> UITabBarController {
        let tabBarController = UITabBarController()
        tabBarController.delegate = context.coordinator

        // Classic opaque, edge-pinned bar — NOT the iOS 26 floating Liquid Glass
        // pill. The floating bar is composited outside the nav controller's
        // transition hierarchy, so UIKit can't slide it in lockstep with an
        // interactive swipe-back (confirmed iOS 26 regression). An opaque
        // appearance reverts to a bottom-edge bar that slides with the list
        // exactly like Telegram. (Telegram-night #232E3C dark / secondary light.)
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.137, green: 0.180, blue: 0.235, alpha: 1)
                : .secondarySystemBackground
        }
        tabBarController.tabBar.standardAppearance = tabAppearance
        tabBarController.tabBar.scrollEdgeAppearance = tabAppearance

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
/// never sticks (the documented frozen-gesture bug) and so the tab bar slides
/// back in smoothly with the list on pop / cancelled swipe — keeping the
/// system back chevron and the native hidesBottomBarWhenPushed coordination.
final class AppNavController: UINavigationController, UIGestureRecognizerDelegate, UINavigationControllerDelegate {
    private var duringPush = false
    /// Tracks the tab bar's intended visibility so we only animate it when it
    /// actually flips (push into / pop out of a bar-hiding screen).
    private var barShown = true

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        interactivePopGestureRecognizer?.delegate = self
    }

    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        duringPush = true
        super.pushViewController(viewController, animated: animated)
    }

    /// The iOS 26 floating tab bar pops full-width at the start of an interactive
    /// pop instead of sliding with the list (Apple regression). We override that:
    /// drive the bar's own horizontal translation through the transition
    /// coordinator so it slides in from the left LOCKED to the (interactive)
    /// gesture, in lockstep with the incoming list — Telegram-style.
    func navigationController(_ navigationController: UINavigationController,
                              willShow viewController: UIViewController, animated: Bool) {
        guard let tabBar = tabBarController?.tabBar else { return }
        // The bar is hidden while ANY screen in the resulting stack hides it.
        let target = !navigationController.viewControllers.contains { $0.hidesBottomBarWhenPushed }
        guard target != barShown else { return }
        barShown = target

        let off = CGAffineTransform(translationX: -(tabBar.frame.maxX + 24), y: 0)
        guard let coordinator = transitionCoordinator else {
            tabBar.transform = target ? .identity : off
            return
        }
        // Start at the opposite end, then interpolate alongside the transition.
        tabBar.transform = target ? off : .identity
        coordinator.animate(alongsideTransition: { _ in
            tabBar.transform = target ? .identity : off
        }, completion: { ctx in
            if ctx.isCancelled {
                self.barShown = !target
                tabBar.transform = target ? off : .identity
            } else {
                tabBar.transform = target ? .identity : off
            }
        })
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
