import Foundation

// MARK: - AnchorPoint
// =============================================================================
// A calibration correspondence between a physical location and a floorplan pixel.
//
// Calibration Workflow
// --------------------
// 1. User taps a recognizable point on the floorplan image (e.g., a corner)
// 2. User walks to that physical location in the real world
// 3. User taps "Mark" to record the ARKit position
// 4. The AnchorPoint stores both coordinates as a correspondence pair
//
// These correspondences are used to compute an affine transform that maps
// any ARKit position to floorplan pixel coordinates.
// =============================================================================

struct AnchorPoint: Identifiable, Codable, Equatable {
    /// Unique identifier for this anchor point.
    let id: UUID

    /// ARKit world-frame position (X, Z) in meters.
    ///
    /// This is the floor-plane position when the user pressed "Mark".
    /// Extracted from ARKit's camera transform: (columns.3.x, columns.3.z).
    /// Note: ARKit Y is vertical (height), so we use X and Z for the floor plane.
    var worldPosition: SIMD2<Double>

    /// Floorplan image coordinate in pixels.
    ///
    /// Origin is top-left corner of the image.
    /// X increases rightward, Y increases downward.
    /// This is where the user tapped on the floorplan.
    var pixelPosition: SIMD2<Double>

    init(
        id: UUID = UUID(),
        worldPosition: SIMD2<Double> = .zero,
        pixelPosition: SIMD2<Double> = .zero
    ) {
        self.id = id
        self.worldPosition = worldPosition
        self.pixelPosition = pixelPosition
    }
}
