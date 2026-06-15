import SwiftUI
import ContactsUI
import Contacts

/// Thin SwiftUI bridge over `CNContactPickerViewController` — the system
/// contact picker. Mirrors the «Контакт» option in the RN attachment sheet.
///
/// The Zoojoy backend has no dedicated contact message field (see
/// `api/views.py` message-create — only text/image/attachment/voice/circle/
/// location are accepted), so a picked contact is sent as a tidy plaintext
/// card: name + phone(s). This is the faithful port of the RN behaviour
/// where a contact collapses to a shareable text snippet.
struct ContactPicker: UIViewControllerRepresentable {
    /// Returns a formatted contact-card string ready to send as a message,
    /// or nil if the user cancelled.
    let onPick: (_ text: String) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        // Only surface contacts that have at least one phone number.
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        return picker
    }

    func updateUIViewController(_ uiViewController: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let parent: ContactPicker
        init(_ parent: ContactPicker) { self.parent = parent }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            parent.onPick(Self.format(contact))
            parent.dismiss()
        }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
            parent.dismiss()
        }

        /// "👤 Имя Фамилия\n📞 +998 ..." — a compact contact card.
        static func format(_ contact: CNContact) -> String {
            var lines: [String] = []
            let name = CNContactFormatter.string(from: contact, style: .fullName)
                ?? [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            lines.append("👤 \(name.isEmpty ? "Контакт" : name)")
            for phone in contact.phoneNumbers {
                lines.append("📞 \(phone.value.stringValue)")
            }
            if let email = contact.emailAddresses.first {
                lines.append("✉️ \(email.value as String)")
            }
            return lines.joined(separator: "\n")
        }
    }
}
