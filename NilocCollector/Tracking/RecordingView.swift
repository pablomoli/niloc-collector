import SwiftUI
import ARKit

/// The recording screen overlays the floorplan with a live position indicator
/// and provides start/stop controls for capturing a trajectory.
///
/// During recording, ARKit samples poses at 10 Hz and CoreMotion captures
/// raw IMU at 100 Hz. Both streams start/stop together.
struct RecordingView: View {
    let project: BuildingProject
    @ObservedObject var arManager: ARSessionManager
    @ObservedObject var imuRecorder: IMURecorder
    let onSessionSaved: (RecordingSession) -> Void

    @State private var isRecording = false
    @State private var floorplanImage: UIImage?
    @State private var currentPixelPos: SIMD2<Double>?
    @State private var pathPoints: [SIMD2<Double>] = []
    @State private var displayTimer: Timer?
    @State private var sampleCount = 0

    var body: some View {
        VStack(spacing: 0) {
            if let image = floorplanImage {
                FloorplanOverlayView(
                    image: image,
                    currentPixelPosition: currentPixelPos,
                    pathPoints: pathPoints
                )
            } else {
                ContentUnavailableView(
                    "No Floorplan",
                    systemImage: "map",
                    description: Text("Calibrate the building first.")
                )
            }

            controlBar
        }
        .navigationTitle("Record: \(project.name)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            loadFloorplan()
            if !arManager.isRunning {
                arManager.startSession()
            }
        }
        .onDisappear {
            stopDisplayTimer()
        }
    }

    private var controlBar: some View {
        VStack(spacing: 8) {
            Divider()

            Text(trackingLabel)
                .font(.caption)
                .foregroundStyle(.secondary)

            if isRecording {
                Text("\(sampleCount) samples")
                    .font(.caption).monospacedDigit()
            }

            HStack {
                if isRecording {
                    Button("Stop & Save") {
                        stopAndSave()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button("Start Recording") {
                        startRecording()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(project.affineTransform == nil)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .background(.ultraThinMaterial)
    }

    private var trackingLabel: String {
        switch arManager.trackingState {
        case .normal: return "Tracking: Normal"
        case .limited(let reason):
            switch reason {
            case .initializing: return "Tracking: Initializing..."
            case .relocalizing: return "Tracking: Relocalizing..."
            case .excessiveMotion: return "Tracking: Excessive Motion"
            case .insufficientFeatures: return "Tracking: Insufficient Features"
            @unknown default: return "Tracking: Limited"
            }
        case .notAvailable: return "Tracking: Not Available"
        }
    }

    // MARK: - Recording

    private func startRecording() {
        pathPoints.removeAll()
        currentPixelPos = nil
        sampleCount = 0
        isRecording = true

        arManager.startRecording()
        imuRecorder.startRecording()

        // Update the display at ~5 Hz to show the live position.
        displayTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            updateLivePosition()
        }
    }

    private func stopAndSave() {
        let poses = arManager.stopRecording()
        imuRecorder.stopRecording()
        stopDisplayTimer()
        isRecording = false

        var session = RecordingSession(buildingID: project.id)
        session.poses = poses

        // Save IMU CSV alongside session data.
        let imuCSV = imuRecorder.toCSV()
        ProjectStore.saveIMUData(imuCSV, sessionID: session.id, project: project)

        onSessionSaved(session)
    }

    private func updateLivePosition() {
        guard let transform = project.affineTransform,
              let frame = arManager.session.currentFrame else { return }

        let worldPos = frame.camera.transform.floorPosition
        let pixelPos = transform.apply(SIMD2(Double(worldPos.x), Double(worldPos.y)))
        currentPixelPos = pixelPos
        pathPoints.append(pixelPos)
        sampleCount = arManager.samples.count
    }

    private func stopDisplayTimer() {
        displayTimer?.invalidate()
        displayTimer = nil
    }

    private func loadFloorplan() {
        let url = ProjectStore.floorplanURL(for: project)
        if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
            floorplanImage = img
        }
    }
}
