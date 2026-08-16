import Foundation
import CoreGraphics
import simd

struct LiveDetection: Codable, Identifiable {
    var id: UUID = UUID()
    let label: String
    let confidence: Double
    let bbox: NormalizedBBox

    enum CodingKeys: String, CodingKey { case label, confidence, bbox }
}

struct LiveDetectionResponse: Codable {
    let detections: [LiveDetection]
}

struct NormalizedBBox: Codable {
    let x: Double
    let y: Double
    let w: Double
    let h: Double
}

struct WorldSample: Equatable {
    let position: SIMD3<Float>
    let timestamp: Date
    let fromDepth: Bool
}

struct TrackedAsset: Identifiable, Equatable {
    let id: Int
    var label: String
    var confidence: Double
    var centroid: SIMD3<Float>
    var extent: SIMD3<Float>
    var samples: [WorldSample]
    var sightings: Int
    var lastSeen: Date
    var isDepthAnchored: Bool
}

struct InventoryAsset: Identifiable, Codable {
    let id: Int
    let label: String
    let sightings: Int
    let confidence: Double
    let centroidX: Float
    let centroidY: Float
    let centroidZ: Float
    let extentX: Float
    let extentY: Float
    let extentZ: Float
    let depthAnchored: Bool
}
