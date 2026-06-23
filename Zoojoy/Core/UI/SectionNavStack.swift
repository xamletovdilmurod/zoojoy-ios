import SwiftUI

/// True while a view is being shown as a section INSIDE the «Ещё» (More)
/// menu, which already supplies one NavigationStack. Section views read this
/// (via `.sectionNavStack()`) to avoid nesting a second stack — nesting is
/// what produced the double back button on every card→detail push.
private struct InMoreMenuKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var inMoreMenu: Bool {
        get { self[InMoreMenuKey.self] }
        set { self[InMoreMenuKey.self] = newValue }
    }
}

private struct SectionNavStack: ViewModifier {
    @Environment(\.inMoreMenu) private var inMoreMenu
    @Environment(\.router) private var router
    func body(content: Content) -> some View {
        if inMoreMenu || router != nil {
            // A stack already owns this view — the More menu's, or the outer
            // UIKit router's. Render bare so the section's title/toolbar and
            // pushed details get exactly one (system) back button.
            content
        } else {
            // Standalone (e.g. opened as a Home modal) — supply our own stack.
            NavigationStack { content }
        }
    }
}

extension View {
    /// Wrap a section view in its own `NavigationStack` ONLY when it isn't
    /// already inside the More menu's stack. Replaces a bare `NavigationStack`
    /// at a section's root so the same view works both standalone (Home) and
    /// embedded (More) without ever stacking two NavigationStacks.
    func sectionNavStack() -> some View { modifier(SectionNavStack()) }
}
