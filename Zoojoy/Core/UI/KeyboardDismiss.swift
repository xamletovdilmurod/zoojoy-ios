import SwiftUI

extension View {
    /// Dismiss the keyboard when the user taps outside a text field.
    /// Uses `simultaneousGesture` so taps still reach buttons/links
    /// underneath — it only *also* resigns first responder.
    func dismissKeyboardOnTap() -> some View {
        simultaneousGesture(
            TapGesture().onEnded {
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                )
            }
        )
    }

    /// Programmatically hide the keyboard.
    func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
        )
    }
}
