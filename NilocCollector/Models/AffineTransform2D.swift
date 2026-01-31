import Foundation

// MARK: - AffineTransform2D
// =============================================================================
// A 2D affine transformation for mapping between coordinate systems.
//
// In this app, we use it to convert ARKit world coordinates (meters, floor plane)
// to floorplan pixel coordinates. The transform handles:
//   - Translation (ARKit origin vs. floorplan top-left)
//   - Rotation (phone orientation vs. floorplan north)
//   - Scale (meters to pixels)
//   - Shear (corrects non-orthogonal distortions)
//
// Mathematical representation:
//   [ x' ]   [ a  b  tx ] [ x ]
//   [ y' ] = [ c  d  ty ] [ y ]
//   [ 1  ]   [ 0  0  1  ] [ 1 ]
//
// Or equivalently:
//   x' = a*x + b*y + tx
//   y' = c*x + d*y + ty
// =============================================================================

struct AffineTransform2D: Codable, Equatable {
    // Transform parameters (6 degrees of freedom)
    var a: Double   // x-scale and rotation component
    var b: Double   // y-to-x shear component
    var tx: Double  // x-translation
    var c: Double   // x-to-y shear component
    var d: Double   // y-scale and rotation component
    var ty: Double  // y-translation

    /// Apply the transform to a source point, producing a destination point.
    ///
    /// - Parameter point: Source coordinates (e.g., ARKit world X, Z)
    /// - Returns: Destination coordinates (e.g., floorplan pixel X, Y)
    func apply(_ point: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2(
            a * point.x + b * point.y + tx,
            c * point.x + d * point.y + ty
        )
    }

    /// Compute the mean residual error (in destination-space units) for
    /// a set of correspondences.
    ///
    /// This is the average Euclidean distance between where the transform
    /// places each source point and where it should actually land. Lower
    /// values indicate better calibration quality.
    ///
    /// - Parameters:
    ///   - sources: Array of source points (ARKit positions)
    ///   - destinations: Array of expected destination points (floorplan pixels)
    /// - Returns: Mean error in pixels, or infinity if inputs are invalid
    func residualError(sources: [SIMD2<Double>], destinations: [SIMD2<Double>]) -> Double {
        guard sources.count == destinations.count, !sources.isEmpty else { return .infinity }
        var total = 0.0
        for i in sources.indices {
            let mapped = apply(sources[i])
            let diff = mapped - destinations[i]
            total += sqrt(diff.x * diff.x + diff.y * diff.y)
        }
        return total / Double(sources.count)
    }

    // MARK: - Solver

    /// Solve for the optimal affine transform from point correspondences.
    ///
    /// Given N pairs of (source, destination) points, finds the affine transform
    /// that minimizes the sum of squared errors between transformed sources and
    /// destinations.
    ///
    /// - With N >= 3: Full 6-DOF affine (handles scale, rotation, translation, shear)
    /// - With N == 2: 4-DOF similarity (uniform scale + rotation + translation)
    /// - With N < 2: Returns nil (underdetermined)
    ///
    /// The least-squares solution uses the normal equations approach:
    /// For the x-coordinate: solve (A^T A) * [a, b, tx]^T = A^T * [dest_x values]
    /// where A is the matrix of [src_x, src_y, 1] rows.
    ///
    /// - Parameters:
    ///   - sources: Source points (e.g., ARKit world positions)
    ///   - destinations: Corresponding destination points (e.g., floorplan pixels)
    /// - Returns: Optimal affine transform, or nil if solution is not possible
    static func solve(
        sources: [SIMD2<Double>],
        destinations: [SIMD2<Double>]
    ) -> AffineTransform2D? {
        let n = sources.count
        guard n >= 2, n == destinations.count else { return nil }

        // Two points exactly determine a similarity transform (4 DOF).
        // We use a closed-form solution rather than least-squares.
        if n == 2 {
            return solveSimilarity(sources: sources, destinations: destinations)
        }

        // Build the overdetermined system for least-squares.
        // For each point i, we have:
        //   dest_x[i] = a * src_x[i] + b * src_y[i] + tx
        //   dest_y[i] = c * src_x[i] + d * src_y[i] + ty
        //
        // Matrix form for x-coordinates:
        //   [ src_x[0]  src_y[0]  1 ]   [ a  ]   [ dest_x[0] ]
        //   [ src_x[1]  src_y[1]  1 ] * [ b  ] = [ dest_x[1] ]
        //   [ ...                  ]   [ tx ]   [ ...       ]

        var matA = [Double](repeating: 0, count: n * 3)
        var bx = [Double](repeating: 0, count: n)
        var by = [Double](repeating: 0, count: n)

        for i in 0..<n {
            matA[i * 3 + 0] = sources[i].x
            matA[i * 3 + 1] = sources[i].y
            matA[i * 3 + 2] = 1.0
            bx[i] = destinations[i].x
            by[i] = destinations[i].y
        }

        // Solve for [a, b, tx] and [c, d, ty] separately.
        guard let paramsX = leastSquares(A: matA, b: bx, rows: n, cols: 3),
              let paramsY = leastSquares(A: matA, b: by, rows: n, cols: 3) else {
            return nil
        }

        return AffineTransform2D(
            a: paramsX[0], b: paramsX[1], tx: paramsX[2],
            c: paramsY[0], d: paramsY[1], ty: paramsY[2]
        )
    }

    // MARK: - Private Helpers

    /// Solve a similarity transform from exactly 2 correspondences.
    ///
    /// A similarity transform has 4 DOF: uniform scale, rotation, and translation.
    /// Two points provide exactly 4 constraints (2 coordinates each), so we get
    /// a unique solution.
    ///
    /// The similarity matrix has the form:
    ///   [ s*cos(θ)  -s*sin(θ)  tx ]
    ///   [ s*sin(θ)   s*cos(θ)  ty ]
    ///
    /// We solve for (a, c) where a = s*cos(θ), c = s*sin(θ), then derive the rest.
    private static func solveSimilarity(
        sources: [SIMD2<Double>],
        destinations: [SIMD2<Double>]
    ) -> AffineTransform2D? {
        let s0 = sources[0], s1 = sources[1]
        let d0 = destinations[0], d1 = destinations[1]

        // Vector from source[0] to source[1]
        let ds = s1 - s0
        // Vector from dest[0] to dest[1]
        let dd = d1 - d0

        // The transform must map ds -> dd.
        // Using complex number analogy: dd = (a + ic) * ds
        // where (a + ic) represents scale and rotation.
        let denominator = ds.x * ds.x + ds.y * ds.y
        guard denominator > 1e-12 else { return nil }

        // Solve for a and c using the constraint that ds maps to dd:
        //   a * ds.x - c * ds.y = dd.x
        //   c * ds.x + a * ds.y = dd.y
        let a = (ds.x * dd.x + ds.y * dd.y) / denominator
        let c = (ds.x * dd.y - ds.y * dd.x) / denominator

        // Now solve for translation using s0 -> d0:
        //   d0.x = a * s0.x - c * s0.y + tx
        //   d0.y = c * s0.x + a * s0.y + ty
        let tx = d0.x - a * s0.x + c * s0.y
        let ty = d0.y - c * s0.x - a * s0.y

        // Note: similarity has b = -c and d = a (rotation matrix structure)
        return AffineTransform2D(a: a, b: -c, tx: tx, c: c, d: a, ty: ty)
    }

    /// Solve A * x = b in the least-squares sense using the normal equations.
    ///
    /// Forms A^T * A and A^T * b, then solves the resulting square system
    /// via Gaussian elimination with partial pivoting.
    ///
    /// We implement our own solver rather than using LAPACK because:
    /// 1. The system is always 3x3 (trivial size)
    /// 2. Apple deprecated the old CLAPACK interface in iOS 16.4
    /// 3. Avoids framework/compiler-flag dependencies
    ///
    /// - Parameters:
    ///   - A: Design matrix, row-major, shape (rows x cols)
    ///   - b: Target vector, shape (rows x 1)
    ///   - rows: Number of equations (observations)
    ///   - cols: Number of unknowns (always 3 for us: a/c, b/d, tx/ty)
    /// - Returns: Solution vector x, or nil if system is singular
    private static func leastSquares(A: [Double], b: [Double], rows: Int, cols: Int) -> [Double]? {
        // Form the normal equations: (A^T A) x = A^T b
        // A^T A is (cols x cols), A^T b is (cols x 1)

        var ata = [Double](repeating: 0, count: cols * cols)
        var atb = [Double](repeating: 0, count: cols)

        for i in 0..<rows {
            for j in 0..<cols {
                atb[j] += A[i * cols + j] * b[i]
                for k in 0..<cols {
                    ata[j * cols + k] += A[i * cols + j] * A[i * cols + k]
                }
            }
        }

        // Solve the (cols x cols) system via Gaussian elimination.
        // Build augmented matrix [ata | atb] as (n x n+1) row-major.
        let n = cols
        var aug = [Double](repeating: 0, count: n * (n + 1))
        for r in 0..<n {
            for c in 0..<n {
                aug[r * (n + 1) + c] = ata[r * n + c]
            }
            aug[r * (n + 1) + n] = atb[r]
        }

        // Forward elimination with partial pivoting.
        // Partial pivoting selects the largest absolute value in the current
        // column as the pivot, improving numerical stability.
        for col in 0..<n {
            // Find the row with the largest value in this column.
            var maxRow = col
            var maxVal = abs(aug[col * (n + 1) + col])
            for row in (col + 1)..<n {
                let v = abs(aug[row * (n + 1) + col])
                if v > maxVal { maxVal = v; maxRow = row }
            }

            // If the largest value is near zero, the matrix is singular.
            guard maxVal > 1e-12 else { return nil }

            // Swap rows if needed.
            if maxRow != col {
                for c in 0..<(n + 1) {
                    aug.swapAt(col * (n + 1) + c, maxRow * (n + 1) + c)
                }
            }

            // Eliminate entries below the pivot.
            let pivot = aug[col * (n + 1) + col]
            for row in (col + 1)..<n {
                let factor = aug[row * (n + 1) + col] / pivot
                for c in col..<(n + 1) {
                    aug[row * (n + 1) + c] -= factor * aug[col * (n + 1) + c]
                }
            }
        }

        // Back substitution: solve from bottom row up.
        var result = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            var sum = aug[row * (n + 1) + n]
            for c in (row + 1)..<n {
                sum -= aug[row * (n + 1) + c] * result[c]
            }
            result[row] = sum / aug[row * (n + 1) + row]
        }

        return result
    }
}
