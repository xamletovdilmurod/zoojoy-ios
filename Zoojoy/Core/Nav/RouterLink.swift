import SwiftUI

private struct RouterKey: EnvironmentKey { static let defaultValue: Router? = nil }
extension EnvironmentValues {
    var router: Router? {
        get { self[RouterKey.self] }
        set { self[RouterKey.self] = newValue }
    }
}

/// Drop-in replacement for `NavigationLink { dest } label: { ... }`: when a
/// `Router` is in the environment (a UIKit-shell tab) it pushes through the
/// router; otherwise it falls back to a real `NavigationLink` (modals and
/// not-yet-converted screens keep working). Used to convert tab push chains
/// with a one-token swap.
struct RouterLink<Label: View, Destination: View>: View {
    @Environment(\.router) private var router
    @ViewBuilder var destination: () -> Destination
    @ViewBuilder var label: () -> Label

    init(@ViewBuilder destination: @escaping () -> Destination,
         @ViewBuilder label: @escaping () -> Label) {
        self.destination = destination
        self.label = label
    }

    var body: some View {
        if let router {
            Button { router.push(destination()) } label: { label() }
                .buttonStyle(.plain)
        } else {
            NavigationLink { destination() } label: { label() }
        }
    }
}

extension View {
    /// Drop-in for `.navigationDestination(item:)` with an Identifiable item:
    /// pushes through the router when present, else falls back to SwiftUI. For
    /// non-Identifiable Int? triggers, call `router.push(...)` from the action
    /// directly instead.
    @ViewBuilder
    func routerDestination<Item: Identifiable & Hashable, Destination: View>(
        item: Binding<Item?>,
        @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        modifier(RouterItemDestination(item: item, build: destination))
    }
}

private struct RouterItemDestination<Item: Identifiable & Hashable, Destination: View>: ViewModifier {
    @Environment(\.router) private var router
    @Binding var item: Item?
    let build: (Item) -> Destination

    func body(content: Content) -> some View {
        if router == nil {
            content.navigationDestination(item: $item, destination: build)
        } else {
            content.onChange(of: item?.id) { _, newValue in
                guard newValue != nil, let value = item, let router else { return }
                router.push(build(value))
                item = nil
            }
        }
    }
}
