import Foundation

enum AssetEyeConfig {
    // CHANGE THIS after deploying the backend.
    static let backendURL = URL(string: "https://YOUR-ASSETEYE-BACKEND.example")!

    // Live AI call frequency.
    static let detectionInterval: TimeInterval = 1.5

    // Approximate world-space merge thresholds.
    static let sameLabelMergeDistance: Float = 0.70
    static let differentLabelMergeDistance: Float = 0.30

    // Maximum retained samples per object.
    static let maxSamplesPerObject = 40
}
