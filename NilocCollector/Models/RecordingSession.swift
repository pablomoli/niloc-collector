import Foundation
import simd

// MARK: - PoseSample
// =============================================================================
// A single timestamped pose from ARKit's 6-DoF tracking.
//
// The full 4x4 transform matrix is stored (not just position) to preserve
// orientation data for potential future use (e.g., heading-aware models).
// =============================================================================

struct PoseSample: Codable {
    /// Timestamp in seconds, relative to the start of recording.
    let timestamp: Double

    /// The full 4x4 camera transform, stored as 16 floats in column-major order.
    /// This matches simd_float4x4's memory layout for efficient reconstruction.
    let transform: [Float]

    /// Initialize from an ARKit timestamp and camera transform.
    init(timestamp: Double, matrix: simd_float4x4) {
        self.timestamp = timestamp
        // Flatten the 4x4 matrix to an array in column-major order.
        // Column-major means we iterate columns first: [col0, col1, col2, col3]
        self.transform = (0..<4).flatMap { col in
            (0..<4).map { row in matrix[col][row] }
        }
    }

    /// Reconstruct the simd_float4x4 matrix from the stored array.
    var matrix: simd_float4x4 {
        var m = simd_float4x4()
        for col in 0..<4 {
            for row in 0..<4 {
                m[col][row] = transform[col * 4 + row]
            }
        }
        return m
    }

    /// Extract the floor-plane position from the transform.
    ///
    /// ARKit uses a Y-up coordinate system, so the floor plane is (X, Z).
    /// The position is in the last column of the transform matrix:
    ///   - columns.3.x = X position (lateral)
    ///   - columns.3.y = Y position (height, unused for 2D)
    ///   - columns.3.z = Z position (forward/back)
    var floorPosition: SIMD2<Double> {
        let m = matrix
        return SIMD2(Double(m.columns.3.x), Double(m.columns.3.z))
    }
}

// MARK: - RecordingSession
// =============================================================================
// A single trajectory recording, containing all pose samples from one walk.
//
// Each session maps to one .txt file in the NILoc export. The trajectoryID
// (derived from the start timestamp) becomes the filename.
// =============================================================================

struct RecordingSession: Identifiable, Codable {
    /// Unique identifier for this session.
    let id: UUID

    /// ID of the building project this session belongs to.
    let buildingID: UUID

    /// When the recording started. Used to generate the trajectory filename.
    let startDate: Date

    /// Array of pose samples collected during recording (10 Hz).
    var poses: [PoseSample]

    /// Human-readable trajectory identifier used as the export filename.
    ///
    /// Format: "s_YYYYMMDD_HHmmss" (e.g., "s_20240115_143022")
    /// The "s_" prefix distinguishes app-recorded sessions from other sources.
    var trajectoryID: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "s_\(formatter.string(from: startDate))"
    }

    init(id: UUID = UUID(), buildingID: UUID, startDate: Date = Date()) {
        self.id = id
        self.buildingID = buildingID
        self.startDate = startDate
        self.poses = []
    }
}
