import Foundation
import SwiftUI
import ARKit

/// Drives the calibration workflow: the user taps a point on the floorplan,
/// walks to the corresponding physical location, taps "Mark", and the view model
/// records the (ARKit world position) <-> (pixel position) correspondence.
///
/// After 2+ anchors are placed, the least-squares affine transform is recomputed
/// automatically so the user can see the residual error in real time.
@MainActor
final class CalibrationViewModel: ObservableObject {
    @Published var anchors: [AnchorPoint] = []
    @Published var pendingPixelPoint: SIMD2<Double>?
    @Published var residualError: Double?
    @Published var affineTransform: AffineTransform2D?

    let arManager: ARSessionManager

    init(arManager: ARSessionManager) {
        self.arManager = arManager
    }

    /// Called when the user taps a location on the floorplan image.
    func setPixelPoint(_ point: CGPoint) {
        pendingPixelPoint = SIMD2(Double(point.x), Double(point.y))
    }

    /// Called when the user presses "Mark" at their current physical location.
    /// Records the ARKit pose and pairs it with the pending pixel point.
    func markCurrentPosition() {
        guard let pixelPt = pendingPixelPoint,
              let frame = arManager.session.currentFrame else { return }

        let worldPos = frame.camera.transform.floorPosition
        let anchor = AnchorPoint(
            worldPosition: SIMD2(Double(worldPos.x), Double(worldPos.y)),
            pixelPosition: pixelPt
        )
        anchors.append(anchor)
        pendingPixelPoint = nil
        recomputeTransform()
    }

    /// Remove an anchor and recompute.
    func removeAnchor(_ anchor: AnchorPoint) {
        anchors.removeAll { $0.id == anchor.id }
        recomputeTransform()
    }

    private func recomputeTransform() {
        guard anchors.count >= 2 else {
            affineTransform = nil
            residualError = nil
            return
        }
        let sources = anchors.map(\.worldPosition)
        let destinations = anchors.map(\.pixelPosition)
        affineTransform = AffineTransform2D.solve(sources: sources, destinations: destinations)
        residualError = affineTransform?.residualError(sources: sources, destinations: destinations)
    }
}
