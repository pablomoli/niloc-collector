import Foundation

// MARK: - BuildingProject
// =============================================================================
// Container for all data related to a single building/environment.
//
// A BuildingProject groups together:
// - Floorplan image and its dimensions
// - Calibration anchor points (physical-to-pixel correspondences)
// - Computed affine transform (derived from anchors)
// - References to recorded trajectory sessions
//
// Persistence
// -----------
// Saved as JSON at: Documents/buildings/{name}/project.json
// Floorplan stored at: Documents/buildings/{name}/floorplan.png
// Sessions stored in: Documents/buildings/{name}/sessions/
// =============================================================================

struct BuildingProject: Identifiable, Codable {
    /// Unique identifier for this project.
    let id: UUID

    /// Human-readable name. Also used as the directory name and NILoc dataset ID.
    /// Should be filesystem-safe (no special characters).
    var name: String

    /// Pixels per meter on the floorplan image.
    /// This is informational only -- the affine transform handles actual scaling.
    /// Default of 10 means 10 pixels = 1 meter (10 cm resolution).
    var dpi: Int

    /// Calibration anchor points mapping physical locations to floorplan pixels.
    /// At least 2 required for a valid transform; 3+ recommended for accuracy.
    var anchors: [AnchorPoint]

    /// The computed affine transform from ARKit world coords to floorplan pixels.
    /// Derived from anchors via least-squares fitting. nil if not enough anchors.
    var affineTransform: AffineTransform2D?

    /// UUIDs of recording sessions associated with this building.
    /// Sessions are stored separately for incremental save/load.
    var sessionIDs: [UUID]

    /// Floorplan image width in pixels. Set after importing the image.
    var floorplanWidth: Int

    /// Floorplan image height in pixels. Set after importing the image.
    var floorplanHeight: Int

    // MARK: - Initialization

    init(
        id: UUID = UUID(),
        name: String,
        dpi: Int = 10,
        anchors: [AnchorPoint] = [],
        affineTransform: AffineTransform2D? = nil,
        sessionIDs: [UUID] = [],
        floorplanWidth: Int = 0,
        floorplanHeight: Int = 0
    ) {
        self.id = id
        self.name = name
        self.dpi = dpi
        self.anchors = anchors
        self.affineTransform = affineTransform
        self.sessionIDs = sessionIDs
        self.floorplanWidth = floorplanWidth
        self.floorplanHeight = floorplanHeight
    }

    // MARK: - Computed Properties

    /// Grid configuration for NILoc export.
    ///
    /// NILoc uses a grid where each cell is one pixel (cell_length=1.0).
    /// The grid size matches the floorplan dimensions.
    var gridConfig: GridConfig {
        GridConfig(
            width: floorplanWidth,
            height: floorplanHeight,
            cellLength: 1.0,
            dpi: dpi
        )
    }

    /// Mean calibration residual error in pixels.
    ///
    /// This measures how well the affine transform fits the anchor points.
    /// Lower is better:
    /// - < 5 px: Excellent calibration
    /// - 5-10 px: Good calibration
    /// - 10-20 px: Acceptable, consider adding more anchors
    /// - > 20 px: Poor calibration, check for misplaced anchors
    var calibrationError: Double? {
        guard let t = affineTransform, anchors.count >= 2 else { return nil }
        return t.residualError(
            sources: anchors.map(\.worldPosition),
            destinations: anchors.map(\.pixelPosition)
        )
    }

    // MARK: - Methods

    /// Recompute the affine transform from the current anchor set.
    ///
    /// Called automatically by CalibrationViewModel when anchors change.
    /// With 2 anchors: computes a similarity transform (scale + rotation + translation)
    /// With 3+ anchors: computes a full affine transform via least-squares
    mutating func recomputeAffine() {
        guard anchors.count >= 2 else {
            affineTransform = nil
            return
        }
        let sources = anchors.map(\.worldPosition)
        let destinations = anchors.map(\.pixelPosition)
        affineTransform = AffineTransform2D.solve(sources: sources, destinations: destinations)
    }
}
