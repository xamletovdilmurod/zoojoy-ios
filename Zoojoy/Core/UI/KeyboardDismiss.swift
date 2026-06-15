import SwiftUI
import UIKit

extension View {
    /// Dismiss the keyboard when the user taps outside a text field.
    ///
    /// Installs a single window-level `UITapGestureRecognizer` with
    /// `cancelsTouchesInView = false`, so the tap resigns first responder
    /// *and* still reaches buttons, `NavigationLink`s and `PhotosPicker`s
    /// underneath. A SwiftUI `simultaneousGesture(TapGesture())` does NOT —
    /// inside a `List`/`Form` it swallows the row's own tap, leaving every
    /// control dead. The recognizer is idempotent per window.
    func dismissKeyboardOnTap() -> some View {
        background(KeyboardDismissInstaller().allowsHitTesting(false))
    }

    /// Programmatically hide the keyboard.
    func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
        )
    }
}

/// Marker subclass so we can detect an already-installed recognizer.
private final class KeyboardDismissTap: UITapGestureRecognizer {}

private struct KeyboardDismissInstaller: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            guard let window = uiView.window else { return }
            let already = window.gestureRecognizers?.contains { $0 is KeyboardDismissTap } ?? false
            if already { return }
            let tap = KeyboardDismissTap(target: context.coordinator,
                                         action: #selector(Coordinator.fire))
            tap.cancelsTouchesInView = false
            tap.delegate = context.coordinator
            window.addGestureRecognizer(tap)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        @objc func fire() {
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
            )
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}
