import SwiftUI

/// A raster transform belongs to the viewer, never to the notebook's image input.
struct NotebookImageTransform {
    enum Mode { case fit, fill, custom }
    var mode: Mode = .fit
    var scale: CGFloat = 1
    var rotation = 0
    var flipHorizontal = false
    var flipVertical = false
    var pan: CGSize = .zero

    func orientedSize(_ image: CGSize) -> CGSize {
        rotation % 180 == 0 ? image : CGSize(width: image.height, height: image.width)
    }
    func fittedScale(image: CGSize, viewport: CGSize) -> CGFloat {
        let size = orientedSize(image)
        return min(max(1, viewport.width) / max(1, size.width), max(1, viewport.height) / max(1, size.height))
    }
    func effectiveScale(image: CGSize, viewport: CGSize) -> CGFloat {
        let size = orientedSize(image)
        switch mode {
        case .fit: return fittedScale(image: image, viewport: viewport)
        case .fill: return max(max(1, viewport.width) / max(1, size.width), max(1, viewport.height) / max(1, size.height))
        case .custom: return scale
        }
    }
    func constrained(_ offset: CGSize, image: CGSize, viewport: CGSize, scale: CGFloat) -> CGSize {
        let size = orientedSize(image)
        let x = max(0, (size.width * scale - viewport.width) / 2)
        let y = max(0, (size.height * scale - viewport.height) / 2)
        return CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
    }
    mutating func zoom(_ factor: CGFloat, image: CGSize, viewport: CGSize, displayScale: CGFloat) {
        let previous = effectiveScale(image: image, viewport: viewport)
        let fit = fittedScale(image: image, viewport: viewport), actual = 1 / max(1, displayScale)
        scale = max(min(fit, actual) / 16, min(max(fit, actual) * 32, previous * factor))
        mode = .custom
        pan = constrained(CGSize(width: pan.width * scale / previous, height: pan.height * scale / previous), image: image, viewport: viewport, scale: scale)
    }
    mutating func setMode(_ value: Mode) { mode = value; pan = .zero }
    mutating func actualSize(displayScale: CGFloat) { scale = 1 / max(1, displayScale); setMode(.custom) }
    mutating func rotate(_ degrees: Int) { rotation = (rotation + degrees + 360) % 360; pan = .zero }
}

struct NotebookRasterViewer: View {
    let panel: NotebookFigurePanel
    @State private var transform = NotebookImageTransform()
    @State private var viewport: CGSize = CGSize(width: 1, height: 1)
    @State private var lightBackground = false
    @GestureState private var drag: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    @Environment(\.displayScale) private var displayScale
    private var imageSize: CGSize { CGSize(width: max(1, panel.width), height: max(1, panel.height)) }
    private var scale: CGFloat { transform.effectiveScale(image: imageSize, viewport: viewport) }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                controls
                ScrollView(.horizontal) { controls }
            }.padding(10).frame(maxWidth: .infinity).background(.regularMaterial)
            GeometryReader { geometry in
                let offset = transform.constrained(CGSize(width: transform.pan.width + drag.width, height: transform.pan.height + drag.height),
                    image: imageSize, viewport: geometry.size, scale: scale * magnification)
                ZStack {
                    (lightBackground ? Color.white : Color(white: 0.12))
                    if let image = panel.image(maxPixelSize: 8192) {
                        Image(nsImage: image).resizable()
                            .interpolation(panel.width <= 64 && panel.height <= 64 ? .none : .high)
                            .frame(width: imageSize.width * scale * magnification, height: imageSize.height * scale * magnification)
                            .rotationEffect(.degrees(Double(transform.rotation)))
                            .scaleEffect(x: transform.flipHorizontal ? -1 : 1, y: transform.flipVertical ? -1 : 1)
                            .offset(offset)
                            .accessibilityLabel(panel.caption.isEmpty ? "Notebook image" : panel.caption)
                    } else { Label("Image unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(.gray) }
                }
                .frame(width: geometry.size.width, height: geometry.size.height).clipped().contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in transform.pan = transform.constrained(CGSize(width: transform.pan.width + value.translation.width, height: transform.pan.height + value.translation.height), image: imageSize, viewport: viewport, scale: scale) })
                .simultaneousGesture(MagnificationGesture().updating($magnification) { value, state, _ in state = value }
                    .onEnded { zoom($0) })
                .onTapGesture(count: 2) { if transform.mode == .fit { transform.actualSize(displayScale: displayScale) } else { transform.setMode(.fit) } }
                .onAppear { viewport = geometry.size }
                .onChange(of: geometry.size) { viewport = geometry.size; transform.pan = transform.constrained(transform.pan, image: imageSize, viewport: viewport, scale: scale) }
            }
            Text("Drag to pan · Pinch to zoom · Double-click for fit / 1:1")
                .font(.caption).foregroundStyle(NotebookPalette.muted).padding(8)
        }
        .background(NotebookPalette.card)
        .accessibilityIdentifier("image-viewer")
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { zoom(1 / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("Zoom out").keyboardShortcut("-", modifiers: [])
            Text("\(Int((scale * displayScale * 100).rounded()))%")
                .font(.caption.monospacedDigit()).frame(minWidth: 48).accessibilityIdentifier("image-viewer-zoom")
            Button { zoom(1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                .accessibilityLabel("Zoom in").keyboardShortcut("=", modifiers: [])
            Divider().frame(height: 18)
            Button("Fit") { transform.setMode(.fit) }.help("Fit the whole image").keyboardShortcut("f", modifiers: [])
            Button("Fill") { transform.setMode(.fill) }.help("Fill the viewport")
            Button("1:1") { transform.actualSize(displayScale: displayScale) }
                .help("One image pixel per screen pixel").keyboardShortcut("1", modifiers: [])
            Divider().frame(height: 18)
            Button { transform.rotate(-90) } label: { Image(systemName: "rotate.left") }.accessibilityLabel("Rotate left")
            Button { transform.rotate(90) } label: { Image(systemName: "rotate.right") }.accessibilityLabel("Rotate right").keyboardShortcut("r", modifiers: [])
            Button { transform.flipHorizontal.toggle() } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }.accessibilityLabel("Flip horizontal")
            Button { transform.flipVertical.toggle() } label: { Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down") }.accessibilityLabel("Flip vertical")
            Button("Reset view") { transform = NotebookImageTransform() }.keyboardShortcut("0", modifiers: [])
            Button { lightBackground.toggle() } label: { Image(systemName: "circle.lefthalf.filled") }.accessibilityLabel("Toggle image background")
        }.buttonStyle(.bordered).controlSize(.small).fixedSize()
    }
    private func zoom(_ factor: CGFloat) { transform.zoom(factor, image: imageSize, viewport: viewport, displayScale: displayScale) }
}
