import Foundation
import ARKit
import Combine

// MARK: - ARSessionManager
// =============================================================================
// Manages ARKit world tracking and pose sampling for indoor trajectory capture.
//
// Why ARKit with LiDAR?
// ---------------------
// LiDAR-equipped iPhones (12 Pro+) achieve centimeter-level positioning accuracy
// indoors by building a real-time 3D mesh of the environment. This provides
// ground-truth quality positioning without external infrastructure.
//
// Why 10 Hz sampling via Timer?
// -----------------------------
// ARKit delivers frames at 30-60 Hz depending on conditions. NILoc expects
// consistent 10 Hz trajectory data. Using a Timer instead of the frame callback
// ensures exactly 10 samples per second regardless of ARKit's render rate.
//
// Coordinate System
// -----------------
// ARKit uses a right-handed Y-up coordinate system:
//   - X: right
//   - Y: up (aligned with gravity)
//   - Z: toward the user (at session start)
//
// The floor plane is therefore (X, Z), not (X, Y). We extract positions as
// (transform.columns.3.x, transform.columns.3.z) -- the Y component is height.
// =============================================================================

final class ARSessionManager: NSObject, ObservableObject {
    /// The underlying ARKit session. Exposed for frame access during calibration.
    let session = ARSession()

    /// Whether the AR session is currently running.
    @Published var isRunning = false

    /// Current tracking quality. UI can use this to warn users about poor conditions.
    @Published var trackingState: ARCamera.TrackingState = .notAvailable

    /// Accumulated pose samples during the current recording.
    /// Access via stopRecording() to retrieve the final array.
    private(set) var samples: [PoseSample] = []

    /// Timer for consistent 10 Hz sampling.
    private var sampleTimer: Timer?

    /// Timestamp of the first sample, used to compute relative timestamps.
    private var recordingStartTime: TimeInterval?

    // MARK: - Session Lifecycle

    /// Start the AR session with world tracking and LiDAR scene reconstruction.
    ///
    /// Configuration choices:
    /// - `sceneReconstruction = .mesh`: Enables LiDAR meshing for improved accuracy
    /// - `worldAlignment = .gravity`: Aligns Y-axis with gravity for consistent floor plane
    /// - `resetTracking`: Clears previous session state for a fresh start
    func startSession() {
        let config = ARWorldTrackingConfiguration()

        // Enable LiDAR mesh reconstruction if available.
        // This significantly improves tracking accuracy in indoor environments.
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }

        // Gravity alignment ensures the Y-axis points up, making X-Z the floor plane.
        config.worldAlignment = .gravity

        session.delegate = self
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
    }

    /// Pause the AR session. Call when the view disappears or app backgrounds.
    func stopSession() {
        session.pause()
        isRunning = false
    }

    // MARK: - Recording

    /// Begin recording pose samples at 10 Hz.
    ///
    /// Samples are stored in `samples` and can be retrieved via `stopRecording()`.
    /// Timestamps are relative to the first sample (i.e., first sample is t=0).
    func startRecording() {
        samples.removeAll()
        recordingStartTime = nil

        // Schedule a timer at 10 Hz (0.1 second intervals).
        // Using a Timer ensures consistent sampling rate independent of ARKit's frame rate.
        sampleTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.capturePose()
        }
    }

    /// Stop recording and return the collected pose samples.
    ///
    /// - Returns: Array of timestamped pose samples captured during recording
    @discardableResult
    func stopRecording() -> [PoseSample] {
        sampleTimer?.invalidate()
        sampleTimer = nil
        let result = samples
        return result
    }

    // MARK: - Private

    /// Capture a single pose sample from the current ARKit frame.
    private func capturePose() {
        guard let frame = session.currentFrame else { return }

        // The camera transform is a 4x4 matrix encoding position and orientation.
        // Position is in the last column: (columns.3.x, columns.3.y, columns.3.z)
        let transform = frame.camera.transform

        // Compute timestamp relative to recording start.
        if recordingStartTime == nil {
            recordingStartTime = frame.timestamp
        }
        let relativeTime = frame.timestamp - (recordingStartTime ?? frame.timestamp)

        let sample = PoseSample(timestamp: relativeTime, matrix: transform)
        samples.append(sample)
    }
}

// MARK: - ARSessionDelegate

extension ARSessionManager: ARSessionDelegate {
    /// Called when ARKit's tracking state changes.
    ///
    /// Tracking states:
    /// - `.notAvailable`: AR not supported or permissions denied
    /// - `.limited(.initializing)`: Session starting, not yet tracking
    /// - `.limited(.relocalizing)`: Trying to recover tracking after interruption
    /// - `.limited(.excessiveMotion)`: Moving too fast for reliable tracking
    /// - `.limited(.insufficientFeatures)`: Not enough visual features (plain walls, etc.)
    /// - `.normal`: Good tracking quality
    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        DispatchQueue.main.async {
            self.trackingState = camera.trackingState
        }
    }
}
