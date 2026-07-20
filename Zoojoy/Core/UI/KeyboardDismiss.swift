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
        // Retry until the view is actually in a window — the old one-shot
        // `guard let window` silently gave up when the window wasn't ready
        // (common on first appear / inside sheets), leaving the recognizer
        // never installed, so tapping outside didn't dismiss the keyboard.
        func install(_ attempt: Int) {
            guard let window = uiView.window else {
                if attempt < 15 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { install(attempt + 1) }
                }
                return
            }
            let already = window.gestureRecognizers?.contains { $0 is KeyboardDismissTap } ?? false
            if already { return }
            let tap = KeyboardDismissTap(target: context.coordinator,
                                         action: #selector(Coordinator.fire))
            tap.cancelsTouchesInView = false
            tap.delegate = context.coordinator
            window.addGestureRecognizer(tap)
        }
        DispatchQueue.main.async { install(0) }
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

        /// Ignore taps that land on text input (or its caret / selection edit
        /// menu / any control). Without this, tapping the field to reposition
        /// the caret or to hit "Paste" also fired this window-level tap →
        /// resignFirstResponder → the keyboard dismissed before the field
        /// could act, so paste never worked. Now text editing behaves natively;
        /// only taps on genuinely empty background dismiss the keyboard.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextField || current is UITextView || current is UIControl {
                    return false
                }
                let name = String(describing: type(of: current))
                if name.contains("TextField") || name.contains("TextView")
                    || name.contains("TextInput") || name.contains("Selection")
                    || name.contains("EditMenu") || name.contains("Callout") {
                    return false
                }
                view = current.superview
            }
            return true
        }
    }
}
