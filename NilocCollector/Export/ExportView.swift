import SwiftUI

/// Export screen where the user selects a building and triggers export
/// to the Files app. The export produces a directory structure matching
/// what NILoc expects under `data/{building_name}/`.
struct ExportView: View {
    @ObservedObject var store: ProjectStore

    @State private var selectedProjectID: UUID?
    @State private var exportURL: URL?
    @State private var showShareSheet = false
    @State private var errorMessage: String?
    @State private var isExporting = false

    var body: some View {
        NavigationStack {
            List {
                if store.projects.isEmpty {
                    ContentUnavailableView(
                        "No Projects",
                        systemImage: "building.2",
                        description: Text("Create a building project first.")
                    )
                } else {
                    Section("Select Building") {
                        ForEach(store.projects) { project in
                            Button {
                                selectedProjectID = project.id
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(project.name).font(.headline)
                                        Text("\(project.sessionIDs.count) sessions, \(project.anchors.count) anchors")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selectedProjectID == project.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.blue)
                                    }
                                }
                            }
                            .tint(.primary)
                        }
                    }

                    if selectedProjectID != nil {
                        Section {
                            Button {
                                performExport()
                            } label: {
                                if isExporting {
                                    ProgressView()
                                        .frame(maxWidth: .infinity)
                                } else {
                                    Label("Export to Files", systemImage: "square.and.arrow.up")
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .disabled(isExporting)
                        }
                    }
                }
            }
            .navigationTitle("Export")
            .alert("Export Error", isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(isPresented: $showShareSheet) {
                if let url = exportURL {
                    ShareSheet(activityItems: [url])
                }
            }
        }
    }

    private func performExport() {
        guard let projectID = selectedProjectID,
              let project = store.projects.first(where: { $0.id == projectID }) else { return }

        isExporting = true

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let sessions = store.loadSessions(for: project)
                let url = try ExportManager.export(project: project, sessions: sessions)
                DispatchQueue.main.async {
                    self.exportURL = url
                    self.showShareSheet = true
                    self.isExporting = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = error.localizedDescription
                    self.isExporting = false
                }
            }
        }
    }
}

/// Minimal UIKit share sheet wrapper for SwiftUI.
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
