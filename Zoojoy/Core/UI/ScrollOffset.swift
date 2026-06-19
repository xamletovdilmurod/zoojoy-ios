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
}
