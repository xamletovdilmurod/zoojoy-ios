import SwiftUI

/// A router-pushed page that OWNS its navigation chrome: it supplies the one
/// NavigationStack — so a section's internal `NavigationLink` /
/// `navigationDestination` pushes work exactly as they did inside the old
/// «Ещё» menu — while the outer UIKit bar is hidden for it (see
/// `OwnsNavChrome`). A leading chevron on the section root pops the outer nav;
/// pushed inner details get the stack's own system back.
struct SectionPage<Content: View>: View {
    @Environment(\.router) private var router
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            content()
                .environment(\.inMoreMenu, true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { router?.pop() } label: {
                            Image(systemName: "chevron.backward")
                                .fontWeight(.semibold)
                        }
                        .accessibilityLabel(t("common.back", "Назад"))
                    }
                }
        }
    }
}

/// Row link for a self-navigating section: with a router it pushes the section
/// wrapped in a `SectionPage` (own stack, outer bar hidden); without one (a
/// sheet that already has a stack) it falls back to a plain NavigationLink.
struct SectionLink<Label: View, Content: View>: View {
    @Environment(\.router) private var router
    @ViewBuilder var content: () -> Content
    @ViewBuilder var label: () -> Label

    var body: some View {
        if let router {
            Button { router.push(SectionPage(content: content), ownsChrome: true) } label: { label() }
                .buttonStyle(.plain)
        } else {
            NavigationLink { content() } label: { label() }
        }
    }
}
