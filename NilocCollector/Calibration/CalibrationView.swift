import SwiftUI
import PhotosUI

/// The calibration screen lets the user:
/// 1. Import a floorplan image from Photos or Files.
/// 2. Tap points on the floorplan.
/// 3. Walk to the corresponding physical location and press "Mark".
/// 4. Repeat until 3+ anchors are placed, then save.
///
/// The floorplan is displayed in a zoomable scroll view. Anchor markers are
/// rendered as numbered circles on top of the image.
struct CalibrationView: View {
    @ObservedObject var viewModel: CalibrationViewModel
    @Binding var project: BuildingProject
    let onSave: () -> Void

    @State private var floorplanImage: UIImage?
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var photoPickerItem: PhotosPickerItem?
    @State private var imageSize: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            if let image = floorplanImage {
                floorplanSection(image: image)
            } else {
                importSection
            }

            controlBar
        }
        .navigationTitle("Calibrate: \(project.name)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            loadExistingFloorplan()
            viewModel.anchors = project.anchors
            if !viewModel.arManager.isRunning {
                viewModel.arManager.startSession()
            }
        }
    }

    // MARK: - Import

    private var importSection: some View {
        VStack(spacing: 16) {
            Spacer()
            Text("Import a floorplan image to begin calibration.")
                .foregroundStyle(.secondary)

            PhotosPicker(selection: $photoPickerItem, matching: .images) {
                Label("From Photos", systemImage: "photo")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 40)
            .onChange(of: photoPickerItem) { _, item in
                loadFromPhotoPicker(item)
            }

            Button {
                showFilePicker = true
            } label: {
                Label("From Files", systemImage: "folder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 40)
            .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.png, .jpeg]) { result in
                if case .success(let url) = result {
                    loadImageFromURL(url)
                }
            }
            Spacer()
        }
    }

    // MARK: - Floorplan

    private func floorplanSection(image: UIImage) -> some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: geo.size.width)
                        .onTapGesture { location in
                            // Convert tap location to image pixel coordinates.
                            let displayWidth = geo.size.width
                            let scale = image.size.width / displayWidth
                            let pixelX = location.x * scale
                            let pixelY = location.y * scale
                            viewModel.setPixelPoint(CGPoint(x: pixelX, y: pixelY))
                        }

                    // Render anchor markers.
                    let displayWidth = geo.size.width
                    let scale = displayWidth / image.size.width
                    ForEach(Array(viewModel.anchors.enumerated()), id: \.element.id) { idx, anchor in
                        Circle()
                            .fill(Color.blue)
                            .frame(width: 20, height: 20)
                            .overlay(Text("\(idx + 1)").font(.caption2).foregroundColor(.white))
                            .position(
                                x: anchor.pixelPosition.x * scale,
                                y: anchor.pixelPosition.y * scale
                            )
                    }

                    // Pending point marker.
                    if let pending = viewModel.pendingPixelPoint {
                        Circle()
                            .strokeBorder(Color.orange, lineWidth: 2)
                            .frame(width: 24, height: 24)
                            .position(
                                x: pending.x * scale,
                                y: pending.y * scale
                            )
                    }
                }
            }
        }
    }

    // MARK: - Controls

    private var controlBar: some View {
        VStack(spacing: 8) {
            Divider()

            if let error = viewModel.residualError {
                Text("Residual: \(String(format: "%.1f", error)) px (\(viewModel.anchors.count) anchors)")
                    .font(.caption)
                    .foregroundStyle(error < 10 ? .green : .orange)
            }

            HStack {
                Button("Mark Position") {
                    viewModel.markCurrentPosition()
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.pendingPixelPoint == nil)

                Spacer()

                if !viewModel.anchors.isEmpty {
                    Button("Undo Last") {
                        if let last = viewModel.anchors.last {
                            viewModel.removeAnchor(last)
                        }
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button("Save") {
                    project.anchors = viewModel.anchors
                    project.affineTransform = viewModel.affineTransform
                    if let img = floorplanImage {
                        project.floorplanWidth = Int(img.size.width)
                        project.floorplanHeight = Int(img.size.height)
                    }
                    onSave()
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.anchors.count < 2)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Image Loading

    private func loadExistingFloorplan() {
        let url = ProjectStore.floorplanURL(for: project)
        if FileManager.default.fileExists(atPath: url.path),
           let data = try? Data(contentsOf: url),
           let img = UIImage(data: data) {
            floorplanImage = img
            imageSize = img.size
        }
    }

    private func loadFromPhotoPicker(_ item: PhotosPickerItem?) {
        guard let item else { return }
        item.loadTransferable(type: Data.self) { result in
            if case .success(let data) = result, let data,
               let img = UIImage(data: data) {
                DispatchQueue.main.async {
                    self.floorplanImage = img
                    self.imageSize = img.size
                    self.saveFloorplan(img)
                }
            }
        }
    }

    private func loadImageFromURL(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
            floorplanImage = img
            imageSize = img.size
            saveFloorplan(img)
        }
    }

    private func saveFloorplan(_ image: UIImage) {
        guard let data = image.pngData() else { return }
        let url = ProjectStore.floorplanURL(for: project)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url)
    }
}
