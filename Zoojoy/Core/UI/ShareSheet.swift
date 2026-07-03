import SwiftUI
import UIKit

/// System share sheet (UIActivityViewController) — save to Files, AirDrop,
/// share to other apps. Present with `.sheet`.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Identifiable URL wrapper for `.sheet(item:)`.
struct ShareURLItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
