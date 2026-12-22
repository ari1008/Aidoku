import SwiftUI

/// Keeps a page, one of its panels or any part of it.
struct ClipEditor: View {
    let image: UIImage
    @State var clip: Clip
    @Environment(\.dismiss) private var dismiss
    /// In coordinates from 0 to 1. The whole page when nothing is chosen.
    @State private var area: CGRect?
    @State private var drawing: CGRect?
    @State private var panels: [CGRect] = []
    @State private var failed = false

    private static let page = CGRect(x: 0, y: 0, width: 1, height: 1)

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                Text(panels.isEmpty ? "CLIP_DRAW" : "CLIP_DRAW_OR_PANEL").font(.caption).foregroundColor(.secondary)
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay(GeometryReader { selection(in: $0.size) })
                    .frame(maxHeight: .infinity)
                TextField("CLIP_NOTE", text: $clip.comment).textFieldStyle(.roundedBorder)
            }
            .padding()
            .navigationTitle("CLIP_KEEP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("CANCEL") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("SAVE", action: save) }
            }
            .alert("SPACE_FAILED", isPresented: $failed) { Button("OK") {} }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled()
        .task {
            let image = image
            panels = await Task.detached { PanelDetector.panels(in: image, rightToLeft: false) }.value
        }
    }

    private func selection(in size: CGSize) -> some View {
        let chosen = drawing ?? area ?? Self.page
        let frame = CGRect(
            x: chosen.minX * size.width, y: chosen.minY * size.height,
            width: chosen.width * size.width, height: chosen.height * size.height
        )
        return ZStack {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(frame)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            Path(frame).stroke(Color.accentColor, lineWidth: 2)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drawing = rect(of: $0, in: size) }
                .onEnded { drag in
                    drawing = nil
                    if let drawn = rect(of: drag, in: size) { area = drawn } else { tap(at: drag.location, in: size) }
                }
        )
    }

    /// Nil for what is only a tap.
    private func rect(of drag: DragGesture.Value, in size: CGSize) -> CGRect? {
        guard min(abs(drag.translation.width), abs(drag.translation.height)) > 16 else { return nil }
        return CGRect(
            x: min(drag.startLocation.x, drag.location.x) / size.width, y: min(drag.startLocation.y, drag.location.y) / size.height,
            width: abs(drag.translation.width) / size.width, height: abs(drag.translation.height) / size.height
        ).intersection(Self.page)
    }

    private func tap(at point: CGPoint, in size: CGSize) {
        let panel = panels.first { $0.contains(CGPoint(x: point.x / size.width, y: point.y / size.height)) }
        area = panel == area ? nil : panel
    }

    private func save() {
        do {
            clip.image = try ClipStore.write(image, area: area ?? Self.page)
            try ClipStore.add(clip)
            dismiss()
        } catch {
            failed = true
        }
    }
}

extension UIViewController {
    /// - Parameter focus: Height of the touch, from 0 to 1. Of a very long strip, only the part around it is offered.
    func keepExcerpt(of image: UIImage, clip: Clip, focus: CGFloat = 0) {
        let window = image.size.width * 2.5 / max(image.size.height, 1)
        let part = window >= 1 ? image : ClipStore.crop(
            image, to: CGRect(x: 0, y: max(0, min(1 - window, focus - window / 2)), width: 1, height: window)
        )
        present(UIHostingController(rootView: ClipEditor(image: part, clip: clip)), animated: true)
    }
}
