import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The native iOS camera capture screen (the system PHOTO / VIDEO UI with
/// flash, flip and capture button) for shooting a story photo or video on the
/// spot — the Telegram-style "open the camera to add a story" flow. Wraps
/// `UIImagePickerController(sourceType: .camera)`; returns a still image or a
/// recorded movie file URL. Camera-only (no simulator); permissions live in
/// Info.plist (NSCameraUsageDescription / NSMicrophoneUsageDescription).
struct CameraCapture: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    var onVideo: (URL) -> Void
    var onCancel: () -> Void
    /// Open straight onto the video recorder instead of the still-photo UI.
    /// Default keeps every existing call site (story/photo) on photo capture.
    var startInVideoMode: Bool = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        // Fall back to the photo library if a camera isn't available (e.g.
        // simulator) so the control never crashes on present.
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        // In video mode offer movie only so the picker truly opens on the
        // record screen (dual types can still land on the photo UI).
        picker.mediaTypes = startInVideoMode
            ? [UTType.movie.identifier]
            : [UTType.image.identifier, UTType.movie.identifier]
        picker.videoQuality = .typeHigh
        picker.videoMaximumDuration = 60
        if picker.sourceType == .camera {
            picker.cameraCaptureMode = startInVideoMode ? .video : .photo
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraCapture
        init(_ parent: CameraCapture) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                parent.onVideo(url)
            } else if let edited = info[.editedImage] as? UIImage {
                parent.onImage(edited)
            } else if let original = info[.originalImage] as? UIImage {
                parent.onImage(original)
            } else {
                parent.onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }
    }
}
