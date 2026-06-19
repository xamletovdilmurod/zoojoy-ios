import SwiftUI

/// Lightweight scroll-offset plumbing for sticky/collapsing headers.
///
/// Usage:
///   ScrollView {
///       VStack {
///           ScrollOffsetReporter(space: "home")   // FIRST child
///           …content…
///       }
///   }
///   .coordinateSpace(name: "home")
///   .onScrollOffsetChange { offset in self.scrollY = offset }
///
/// `offset` is 0 at rest and goes NEGATIVE as the content scrolls up.
struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Drop as the FIRST view inside a ScrollView's content stack. Publishes the
/// scroll offset via `ScrollOffsetKey` (paired with `.coordinateSpace(name:)`).
struct ScrollOffsetReporter: View {
    let space: String
    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(key: ScrollOffsetKey.self,
                                   value: geo.frame(in: .named(space)).minY)
        }
        .frame(height: 0)
    }
}

extension View {
    func onScrollOffsetChange(_ action: @escaping (CGFloat) -> Void) -> some View {
        onPreferenceChange(ScrollOffsetKey.self, perform: action)
    }
}
