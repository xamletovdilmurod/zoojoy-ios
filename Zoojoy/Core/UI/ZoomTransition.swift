import SwiftUI

extension View {
    /// Marks this view as the source of a zoom navigation transition — the
    /// card/image the destination appears to grow out of. Pair with
    /// `zoomTarget(id:in:)` on the destination using the SAME id + namespace.
    /// No-op below iOS 18 (falls back to the standard push/present).
    @ViewBuilder
    func zoomSource(id: some Hashable, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// Applies the zoom navigation transition to a destination view so it
    /// animates out of its matching `zoomSource(id:in:)`. No-op below iOS 18.
    @ViewBuilder
    func zoomTarget(id: some Hashable, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}
