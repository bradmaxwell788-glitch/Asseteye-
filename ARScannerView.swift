import SwiftUI
import ARKit
import SceneKit
import UIKit
import CoreImage
import simd

@MainActor
final class ScannerModel: ObservableObject {
    @Published var trackedAssets: [TrackedAsset] = []
    @Published var scanning = false
    @Published var status = "Ready"
    @Published var trackingQuality = "—"
    @Published var depthAvailable = false
    @Published var framesAnalysed = 0

    fileprivate var nextID = 1

    var inventory: [InventoryAsset] {
        trackedAssets
            .sorted { $0.id < $1.id }
            .map {
                InventoryAsset(
                    id: $0.id,
                    label: $0.label,
                    sightings: $0.sightings,
                    confidence: $0.confidence,
                    centroidX: $0.centroid.x,
                    centroidY: $0.centroid.y,
                    centroidZ: $0.centroid.z,
                    extentX: $0.extent.x,
                    extentY: $0.extent.y,
                    extentZ: $0.extent.z,
                    depthAnchored: $0.isDepthAnchored
                )
            }
    }

    func reset() {
        trackedAssets.removeAll()
        nextID = 1
        framesAnalysed = 0
        status = "Ready"
    }
}

struct ARScannerContainer: UIViewRepresentable {
    @ObservedObject var model: ScannerModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session.delegate = context.coordinator
        context.coordinator.view = view
        view.automaticallyUpdatesLighting = true
        view.scene = SCNScene()

        let config = ARWorldTrackingConfiguration()
        config.worldAlignment = .gravityAndHeading
        config.planeDetection = [.horizontal, .vertical]

        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
            model.depthAvailable = true
        }

        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        context.coordinator.start()
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        context.coordinator.scanningEnabled = model.scanning
    }

    static func dismantleUIView(_ uiView: ARSCNView, coordinator: Coordinator) {
        coordinator.stop()
        uiView.session.pause()
    }

    @MainActor
    final class Coordinator: NSObject, ARSessionDelegate {
        weak var view: ARSCNView?
        let model: ScannerModel
        var scanningEnabled = false

        private var analysisTask: Task<Void, Never>?
        private var lastAnalysis = Date.distantPast
        private let ciContext = CIContext()
        private var overlayViews: [Int: UILabel] = [:]

        init(model: ScannerModel) { self.model = model }

        func start() {
            analysisTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let self else { return }
                    if self.scanningEnabled { await self.analyseIfNeeded() }
                }
            }
        }

        func stop() {
            analysisTask?.cancel()
            analysisTask = nil
        }

        nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch frame.camera.trackingState {
                case .normal: self.model.trackingQuality = "Good"
                case .limited(let reason): self.model.trackingQuality = "Limited: \(String(describing: reason))"
                case .notAvailable: self.model.trackingQuality = "Unavailable"
                @unknown default: self.model.trackingQuality = "Unknown"
                }
                self.refreshOverlays()
            }
        }

        private func analyseIfNeeded() async {
            guard Date().timeIntervalSince(lastAnalysis) >= AssetEyeConfig.detectionInterval,
                  let view,
                  let frame = view.session.currentFrame else { return }

            lastAnalysis = Date()

            let ciImage = CIImage(cvPixelBuffer: frame.capturedImage).oriented(.right)
            guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }
            let image = UIImage(cgImage: cgImage)
            guard let jpeg = image.jpegData(compressionQuality: 0.52) else { return }

            do {
                let detections = try await AssetEyeAPI.shared.detectObjects(jpegData: jpeg)
                model.framesAnalysed += 1
                reconcile(detections: detections, frame: frame)
                model.status = "\(model.trackedAssets.count) persistent objects"
            } catch {
                model.status = "AI error: \(error.localizedDescription)"
            }
        }

        private func reconcile(detections: [LiveDetection], frame: ARFrame) {
            guard let view else { return }

            let viewport = view.bounds.size
            let transform = frame.displayTransform(for: .portrait, viewportSize: viewport).inverted()
            var matched = Set<Int>()

            for detection in detections {
                let normalized = CGRect(
                    x: detection.bbox.x / 1000,
                    y: detection.bbox.y / 1000,
                    width: detection.bbox.w / 1000,
                    height: detection.bbox.h / 1000
                )
                let t = normalized.applying(transform).standardized
                let screenRect = CGRect(
                    x: t.minX * viewport.width,
                    y: t.minY * viewport.height,
                    width: t.width * viewport.width,
                    height: t.height * viewport.height
                ).standardized

                let worldSamples = worldSamples(for: screenRect, frame: frame, in: view)
                guard !worldSamples.isEmpty else { continue }

                let centroid = robustCentroid(worldSamples.map(\.position))
                let extent = robustExtent(worldSamples.map(\.position), centroid: centroid)

                var bestIndex: Int?
                var bestScore = Float.greatestFiniteMagnitude

                for index in model.trackedAssets.indices {
                    let asset = model.trackedAssets[index]
                    guard !matched.contains(asset.id) else { continue }

                    let sameLabel = normalizedLabel(asset.label) == normalizedLabel(detection.label)
                    let centroidDistance = simd_distance(asset.centroid, centroid)
                    let extentPenalty = extentDifference(asset.extent, extent)
                    let threshold = sameLabel ? AssetEyeConfig.sameLabelMergeDistance : AssetEyeConfig.differentLabelMergeDistance
                    let score = centroidDistance + extentPenalty * 0.25

                    if centroidDistance < threshold && score < bestScore {
                        bestScore = score
                        bestIndex = index
                    }
                }

                if let index = bestIndex {
                    var asset = model.trackedAssets[index]
                    asset.samples.append(contentsOf: worldSamples)
                    if asset.samples.count > AssetEyeConfig.maxSamplesPerObject {
                        asset.samples.removeFirst(asset.samples.count - AssetEyeConfig.maxSamplesPerObject)
                    }

                    let positions = asset.samples.map(\.position)
                    asset.centroid = robustCentroid(positions)
                    asset.extent = robustExtent(positions, centroid: asset.centroid)
                    asset.label = detection.label
                    asset.confidence = max(asset.confidence, detection.confidence)
                    asset.sightings += 1
                    asset.lastSeen = Date()
                    asset.isDepthAnchored = asset.samples.contains(where: \.fromDepth)
                    model.trackedAssets[index] = asset
                    matched.insert(asset.id)
                } else {
                    let id = model.nextID
                    model.nextID += 1
                    model.trackedAssets.append(
                        TrackedAsset(
                            id: id,
                            label: detection.label,
                            confidence: detection.confidence,
                            centroid: centroid,
                            extent: extent,
                            samples: Array(worldSamples.suffix(AssetEyeConfig.maxSamplesPerObject)),
                            sightings: 1,
                            lastSeen: Date(),
                            isDepthAnchored: worldSamples.contains(where: \.fromDepth)
                        )
                    )
                    matched.insert(id)
                }
            }

            model.trackedAssets.removeAll {
                $0.sightings <= 1 && Date().timeIntervalSince($0.lastSeen) > 20
            }
            refreshOverlays()
        }

        private func worldSamples(for rect: CGRect, frame: ARFrame, in view: ARSCNView) -> [WorldSample] {
            let points = [
                CGPoint(x: rect.midX, y: rect.midY),
                CGPoint(x: rect.minX + rect.width * 0.25, y: rect.midY),
                CGPoint(x: rect.maxX - rect.width * 0.25, y: rect.midY),
                CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.25),
                CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.25)
            ]

            var output: [WorldSample] = []

            for p in points {
                if let depth = frame.smoothedSceneDepth,
                   let world = worldPositionFromDepth(point: p, frame: frame, depth: depth, viewport: view.bounds.size) {
                    output.append(WorldSample(position: world, timestamp: Date(), fromDepth: true))
                    continue
                }

                if let result = view.raycast(from: p, allowing: .estimatedPlane, alignment: .any).first {
                    let t = result.worldTransform.columns.3
                    output.append(
                        WorldSample(
                            position: SIMD3<Float>(t.x, t.y, t.z),
                            timestamp: Date(),
                            fromDepth: false
                        )
                    )
                }
            }

            return rejectDepthOutliers(output)
        }

        private func rejectDepthOutliers(_ samples: [WorldSample]) -> [WorldSample] {
            guard samples.count >= 3 else { return samples }
            let centre = robustCentroid(samples.map(\.position))
            let distances = samples.map { simd_distance($0.position, centre) }.sorted()
            let median = distances[distances.count / 2]
            let threshold = max(0.22, median * 2.5)
            return samples.filter { simd_distance($0.position, centre) <= threshold }
        }

        private func robustCentroid(_ positions: [SIMD3<Float>]) -> SIMD3<Float> {
            guard !positions.isEmpty else { return .zero }
            let xs = positions.map(\.x).sorted()
            let ys = positions.map(\.y).sorted()
            let zs = positions.map(\.z).sorted()
            let mid = positions.count / 2
            return SIMD3<Float>(xs[mid], ys[mid], zs[mid])
        }

        private func robustExtent(_ positions: [SIMD3<Float>], centroid: SIMD3<Float>) -> SIMD3<Float> {
            guard positions.count >= 2 else { return SIMD3<Float>(repeating: 0.12) }

            let xs = positions.map(\.x).sorted()
            let ys = positions.map(\.y).sorted()
            let zs = positions.map(\.z).sorted()

            let low = max(0, Int(Float(positions.count - 1) * 0.10))
            let high = min(positions.count - 1, Int(Float(positions.count - 1) * 0.90))

            return SIMD3<Float>(
                max(0.05, xs[high] - xs[low]),
                max(0.05, ys[high] - ys[low]),
                max(0.05, zs[high] - zs[low])
            )
        }

        private func extentDifference(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
            simd_length(a - b)
        }

        private func worldPositionFromDepth(
            point: CGPoint,
            frame: ARFrame,
            depth: ARDepthData,
            viewport: CGSize
        ) -> SIMD3<Float>? {
            let depthMap = depth.depthMap
            CVPixelBufferLockBaseAddress(depthMap, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }

            guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return nil }

            let width = CVPixelBufferGetWidth(depthMap)
            let height = CVPixelBufferGetHeight(depthMap)
            let rowBytes = CVPixelBufferGetBytesPerRow(depthMap)

            let px = min(max(Int((point.x / viewport.width) * CGFloat(width)), 0), width - 1)
            let py = min(max(Int((point.y / viewport.height) * CGFloat(height)), 0), height - 1)

            let row = base.advanced(by: py * rowBytes).assumingMemoryBound(to: Float32.self)
            let z = row[px]

            guard z.isFinite, z > 0.12, z < 8 else { return nil }

            let camera = frame.camera
            let intrinsics = camera.intrinsics
            let resolution = camera.imageResolution

            let sx = Float(resolution.width) / Float(width)
            let sy = Float(resolution.height) / Float(height)
            let u = Float(px) * sx
            let v = Float(py) * sy

            let fx = intrinsics[0,0]
            let fy = intrinsics[1,1]
            let cx = intrinsics[2,0]
            let cy = intrinsics[2,1]

            let cameraPoint = SIMD4<Float>(
                (u - cx) / fx * z,
                -(v - cy) / fy * z,
                -z,
                1
            )

            let worldPoint = camera.transform * cameraPoint
            return SIMD3<Float>(worldPoint.x, worldPoint.y, worldPoint.z)
        }

        private func normalizedLabel(_ value: String) -> String {
            value.lowercased()
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .split(separator: " ")
                .filter { !["used","old","large","small"].contains(String($0)) }
                .joined(separator: " ")
        }

        private func refreshOverlays() {
            guard let view else { return }

            let visibleIDs = Set(model.trackedAssets.map(\.id))
            for (id, label) in overlayViews where !visibleIDs.contains(id) {
                label.removeFromSuperview()
                overlayViews.removeValue(forKey: id)
            }

            for asset in model.trackedAssets {
                let projected = view.projectPoint(
                    SCNVector3(asset.centroid.x, asset.centroid.y, asset.centroid.z)
                )

                guard projected.z > 0 else {
                    overlayViews[asset.id]?.isHidden = true
                    continue
                }

                let label = overlayViews[asset.id] ?? {
                    let l = UILabel()
                    l.backgroundColor = UIColor.black.withAlphaComponent(0.75)
                    l.textColor = .white
                    l.font = .systemFont(ofSize: 13, weight: .bold)
                    l.layer.cornerRadius = 8
                    l.layer.masksToBounds = true
                    l.textAlignment = .center
                    view.addSubview(l)
                    overlayViews[asset.id] = l
                    return l
                }()

                label.isHidden = false
                label.text = "  #\(asset.id) \(asset.label)  "
                label.sizeToFit()

                let w = max(110, label.bounds.width + 8)
                let h: CGFloat = 30
                label.frame = CGRect(
                    x: CGFloat(projected.x) - w / 2,
                    y: CGFloat(projected.y) - h / 2,
                    width: w,
                    height: h
                )
            }
        }
    }
}
