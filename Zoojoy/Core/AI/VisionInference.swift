import Vision
import CoreML
import UIKit

/// A single on-device classification result.
struct Classification: Sendable {
    let label: String
    let confidence: Float
}

/// Reusable on-device image classifier around any Core ML image model (Create ML
/// image classifiers return `VNClassificationObservation`s). Vision bakes in the
/// resize/crop/normalize the model was trained with, so there is nothing to keep
/// in sync on this side. Runs off the main actor.
actor ImageClassifier {
    private let vnModel: VNCoreMLModel

    init(_ model: MLModel) throws {
        vnModel = try VNCoreMLModel(for: model)
    }

    /// Top-k classifications, highest confidence first.
    func classify(_ image: UIImage, topK: Int = 3) async throws -> [Classification] {
        guard let cg = image.cgImage else { return [] }
        let request = VNCoreMLRequest(model: vnModel)
        request.imageCropAndScaleOption = .centerCrop
        try VNImageRequestHandler(cgImage: cg, orientation: .up).perform([request])
        let obs = (request.results as? [VNClassificationObservation]) ?? []
        return obs.prefix(topK).map { Classification(label: $0.identifier, confidence: $0.confidence) }
    }
}

/// On-device image "fingerprint" for the lost-pet matcher. Uses Apple's built-in
/// `VNGenerateImageFeaturePrintRequest` — a general visual embedding that needs
/// no trained model, no data, and never leaves the device. Compare two prints
/// with `distance` (smaller = more similar).
///
/// Note: feature-print vectors are Vision-revision-locked — only compare prints
/// computed on the same OS/Vision version. For the on-device match flow (compute
/// both the query and the gallery prints on this device) that's always satisfied.
enum ImageFingerprint {
    static func compute(_ image: UIImage) throws -> VNFeaturePrintObservation? {
        guard let cg = image.cgImage else { return nil }
        let req = VNGenerateImageFeaturePrintRequest()
        req.imageCropAndScaleOption = .centerCrop
        try VNImageRequestHandler(cgImage: cg, orientation: .up).perform([req])
        return req.results?.first as? VNFeaturePrintObservation
    }

    /// L2 distance between two feature prints; smaller = more visually similar.
    /// Returns `.greatestFiniteMagnitude` if the comparison fails.
    static func distance(_ a: VNFeaturePrintObservation, _ b: VNFeaturePrintObservation) -> Float {
        var d = Float.greatestFiniteMagnitude
        try? a.computeDistance(&d, to: b)
        return d
    }
}
