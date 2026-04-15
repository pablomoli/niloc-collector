import Foundation

// MARK: - ExportManager
// =============================================================================
// Generates NILoc-compatible training data from recorded sessions.
//
// NILoc Data Format
// -----------------
// NILoc expects data organized as:
//   data/{building_name}/
//     floorplan.png                # Floorplan image (red channel = walkability)
//     {trajectory_id}.txt          # Trajectory files (one per recording)
//     {trajectory_id}_imu.csv      # Raw 100Hz IMU archive (if recorded)
//     train.txt                    # List of trajectory IDs for training
//     val.txt                      # List of trajectory IDs for validation
//     test.txt                     # List of trajectory IDs for testing
//
// Trajectory File Format
// ----------------------
// Each .txt file contains space-separated columns at 10 Hz:
//   timestamp vio_x vio_y gt_x gt_y
//
// Where:
//   - timestamp: Seconds from recording start (0.0, 0.1, 0.2, ...)
//   - vio_x, vio_y: Visual-Inertial Odometry position (floorplan pixels)
//   - gt_x, gt_y: Ground-truth position (floorplan pixels)
//
// In v1, VIO and GT are identical (both from ARKit). A future version could
// dead-reckon the archived IMU data to generate realistic VIO drift.
//
// Coordinate Transformation
// -------------------------
// Raw poses are in ARKit world frame (meters). The calibrated affine transform
// converts them to floorplan pixel coordinates. Each pixel is one grid cell
// in NILoc (cell_length = 1.0).
// =============================================================================

enum ExportManager {

    // MARK: - Public API

    /// Export a building project and its sessions to a temporary directory.
    ///
    /// Creates the complete directory structure NILoc expects:
    /// - data/{building}/*.txt trajectory files
    /// - data/{building}/floorplan.png
    /// - data/{building}/train.txt, val.txt, test.txt
    /// - config/grid_{building}.yaml
    /// - config/dataset_{building}.yaml
    ///
    /// - Parameters:
    ///   - project: The building project with calibration data
    ///   - sessions: Array of recorded trajectory sessions
    /// - Returns: URL of the export root directory (ready for sharing)
    /// - Throws: `ExportError` if calibration is missing or no sessions exist
    static func export(
        project: BuildingProject,
        sessions: [RecordingSession]
    ) throws -> URL {
        // Validate prerequisites.
        guard let transform = project.affineTransform else {
            throw ExportError.noCalibration
        }
        guard !sessions.isEmpty else {
            throw ExportError.noSessions
        }

        // Create export directory structure.
        // Using a UUID ensures no conflicts if exporting multiple times.
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("niloc_export_\(UUID().uuidString)", isDirectory: true)
        let buildingDir = tempRoot
            .appendingPathComponent("data", isDirectory: true)
            .appendingPathComponent(project.name, isDirectory: true)

        try FileManager.default.createDirectory(at: buildingDir, withIntermediateDirectories: true)

        // Copy floorplan image.
        let srcFloorplan = ProjectStore.floorplanURL(for: project)
        let dstFloorplan = buildingDir.appendingPathComponent("floorplan.png")
        if FileManager.default.fileExists(atPath: srcFloorplan.path) {
            try FileManager.default.copyItem(at: srcFloorplan, to: dstFloorplan)
        }

        // Generate trajectory files and copy archived raw IMU data.
        //
        // For each session we write the pose-based .txt file that NILoc
        // trains on, and also bundle the raw 100 Hz CoreMotion archive
        // (saved alongside the session by IMURecorder/ProjectStore) into
        // the export so downstream pipelines can post-process it — e.g.
        // run RoNIN on the raw IMU to measure real VIO drift residuals
        // against the ARKit ground-truth column.
        var trajectoryIDs: [String] = []
        for session in sessions {
            let tid = session.trajectoryID
            trajectoryIDs.append(tid)

            let content = generateTrajectoryFile(session: session, transform: transform)
            let url = buildingDir.appendingPathComponent("\(tid).txt")
            try content.write(to: url, atomically: true, encoding: .utf8)

            // Copy the raw IMU CSV if one exists for this session. It is
            // optional — IMU recording may have failed or been skipped —
            // so a missing file is not an error.
            let srcIMU = ProjectStore.imuDataURL(sessionID: session.id, project: project)
            if FileManager.default.fileExists(atPath: srcIMU.path) {
                let dstIMU = buildingDir.appendingPathComponent("\(tid)_imu.csv")
                try FileManager.default.copyItem(at: srcIMU, to: dstIMU)
            }
        }

        // Generate train/val/test splits.
        let (trainIDs, valIDs, testIDs) = generateSplits(trajectoryIDs)
        try writeSplitFile(ids: trainIDs, name: "train.txt", in: buildingDir)
        try writeSplitFile(ids: valIDs, name: "val.txt", in: buildingDir)
        try writeSplitFile(ids: testIDs, name: "test.txt", in: buildingDir)

        // Generate YAML configuration files.
        let configDir = tempRoot.appendingPathComponent("config", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

        let gridYAML = project.gridConfig.toYAML(name: project.name)
        try gridYAML.write(
            to: configDir.appendingPathComponent("grid_\(project.name).yaml"),
            atomically: true, encoding: .utf8
        )

        let datasetYAML = generateDatasetYAML(project: project, dataPath: "data/\(project.name)")
        try datasetYAML.write(
            to: configDir.appendingPathComponent("dataset_\(project.name).yaml"),
            atomically: true, encoding: .utf8
        )

        return tempRoot
    }

    // MARK: - Private Helpers

    /// Generate the contents of a trajectory .txt file.
    ///
    /// Each line contains: timestamp vio_x vio_y gt_x gt_y
    /// Coordinates are in floorplan pixels (transformed from ARKit world frame).
    private static func generateTrajectoryFile(
        session: RecordingSession,
        transform: AffineTransform2D
    ) -> String {
        let lines = session.poses.map { pose -> String in
            // Extract floor-plane position (X, Z) from the ARKit transform.
            let worldPos = pose.floorPosition

            // Apply calibrated affine transform to get floorplan pixel coordinates.
            let pixelPos = transform.apply(worldPos)

            // Format: timestamp vio_x vio_y gt_x gt_y
            // In v1, VIO and GT are identical (both from ARKit with LiDAR).
            // Future versions could dead-reckon IMU for VIO drift simulation.
            return String(format: "%.4f %.4f %.4f %.4f %.4f",
                          pose.timestamp, pixelPos.x, pixelPos.y, pixelPos.x, pixelPos.y)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Split trajectory IDs into train/val/test sets (70/15/15).
    ///
    /// IDs are shuffled before splitting to ensure random distribution.
    /// Edge cases:
    /// - 1 trajectory: goes to train
    /// - 2 trajectories: 1 train, 1 val
    /// - 3+ trajectories: distributed proportionally
    private static func generateSplits(_ ids: [String]) -> (train: [String], val: [String], test: [String]) {
        let shuffled = ids.shuffled()
        let n = shuffled.count

        // Calculate split indices.
        let trainEnd = max(1, Int(round(Double(n) * 0.7)))
        let valEnd = trainEnd + max(n > 1 ? 1 : 0, Int(round(Double(n) * 0.15)))

        let trainIDs = Array(shuffled[0..<trainEnd])
        let valIDs = Array(shuffled[trainEnd..<min(valEnd, n)])
        let testIDs = Array(shuffled[min(valEnd, n)..<n])

        return (trainIDs, valIDs, testIDs)
    }

    /// Write a split file (train.txt, val.txt, or test.txt).
    private static func writeSplitFile(ids: [String], name: String, in dir: URL) throws {
        let content = ids.joined(separator: "\n") + "\n"
        try content.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    /// Generate the dataset YAML configuration file.
    ///
    /// This tells NILoc where to find the data and which grid config to use.
    private static func generateDatasetYAML(project: BuildingProject, dataPath: String) -> String {
        """
        # Dataset configuration for \(project.name)
        # Generated by NilocCollector iOS app

        # Path to the data directory (relative to niloc root)
        data_path: \(dataPath)

        # Name of the grid configuration (matches grid_{name}.yaml)
        grid: \(project.name)

        # Dataset identifier
        dataset: \(project.name)
        """
    }

    // MARK: - Errors

    enum ExportError: LocalizedError {
        case noCalibration
        case noSessions

        var errorDescription: String? {
            switch self {
            case .noCalibration:
                return "Building has no calibration. Complete the calibration step first."
            case .noSessions:
                return "No recorded sessions to export. Record at least one trajectory first."
            }
        }
    }
}
