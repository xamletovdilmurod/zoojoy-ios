import SwiftUI
import UIKit

/// Makes the chat's navigation bar fully transparent — no background fill AND
/// no bottom hairline separator — so the glass header shapes float over the
/// conversation. `.toolbarBackground(.hidden)` drops the fill but not the
/// shadow line; only a UINavigationBarAppearance with a clear shadowColor
/// removes the separator. Scoped: it saves the previous appearance on appear
/// and restores it on disappear, so other screens (the chat list) keep their
/// normal bar.
struct ChatNavBarStyler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Styler { Styler() }
    func updateUIViewController(_ uiViewController: Styler, context: Context) {}

    final class Styler: UIViewController {
        private var savedStandard: UINavigationBarAppearance?
        private var savedScrollEdge: UINavigationBarAppearance?
        private var savedCompact: UINavigationBarAppearance?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard let bar = navigationController?.navigationBar else { return }
            savedStandard = bar.standardAppearance
            savedScrollEdge = bar.scrollEdgeAppearance
            savedCompact = bar.compactAppearance

            let clear = UINavigationBarAppearance()
            clear.configureWithTransparentBackground()
            clear.backgroundColor = .clear
            clear.shadowColor = .clear          // kills the bottom separator line
            bar.standardAppearance = clear
            bar.scrollEdgeAppearance = clear
            bar.compactAppearance = clear
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let bar = navigationController?.navigationBar else { return }
            // Restore each slot from its OWN saved value (symmetric).
            if let savedStandard { bar.standardAppearance = savedStandard }
            bar.scrollEdgeAppearance = savedScrollEdge
            bar.compactAppearance = savedCompact
        }
    }
}
