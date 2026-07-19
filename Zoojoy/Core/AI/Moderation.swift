import Vision
import CoreImage
import UIKit

/// On-device pre-upload photo check. Advisory only — it never hard-blocks a
/// listing (the server moderation pipeline stays authoritative); it just nudges
/// the user toward a good pet photo before they waste an upload. Uses Apple's
/// built-in animal detector plus Core Image quality metrics — no trained model.
struct ModerationVerdict {
    enum Issue { case ok, notAPet, blurry, tooDark }
    let issue: Issue

    /// A short advisory message, or nil when the photo looks fine.
    var advice: String? {
        switch issue {
        case .ok:       return nil
        case .notAPet:  return t("mod.notPet", "На фото не видно питомца — лучше добавить фото животного.")
        case .blurry:   return t("mod.blurry", "Фото выглядит размытым — чёткое фото привлечёт больше внимания.")
        case .tooDark:  return t("mod.dark", "Фото тёмное — на светлом фото питомца видно лучше.")
        }
    }
}

enum Moderation {
    private static let ctx = CIContext(options: [.cacheIntermediates: false])

    static func check(_ image: UIImage) async -> ModerationVerdict {
        guard let cg = image.cgImage else { return .init(issue: .ok) }
        if !hasAnimal(cg) { return .init(issue: .notAPet) }
        let ci = CIImage(cgImage: cg)
        if averageLuminance(ci) < 0.10 { return .init(issue: .tooDark) }
        if sharpness(ci) < 0.006 { return .init(issue: .blurry) }
        return .init(issue: .ok)
    }

    /// Apple's built-in cat/dog detector.
    private static func hasAnimal(_ cg: CGImage) -> Bool {
        let req = VNRecognizeAnimalsRequest()
        try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([req])
        let obs = (req.results as? [VNRecognizedObjectObservation]) ?? []
        return obs.contains { $0.confidence > 0.5 }
    }

    /// Perceptual luminance of the whole-image average, 0…1.
    private static func averageLuminance(_ ci: CIImage) -> Float {
        let (r, g, b) = areaAverageRGB(ci, extent: ci.extent)
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    /// Mean high-frequency energy (original minus its blur) — higher = sharper.
    /// A cheap, on-device blur proxy; kept lenient because it's only advisory.
    private static func sharpness(_ ci: CIImage) -> Float {
        guard let blurred = CIFilter(name: "CIGaussianBlur",
                parameters: [kCIInputImageKey: ci, kCIInputRadiusKey: 2.0])?.outputImage,
              let diff = CIFilter(name: "CIDifferenceBlendMode",
                parameters: [kCIInputImageKey: ci, kCIInputBackgroundImageKey: blurred])?
                .outputImage?.cropped(to: ci.extent) else { return 1 }
        let (r, g, b) = areaAverageRGB(diff, extent: ci.extent)
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    private static func areaAverageRGB(_ ci: CIImage, extent: CGRect) -> (Float, Float, Float) {
        guard let avg = CIFilter(name: "CIAreaAverage",
                parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: extent)])?.outputImage
        else { return (0, 0, 0) }
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(avg, toBitmap: &px, rowBytes: 4,
                   bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                   format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return (Float(px[0]) / 255, Float(px[1]) / 255, Float(px[2]) / 255)
    }
}
