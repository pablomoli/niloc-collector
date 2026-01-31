import SwiftUI

/// Root view with two tabs: Projects (create/calibrate/record) and Export.
struct ContentView: View {
    @ObservedObject var store: ProjectStore
    @ObservedObject var arManager: ARSessionManager
    @ObservedObject var imuRecorder: IMURecorder

    var body: some View {
        TabView {
            ProjectsTab(store: store, arManager: arManager, imuRecorder: imuRecorder)
                .tabItem { Label("Projects", systemImage: "building.2") }

            ExportView(store: store)
                .tabItem { Label("Export", systemImage: "square.and.arrow.up") }
        }
    }
}

// MARK: - Projects Tab

struct ProjectsTab: View {
    @ObservedObject var store: ProjectStore
    @ObservedObject var arManager: ARSessionManager
    @ObservedObject var imuRecorder: IMURecorder

    @State private var showNewProject = false
    @State private var newProjectName = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.projects) { project in
                    NavigationLink(value: project.id) {
                        VStack(alignment: .leading) {
                            Text(project.name).font(.headline)
                            HStack {
                                Text("\(project.sessionIDs.count) sessions")
                                if let err = project.calibrationError {
                                    Text("| residual: \(String(format: "%.1f", err)) px")
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { indexSet in
                    for i in indexSet {
                        store.delete(store.projects[i])
                    }
                }
            }
            .navigationTitle("Buildings")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showNewProject = true } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let idx = store.projects.firstIndex(where: { $0.id == id }) {
                    ProjectDetailView(
                        project: $store.projects[idx],
                        store: store,
                        arManager: arManager,
                        imuRecorder: imuRecorder
                    )
                }
            }
            .alert("New Building", isPresented: $showNewProject) {
                TextField("Building Name", text: $newProjectName)
                Button("Create") {
                    let project = BuildingProject(name: newProjectName)
                    store.save(project)
                    newProjectName = ""
                }
                Button("Cancel", role: .cancel) { newProjectName = "" }
            }
        }
    }
}

// MARK: - Project Detail

struct ProjectDetailView: View {
    @Binding var project: BuildingProject
    @ObservedObject var store: ProjectStore
    @ObservedObject var arManager: ARSessionManager
    @ObservedObject var imuRecorder: IMURecorder

    var body: some View {
        List {
            Section("Calibration") {
                NavigationLink("Calibrate Floorplan") {
                    CalibrationView(
                        viewModel: CalibrationViewModel(arManager: arManager),
                        project: $project,
                        onSave: { store.save(project) }
                    )
                }
                if let err = project.calibrationError {
                    Text("Residual error: \(String(format: "%.1f", err)) px (\(project.anchors.count) anchors)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Recording") {
                NavigationLink("Record Trajectory") {
                    RecordingView(
                        project: project,
                        arManager: arManager,
                        imuRecorder: imuRecorder,
                        onSessionSaved: { session in
                            store.saveSession(session, project: &project)
                        }
                    )
                }
                .disabled(project.affineTransform == nil)

                Text("\(project.sessionIDs.count) recorded sessions")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Settings") {
                HStack {
                    Text("DPI (px/m)")
                    Spacer()
                    TextField("DPI", value: $project.dpi, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                }
                .onChange(of: project.dpi) { _, _ in store.save(project) }
            }
        }
        .navigationTitle(project.name)
    }
}
