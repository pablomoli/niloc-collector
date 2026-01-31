import Foundation
import CoreMotion

// MARK: - IMURecorder
// =============================================================================
// Records raw accelerometer and gyroscope data at 100 Hz via CoreMotion.
//
// Purpose
// -------
// The raw IMU data is archived for potential future use:
// - V2 could dead-reckon this data to generate realistic VIO drift
// - Enables research into IMU-only localization
// - Provides ground-truth sensor data for algorithm development
//
// In v1, both VIO and GT columns in the export come from ARKit's fused pose.
// The IMU CSV is saved alongside each session but not used in the export.
//
// Data Format
// -----------
// CSV columns: timestamp, accel_x, accel_y, accel_z, gyro_x, gyro_y, gyro_z
// - Timestamp: seconds from recording start
// - Acceleration: m/s^2 (user acceleration, gravity removed)
// - Gyroscope: rad/s (rotation rate)
//
// Coordinate System
// -----------------
// CoreMotion uses device coordinates:
// - X: positive toward the right edge
// - Y: positive toward the top edge
// - Z: positive toward the front face (out of screen)
// =============================================================================

final class IMURecorder: ObservableObject {
    /// CoreMotion manager for accessing device sensors.
    private let motionManager = CMMotionManager()

    /// Dedicated queue for IMU callbacks (avoids blocking main thread).
    private let queue = OperationQueue()

    /// Accumulated IMU samples: (relative timestamp, device motion data).
    private(set) var records: [(TimeInterval, CMDeviceMotion)] = []

    /// Timestamp of the first sample, for relative timing.
    private var startTime: TimeInterval?

    /// Whether recording is currently active.
    @Published var isRecording = false

    init() {
        queue.name = "com.niloccollector.imu"
        // Ensure samples are processed in order.
        queue.maxConcurrentOperationCount = 1
    }

    // MARK: - Recording

    /// Start recording IMU data at 100 Hz.
    ///
    /// Samples are accumulated in `records` until `stopRecording()` is called.
    /// Use `toCSV()` to export the data after stopping.
    func startRecording() {
        records.removeAll()
        startTime = nil

        guard motionManager.isDeviceMotionAvailable else {
            print("IMURecorder: Device motion not available")
            return
        }

        // 100 Hz = 0.01 second interval
        motionManager.deviceMotionUpdateInterval = 1.0 / 100.0

        motionManager.startDeviceMotionUpdates(to: queue) { [weak self] motion, error in
            guard let self, let motion else {
                if let error { print("IMURecorder error: \(error)") }
                return
            }

            // Compute relative timestamp.
            if self.startTime == nil {
                self.startTime = motion.timestamp
            }
            let relativeTime = motion.timestamp - (self.startTime ?? motion.timestamp)

            self.records.append((relativeTime, motion))
        }

        DispatchQueue.main.async { self.isRecording = true }
    }

    /// Stop recording IMU data.
    ///
    /// After stopping, use `toCSV()` to export the recorded data.
    func stopRecording() {
        motionManager.stopDeviceMotionUpdates()
        DispatchQueue.main.async { self.isRecording = false }
    }

    // MARK: - Export

    /// Export recorded IMU data as a CSV string.
    ///
    /// Format: timestamp,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z
    /// - Timestamp: seconds from recording start (6 decimal places)
    /// - Acceleration: user acceleration in m/s^2 (gravity removed)
    /// - Gyroscope: rotation rate in rad/s
    ///
    /// - Returns: CSV string with header row, ready for file writing
    func toCSV() -> String {
        var lines = ["timestamp,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z"]

        for (t, m) in records {
            let a = m.userAcceleration  // Gravity-free acceleration
            let g = m.rotationRate      // Gyroscope readings

            lines.append(String(format: "%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f",
                                t, a.x, a.y, a.z, g.x, g.y, g.z))
        }

        return lines.joined(separator: "\n")
    }
}
