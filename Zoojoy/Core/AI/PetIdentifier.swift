import CoreML
import UIKit

/// On-device pet breed/species identifier backed by the bundled Core ML model
/// (`PetBreedClassifier` — 37 cat/dog breeds, transfer-learned on Oxford-IIIT
/// Pet). Vision handles all preprocessing. Produces a species (cat|dog) + a
/// display breed name + confidence, used to non-destructively pre-fill the
/// add-listing form.
enum PetIdentifier {
    private static let classifier: ImageClassifier? = {
        guard let model = try? PetBreedClassifier(configuration: MLModelConfiguration()).model else { return nil }
        return try? ImageClassifier(model)
    }()

    /// The 12 cat breeds in the model; every other label is a dog breed.
    private static let catBreeds: Set<String> = [
        "Abyssinian", "Bengal", "Birman", "Bombay", "British_Shorthair",
        "Egyptian_Mau", "Maine_Coon", "Persian", "Ragdoll", "Russian_Blue",
        "Siamese", "Sphynx",
    ]

    struct Guess {
        let species: String   // "cat" | "dog"
        let breed: String     // display name, e.g. "British Shorthair"
        let confidence: Float
    }

    /// Identify the pet in `image`. Returns nil below the confidence floor so the
    /// UI never shows a low-quality guess.
    static func identify(_ image: UIImage, minConfidence: Float = 0.55) async -> Guess? {
        guard let top = try? await classifier?.classify(image, topK: 1).first,
              top.confidence >= minConfidence else { return nil }
        let species = catBreeds.contains(top.label) ? "cat" : "dog"
        return Guess(species: species, breed: prettyBreed(top.label), confidence: top.confidence)
    }

    /// "british_shorthair" / "British_Shorthair" -> "British Shorthair".
    static func prettyBreed(_ label: String) -> String {
        label.split(separator: "_")
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: " ")
    }
}
