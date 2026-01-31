import SwiftUI

/// Displays the floorplan image with a live position dot showing
/// where the user currently is, based on the ARKit pose transformed
/// through the calibrated affine mapping.
struct FloorplanOverlayView: View {
    let image: UIImage
    let currentPixelPosition: SIMD2<Double>?
    let pathPoints: [SIMD2<Double>]

    var body: some View {
        GeometryReader { geo in
            let displayWidth = geo.size.width
            let scale = displayWidth / image.size.width

            ZStack(alignment: .topLeading) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: displayWidth)

                // Draw the recorded path so far.
                Path { path in
                    guard let first = pathPoints.first else { return }
                    path.move(to: CGPoint(x: first.x * scale, y: first.y * scale))
                    for pt in pathPoints.dropFirst() {
                        path.addLine(to: CGPoint(x: pt.x * scale, y: pt.y * scale))
                    }
                }
                .stroke(Color.blue.opacity(0.6), lineWidth: 2)

                // Live position dot.
                if let pos = currentPixelPosition {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 12, height: 12)
                        .position(x: pos.x * scale, y: pos.y * scale)
                }
            }
        }
    }
}
