import Foundation

// MARK: - ProjectStore
// =============================================================================
// File-based persistence for building projects and recording sessions.
//
// Why file-based instead of Core Data?
// ------------------------------------
// - Simple JSON files are human-readable and debuggable
// - No schema migrations needed as the app evolves
// - Easy to inspect/modify data with text editors
// - Project data is small (KB per session, not MB)
// - Core Data would be overkill for this use case
//
// Directory Layout
// ----------------
// Documents/
//   buildings/
//     {building_name}/
//       project.json        # BuildingProject metadata
//       floorplan.png       # Imported floorplan image
//       sessions/
//         {uuid}_poses.json # RecordingSession with all pose samples
//         {uuid}_imu.csv    # Raw 100Hz IMU data (archived for v2)
// =============================================================================

final class ProjectStore: ObservableObject {
    /// All loaded building projects. Updated via save/delete/loadAll.
    @Published var projects: [BuildingProject] = []

    // MARK: - Path Helpers

    /// Root Documents directory for the app.
    private static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Directory for a specific building project.
    private static func buildingDir(for project: BuildingProject) -> URL {
        documentsURL
            .appendingPathComponent("buildings", isDirectory: true)
            .appendingPathComponent(project.name, isDirectory: true)
    }

    /// URL of the floorplan image for a project.
    static func floorplanURL(for project: BuildingProject) -> URL {
        buildingDir(for: project).appendingPathComponent("floorplan.png")
    }

    /// URL of the project.json metadata file.
    private static func projectFileURL(for project: BuildingProject) -> URL {
        buildingDir(for: project).appendingPathComponent("project.json")
    }

    /// Directory containing session files for a project.
    private static func sessionsDir(for project: BuildingProject) -> URL {
        buildingDir(for: project).appendingPathComponent("sessions", isDirectory: true)
    }

    /// URL of the raw IMU CSV file for a session, if saveIMUData() has been
    /// called for this session. The file may or may not exist — callers
    /// should check `FileManager.fileExists` before reading.
    ///
    /// Format: `Documents/buildings/{name}/sessions/{uuid}_imu.csv`
    static func imuDataURL(sessionID: UUID, project: BuildingProject) -> URL {
        sessionsDir(for: project)
            .appendingPathComponent("\(sessionID.uuidString)_imu.csv")
    }

    // MARK: - Load All Projects

    /// Load all building projects from disk.
    ///
    /// Scans Documents/buildings/ for subdirectories containing project.json files.
    /// Called on app launch to restore state.
    func loadAll() {
        let base = Self.documentsURL.appendingPathComponent("buildings", isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: base, includingPropertiesForKeys: nil
        ) else { return }

        projects = contents.compactMap { dir in
            let file = dir.appendingPathComponent("project.json")
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(BuildingProject.self, from: data)
        }
    }

    // MARK: - Save/Delete Project

    /// Save a building project to disk.
    ///
    /// Creates the directory structure if needed and writes project.json.
    /// Also updates the in-memory projects array.
    func save(_ project: BuildingProject) {
        let dir = Self.buildingDir(for: project)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let data = try? JSONEncoder().encode(project)
        try? data?.write(to: Self.projectFileURL(for: project))

        // Update in-memory state.
        if let idx = projects.firstIndex(where: { $0.id == project.id }) {
            projects[idx] = project
        } else {
            projects.append(project)
        }
    }

    /// Delete a building project and all its data from disk.
    ///
    /// Removes the entire building directory including floorplan and sessions.
    func delete(_ project: BuildingProject) {
        let dir = Self.buildingDir(for: project)
        try? FileManager.default.removeItem(at: dir)
        projects.removeAll { $0.id == project.id }
    }

    // MARK: - Sessions

    /// Save a recording session to disk.
    ///
    /// Sessions are stored as individual JSON files in the sessions/ subdirectory.
    /// This allows incremental saves without rewriting all session data.
    ///
    /// - Parameters:
    ///   - session: The recording session to save
    ///   - project: The parent building project (updated with new session ID)
    func saveSession(_ session: RecordingSession, project: inout BuildingProject) {
        let dir = Self.sessionsDir(for: project)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Save session poses as JSON.
        let file = dir.appendingPathComponent("\(session.id.uuidString)_poses.json")
        let data = try? JSONEncoder().encode(session)
        try? data?.write(to: file)

        // Add session ID to project if not already present.
        if !project.sessionIDs.contains(session.id) {
            project.sessionIDs.append(session.id)
            save(project)
        }
    }

    /// Load all sessions for a building project.
    ///
    /// Scans the sessions/ directory for *_poses.json files and decodes them.
    ///
    /// - Parameter project: The building project to load sessions for
    /// - Returns: Array of recording sessions (may be empty)
    func loadSessions(for project: BuildingProject) -> [RecordingSession] {
        let dir = Self.sessionsDir(for: project)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) else { return [] }

        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(RecordingSession.self, from: data)
            }
    }

    /// Save raw IMU data alongside a session.
    ///
    /// The IMU CSV is archived for future use (v2 VIO drift simulation).
    /// It's not used in v1 export but preserved for potential dead-reckoning.
    ///
    /// - Parameters:
    ///   - csv: The CSV string from IMURecorder.toCSV()
    ///   - sessionID: UUID of the associated recording session
    ///   - project: The parent building project
    static func saveIMUData(_ csv: String, sessionID: UUID, project: BuildingProject) {
        let dir = sessionsDir(for: project)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(sessionID.uuidString)_imu.csv")
        try? csv.write(to: file, atomically: true, encoding: .utf8)
    }
}
