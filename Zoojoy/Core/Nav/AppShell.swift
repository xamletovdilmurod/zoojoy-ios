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
    /// When set, tapping this tab item runs the action instead of switching
    /// tabs (a launcher item — e.g. the Zoya assistant button in the bar).
    var action: (() -> Void)? = nil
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
            if let action = tab.action {
                context.coordinator.actions[tab.tag] = action
            }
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
            // A programmatic switch (the guided tour, a deep-link) cross-dissolves
            // rather than hard-cutting. A direct tab tap already matches selection
            // here, so this path never runs for taps — they stay instant + native.
            if let container = tabBarController.view, !UIAccessibility.isReduceMotionEnabled {
                UIView.transition(with: container, duration: 0.28,
                                  options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    tabBarController.selectedIndex = selection
                }
            } else {
                tabBarController.selectedIndex = selection
            }
        }
        for (i, item) in (tabBarController.tabBar.items ?? []).enumerated() where i < tabs.count {
            item.badgeValue = badge(tabs[i].tag)
        }
    }

    final class Coordinator: NSObject, UITabBarControllerDelegate {
        @Binding var selection: Int
        weak var tabBarController: UITabBarController?
        var router: Router?
        /// Launcher tabs: tag → action run INSTEAD of selecting the tab.
        var actions: [Int: () -> Void] = [:]
        private let feedback = UISelectionFeedbackGenerator()

        init(selection: Binding<Int>) { _selection = selection }

        func tabBarController(_ tabBarController: UITabBarController,
                              shouldSelect viewController: UIViewController) -> Bool {
            let tag = viewController.tabBarItem.tag
            if let action = actions[tag] {
                feedback.selectionChanged()
                action()
                return false
            }
            return true
        }

        func tabBarController(_ tabBarController: UITabBarController,
                              didSelect viewController: UIViewController) {
            feedback.selectionChanged()
            let idx = tabBarController.selectedIndex
            if selection != idx { selection = idx }
        }
    }
}

/// Marker for pushed hosting controllers that bring their OWN navigation
/// chrome (a `SectionPage` with its inner NavigationStack) — the outer nav
/// hides its bar for them so exactly one bar is on screen.
protocol OwnsNavChrome: AnyObject {}
final class ChromeOwningHostingController<Content: View>: UIHostingController<Content>, OwnsNavChrome {}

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
        // No bar over the tab shell (the tabs own their chrome) or over pages
        // that bring their own bar; show it for ordinary pushed detail pages.
        setNavigationBarHidden(viewController === tabShellRoot || viewController is OwnsNavChrome,
                               animated: animated)
    }

    func navigationController(_ navigationController: UINavigationController,
                              didShow viewController: UIViewController, animated: Bool) {
        duringPush = false
        // Returning to the tab shell: clear any residual push-parallax transform
        // and force a relayout, so the tab bar can never settle a few points
        // above its true position after a pop.
        if viewController === tabShellRoot {
            viewController.view.transform = .identity
            viewController.view.setNeedsLayout()
            viewController.view.layoutIfNeeded()
        }
    }

    func navigationController(_ navigationController: UINavigationController,
                              animationControllerFor operation: UINavigationController.Operation,
                              from fromVC: UIViewController,
                              to toVC: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        // Custom smooth PUSH only. Pop returns nil → the system pop animation
        // and the interactive edge-swipe keep working untouched.
        guard operation == .push, !UIAccessibility.isReduceMotionEnabled else { return nil }
        return SmoothPushAnimator()
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer == interactivePopGestureRecognizer else { return true }
        return viewControllers.count > 1 && !duringPush
    }
}

/// Telegram-style page-open: the new page glides in from the right on a soft
/// spring while the old one parallaxes left under a gentle dim. Ends in the
/// exact final state of a default push, so the (system) pop matches cleanly.
private final class SmoothPushAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    func transitionDuration(using ctx: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.42 }

    func animateTransition(using ctx: any UIViewControllerContextTransitioning) {
        guard let toVC = ctx.viewController(forKey: .to),
              let fromVC = ctx.viewController(forKey: .from) else { return ctx.completeTransition(false) }
        let container = ctx.containerView
        let width = container.bounds.width

        let dim = UIView(frame: container.bounds)
        dim.backgroundColor = UIColor.black.withAlphaComponent(0)
        container.addSubview(dim)

        toVC.view.frame = ctx.finalFrame(for: toVC)
        toVC.view.transform = CGAffineTransform(translationX: width, y: 0)
        toVC.view.layer.shadowColor = UIColor.black.cgColor
        toVC.view.layer.shadowOpacity = 0.18
        toVC.view.layer.shadowRadius = 12
        toVC.view.layer.shadowOffset = CGSize(width: -4, height: 0)
        container.addSubview(toVC.view)

        let spring = UIViewPropertyAnimator(duration: transitionDuration(using: ctx),
                                            controlPoint1: CGPoint(x: 0.22, y: 1.0),
                                            controlPoint2: CGPoint(x: 0.36, y: 1.0))
        spring.addAnimations {
            toVC.view.transform = .identity
            fromVC.view.transform = CGAffineTransform(translationX: -width * 0.3, y: 0)
            dim.backgroundColor = UIColor.black.withAlphaComponent(0.12)
        }
        spring.addCompletion { _ in
            fromVC.view.transform = .identity
            toVC.view.layer.shadowOpacity = 0
            dim.removeFromSuperview()
            ctx.completeTransition(!ctx.transitionWasCancelled)
        }
        spring.startAnimation()
    }
}
