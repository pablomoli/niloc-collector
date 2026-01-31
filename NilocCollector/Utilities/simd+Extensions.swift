import simd

// MARK: - simd_float4x4 Extensions
// =============================================================================
// Convenience extensions for working with ARKit's 4x4 transform matrices.
//
// ARKit Coordinate System Reminder
// --------------------------------
// ARKit uses a right-handed, Y-up coordinate system:
//
//        Y (up)
//        |
//        |
//        +-----> X (right)
//       /
//      Z (toward user at session start)
//
// The floor plane is therefore (X, Z), NOT (X, Y).
// This is a common source of bugs when working with ARKit transforms.
// =============================================================================

extension simd_float4x4 {
    /// Extract the floor-plane position (X, Z) from the translation column.
    ///
    /// The 4x4 transform matrix has the structure:
    ///   [ rotation 3x3 | translation 3x1 ]
    ///   [    0  0  0   |        1        ]
    ///
    /// Translation is in columns.3 (the 4th column, 0-indexed as 3):
    ///   - columns.3.x: X position (horizontal, left/right)
    ///   - columns.3.y: Y position (vertical, height) -- ignored for 2D
    ///   - columns.3.z: Z position (horizontal, forward/back)
    ///
    /// Since ARKit's Y axis points up (gravity-aligned), the floor plane
    /// is defined by (X, Z). We return these as a 2D vector for floorplan mapping.
    var floorPosition: SIMD2<Float> {
        SIMD2(columns.3.x, columns.3.z)
    }
}
