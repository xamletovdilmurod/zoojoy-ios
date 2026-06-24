import SwiftUI

/// Scroll-offset plumbing for sticky / collapsing headers.
///
/// Usage:
///   ScrollView {
///       VStack {
///           ScrollOffsetReporter(space: "home")   // FIRST child (iOS 17 fallback)
///           …content…
///       }
///   }
///   .scrollOffset(space: "home") { self.scrollY = $0 }
///
/// `scrollY` is 0 at rest and grows POSITIVE as the content scrolls up.
struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Drop as the FIRST view inside a ScrollView's content stack. Publishes the
/// scroll offset via `ScrollOffsetKey` — only used by the iOS 17 fallback path
/// of `.scrollOffset(space:_:)`; harmless on iOS 18+.
struct ScrollOffsetReporter: View {
    let space: String
    var body: some View {
        // Attach the GeometryReader as a BACKGROUND of a concretely-sized
        // view (mirrors the working pattern in ConversationView). A standalone
        // GeometryReader with a 0-height frame doesn't reliably publish.
        Color.clear
            .frame(height: 0.5)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ScrollOffsetKey.self,
                                           value: geo.frame(in: .named(space)).minY)
                }
            )
    }
}

extension View {
    /// Pins this view to the top of its enclosing ScrollView: it scrolls
    /// (lifts) with the content until it reaches the top, then sticks there.
    /// One real view — no duplicate/appearing bar — driven by `visualEffect`
    /// over the `.scrollView` coordinate space, so it never touches @State and
    /// never janks. Give the view an opaque background so content scrolls
    /// cleanly underneath, and a high `zIndex` so it stays on top.
    func stickyScrollTop() -> some View {
        visualEffect { content, proxy in
            let minY = proxy.frame(in: .scrollView).minY
            return content.offset(y: minY < 0 ? -minY : 0)
        }
        .zIndex(10)
    }

    /// Telegram-style profile-avatar motion driven by scroll position (no
    /// @State): grows on pull-down (stretchy), and shrinks + parallax-fades as
    /// it scrolls up toward the nav bar, handing off to a compact avatar+name
    /// in the nav title. A small dead-band around the rest position keeps it
    /// at scale 1 when idle.
    func scrollAvatarEffect() -> some View {
        visualEffect { content, proxy in
            let minY = proxy.frame(in: .scrollView).minY
            let scale: CGFloat
            if minY > 40 {
                scale = min(1.5, 1 + (minY - 40) / 220)   // pull-down: grow
            } else if minY < 0 {
                scale = max(0.5, 1 + minY / 200)           // scroll-up: shrink
            } else {
                scale = 1
            }
            let fade: CGFloat = minY < -30 ? max(0, 1 + (minY + 30) / 110) : 1
            return content
                .scaleEffect(scale, anchor: .center)
                .opacity(fade)
                .offset(y: minY < 0 ? -minY * 0.35 : 0)    // linger as it leaves
        }
    }

    /// Telegram-style stretchy photo HEADER driven 1:1 by scroll geometry (no
    /// @State, render-side): on pull-down the full-bleed header grows from its
    /// top edge so the image rubber-bands, staying pinned to the top; scrolling
    /// up it just lifts away with the content. Apply to a top-anchored header
    /// that is the FIRST child of the scrolling content (its `.scrollView` minY
    /// then equals the scroll offset: positive on pull-down). A dead-band keeps
    /// it at scale 1 when idle — a view pushed via a NavigationLink inside a
    /// List does NOT settle to minY == 0 at rest, and any positive minY here
    /// would scale the full-bleed header > 1 (shifting the overlaid name off the
    /// left and over-widening the page). Reduce Motion disables the stretch.
    /// Uses `scaleEffect` (not `.frame`) so it never re-lays-out the body.
    func scrollHeaderStretch(reduceMotion: Bool) -> some View {
        visualEffect { content, proxy in
            let minY = proxy.frame(in: .scrollView).minY
            let pull = (!reduceMotion && minY > 40) ? (minY - 40) : 0
            let height = proxy.size.height
            let scale = (pull > 0 && height > 0) ? (height + pull) / height : 1
            return content
                .scaleEffect(scale, anchor: .top)
                .offset(y: -pull)
        }
    }

    /// Reports how far the scroll is from the BOTTOM (0 at the bottom, growing
    /// positive as the user scrolls up). iOS 18+ only — uses the reliable
    /// `onScrollGeometryChange` (the GeometryReader+coordinateSpace+preference
    /// approach does NOT fire on iOS 26). On iOS 17 this is a no-op; callers
    /// keep their BottomOffsetKey path for that fallback.
    @ViewBuilder
    func scrollBottomDistance(_ action: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentSize.height - geo.contentOffset.y - geo.containerSize.height
            } action: { _, newValue in
                action(newValue)
            }
        } else {
            self
        }
    }

    /// Fires once when the user begins an interactive drag of the enclosing
    /// ScrollView. iOS 18+ only via `onScrollPhaseChange`; a no-op on iOS 17
    /// (where the per-frame geometry callbacks that need cancelling don't fire).
    @ViewBuilder
    func onUserScrollBegan(_ action: @escaping () -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollPhaseChange { _, newPhase in
                if newPhase == .interacting { action() }
            }
        } else {
            self
        }
    }

    /// Reports the enclosing ScrollView's vertical offset: 0 at rest, growing
    /// POSITIVE as content scrolls up. iOS 18+ uses the native, reliable
    /// `onScrollGeometryChange`; iOS 17 falls back to a coordinate-space probe
    /// (requires a `ScrollOffsetReporter` as the first child of the content).
    @ViewBuilder
    func scrollOffset(space: String, _ action: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newValue in
                action(newValue)
            }
        } else {
            self.coordinateSpace(name: space)
                .onPreferenceChange(ScrollOffsetKey.self) { action(-$0) }
        }
    }

    /// Collapsing-greeting motion driven 1:1 by scroll geometry (no @State,
    /// render-side): as the content scrolls up the greeting shrinks toward its
    /// leading edge, fades out, and parallax-lingers (leaves slightly slower
    /// than the feed). Reduce Motion keeps ONLY the opacity cross-fade.
    func collapsingGreeting(distance: CGFloat = 56, reduceMotion: Bool) -> some View {
        visualEffect { content, proxy in
            let minY = proxy.frame(in: .scrollView).minY
            let p = min(1, max(0, -minY / distance))
            if reduceMotion {
                return content
                    .scaleEffect(1, anchor: .leading)
                    .opacity(1 - p)
                    .offset(y: 0)
            }
            return content
                .scaleEffect(1 - 0.10 * p, anchor: .leading)
                .opacity(1 - p)
                .offset(y: minY < 0 ? -minY * 0.35 : 0)
        }
    }
}
