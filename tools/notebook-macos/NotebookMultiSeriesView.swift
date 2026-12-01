import AppKit
import SwiftUI

struct NotebookChartSeriesSnapshot: Equatable {
    let settings: NotebookChartSeries
    let chart: NotebookLiveChart
}

/// Share the plot's data-frame margins and outer paper inset with its legend.
struct NotebookChartLegendInsets: Equatable {
    var leading = CGFloat(NotebookLiveChartScene.minimumPadding)
    var trailing = CGFloat(NotebookLiveChartScene.minimumPadding)
    var top: CGFloat = 8
    var bottom = CGFloat(NotebookLiveChartScene.minimumPadding)

    static func make(scene: NotebookPlotScene?, viewport: PlotViewport?, size: CGSize) -> Self {
        guard let scene else { return Self() }
        let frame = scene.plotFrame(view: viewport ?? scene.initialViewport, size: size)
        return Self(leading: frame.minX, trailing: max(0, size.width - frame.maxX), bottom: scene.padding)
    }
}

/// Shared row packing for the interactive legend and its PNG counterpart.
struct NotebookChartLegendLayout {
    static let horizontalSpacing: CGFloat = 12
    static let verticalSpacing: CGFloat = 4
    static let markerWidth: CGFloat = 13
    let frames: [CGRect]
    let size: CGSize

    init(sizes: [CGSize], width: CGFloat) {
        let width = max(1, width.isFinite ? width : 1)
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for size in sizes {
            let item = CGSize(width: min(width, max(1, ceil(size.width))), height: max(24, ceil(size.height)))
            if x > 0 && x + item.width > width {
                x = 0; y += rowHeight + Self.verticalSpacing; rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: item))
            x += item.width + Self.horizontalSpacing; rowHeight = max(rowHeight, item.height)
        }
        self.frames = frames
        self.size = CGSize(width: width, height: sizes.isEmpty ? 0 : y + rowHeight)
    }

    static func measure(_ series: [NotebookChartSeriesSnapshot], width: CGFloat) -> Self {
        let width = max(1, width), font = NotebookPlotTypography.tick
        let sizes = series.map { value -> CGSize in
            let text = value.settings.title as NSString
            let itemWidth = min(width, ceil(text.size(withAttributes: [.font: font]).width) + markerWidth)
            let textSize = text.boundingRect(with: CGSize(width: max(1, itemWidth - markerWidth), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).size
            return CGSize(width: itemWidth, height: ceil(textSize.height) + 8)
        }
        return Self(sizes: sizes, width: width)
    }
}

private struct NotebookChartLegendFlow: Layout {
    private func layout(width: CGFloat, subviews: Subviews) -> NotebookChartLegendLayout {
        let sizes = subviews.map { view -> CGSize in
            let ideal = view.sizeThatFits(.unspecified)
            return view.sizeThatFits(ProposedViewSize(width: min(width, ideal.width), height: nil))
        }
        return NotebookChartLegendLayout(sizes: sizes, width: width)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let idealWidth = subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(.unspecified).width + NotebookChartLegendLayout.horizontalSpacing }
        return layout(width: max(1, proposal.width ?? idealWidth), subviews: subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = layout(width: bounds.width, subviews: subviews).frames
        for (index, view) in subviews.enumerated() {
            let frame = frames[index]
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                       proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}
private struct NotebookChartLegendHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
enum NotebookMultiSeriesScene {
    static func make(_ series: [NotebookChartSeriesSnapshot], style: NotebookLiveChartStyle, size: CGSize, full: Bool = false) -> NotebookPlotScene? {
        let points = series.flatMap { $0.chart.points }
        guard !points.isEmpty,
              let scene = NotebookLiveChartScene.make(chart: NotebookLiveChart(id: "combined", points: points, total_points: UInt64(points.count), replace_chart: true), style: style, size: size, maximumPoints: 4) else { return nil }
        let bounds = scene.bounds, frame = scene.frame
        let layers: [PlotSceneLayer] = series.compactMap { series in
            let points = series.chart.sampledPoints(maxCount: full ? series.chart.points.count : max(256, Int(frame[2] * 2))).map { point in
                [frame[0] + (point.x - bounds[0]) / (bounds[2] - bounds[0]) * frame[2],
                 frame[1] + (bounds[3] - point.y) / (bounds[3] - bounds[1]) * frame[3]]
            }
            guard !points.isEmpty else { return nil }
            let command = points.count == 1 ? PlotCommand(point: points[0], color: series.settings.stroke, radius: 3) : PlotCommand(line: points, stroke: series.settings.stroke, width: 2)
            return PlotSceneLayer(kind: points.count == 1 ? "points" : "line", commands: [command])
        }
        return NotebookPlotScene(version: scene.version, bounds: bounds, frame: frame, padding: scene.padding, color_scale: false, aspect_equal: false, y_down: false, axes: true, background: scene.background, title: scene.title, x_label: scene.x_label, y_label: scene.y_label, layers: layers, decorations: scene.decorations, typography: scene.typography, ticks: scene.ticks, paper: scene.paper)
    }
}
final class NotebookMultiSeriesRenderState: ObservableObject {
    @Published private(set) var domain: PlotViewport?
    @Published private(set) var legendInsets = NotebookChartLegendInsets()
    private var series: [NotebookChartSeriesSnapshot] = []
    private var style: NotebookLiveChartStyle?
    private var size = CGSize.zero
    private var revision = 0
    func capture(_ series: [NotebookChartSeriesSnapshot], style: NotebookLiveChartStyle, size: CGSize, scene: NotebookPlotScene?, viewport: PlotViewport? = nil) {
        self.series = series; self.style = style; self.size = size; revision += 1
        let revision = revision, domain = scene?.initialViewport
        let insets = NotebookChartLegendInsets.make(scene: scene, viewport: viewport, size: size)
        if domain != self.domain || insets != legendInsets {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == revision else { return }
                if self.domain != domain { self.domain = domain }
                if self.legendInsets != insets { self.legendInsets = insets }
            }
        }
    }
    func png(viewport: PlotViewport?, series selection: [NotebookChartSeriesSnapshot]? = nil) -> Data? {
        // The caller freezes the current selection, even if its canvas redraw is
        // still throttled. Do not export a stale pre-toggle capture.
        let series = selection ?? self.series
        guard let style, let scene = NotebookMultiSeriesScene.make(series, style: style, size: size, full: true) else { return nil }
        let insets = NotebookChartLegendInsets.make(scene: scene, viewport: viewport, size: size)
        let legend = NotebookChartLegendLayout.measure(series, width: max(1, size.width - insets.leading - insets.trailing))
        let height = size.height + insets.top + legend.size.height + insets.bottom, scale = 2.0
        let width = Int(size.width * scale), pixelsHigh = Int(height * scale)
        guard width > 0, pixelsHigh > 0, width <= 8192, pixelsHigh <= 8192, width * pixelsHigh <= 16_000_000,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        let cg = graphics.cgContext; cg.translateBy(x: 0, y: Double(pixelsHigh)); cg.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        scene.drawBackground(size: CGSize(width: size.width, height: height))
        scene.draw(view: viewport ?? scene.initialViewport, size: size)
        for (index, value) in series.enumerated() {
            let frame = legend.frames[index].offsetBy(dx: insets.leading, dy: size.height + insets.top)
            let x = frame.minX, y = frame.minY
            let color = PlotCommand.color(value.settings.stroke) ?? .black
            color.setFill(); NSBezierPath(ovalIn: CGRect(x: x, y: y + 8, width: 7, height: 7)).fill()
            let text = value.settings.title as NSString
            text.draw(with: CGRect(x: x + NotebookChartLegendLayout.markerWidth, y: y + 4,
                                   width: max(1, frame.width - NotebookChartLegendLayout.markerWidth), height: max(1, frame.height - 8)),
                      options: [.usesLineFragmentOrigin, .usesFontLeading],
                      attributes: [.font: NotebookPlotTypography.tick, .foregroundColor: color])
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
final class NotebookMultiSeriesCanvasView: PlotCanvasView {
    var renderState: NotebookMultiSeriesRenderState?
    var onViewportChanged: ((PlotViewport?) -> Void)?
    private(set) var displayed: [NotebookChartSeriesSnapshot] = []
    private var pending: [NotebookChartSeriesSnapshot]?
    private var style: NotebookLiveChartStyle?
    private var selectedViewport: PlotViewport?
    private var renderedSize = CGSize.zero
    private var sceneDirty = true
    private var lastDisplay = -Double.infinity
    private var refreshWork: DispatchWorkItem?
    private(set) var sceneBuildCount = 0
    deinit { refreshWork?.cancel() }
    func configure() {
        setAccessibilityElement(true); setAccessibilityRole(.image)
        onZoom = { [weak self] value in self?.selectViewport(value); self?.onViewportChanged?(value) }
        onReset = { [weak self] in self?.selectViewport(nil); self?.onViewportChanged?(nil) }
    }
    func selectViewport(_ value: PlotViewport?) {
        guard selectedViewport != value else { return }
        selectedViewport = value; viewport = value ?? scene?.initialViewport
        dragStart = nil; dragEnd = nil; sceneDirty = true; needsDisplay = true
    }
    func update(_ series: [NotebookChartSeriesSnapshot], style: NotebookLiveChartStyle, running: Bool) {
        let changedStyle = self.style != style || (pending ?? displayed).map(\.settings) != series.map(\.settings)
        self.style = style
        if !changedStyle && (pending ?? displayed) == series { if !running && pending != nil { flush() }; return }
        pending = series
        let remaining = NotebookLiveChartCanvasView.refreshInterval - (ProcessInfo.processInfo.systemUptime - lastDisplay)
        if !running || changedStyle || displayed.isEmpty || remaining <= 0 { flush() }
        else if refreshWork == nil {
            let work = DispatchWorkItem { [weak self] in self?.flush() }; refreshWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
        }
    }
    private func flush() {
        refreshWork?.cancel(); refreshWork = nil
        guard let pending else { return }
        displayed = pending; self.pending = nil; lastDisplay = ProcessInfo.processInfo.systemUptime
        sceneDirty = true; needsDisplay = true
        setAccessibilityLabel("Multi-series chart: " + displayed.map { $0.settings.title }.joined(separator: ", "))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let style else { return }
        if sceneDirty || renderedSize != bounds.size {
            scene = NotebookMultiSeriesScene.make(displayed, style: style, size: bounds.size)
            imageSize = bounds.size; viewport = selectedViewport ?? scene?.initialViewport
            renderedSize = bounds.size; sceneDirty = false; sceneBuildCount += 1
            renderState?.capture(displayed, style: style, size: bounds.size, scene: scene, viewport: viewport)
        }
        super.draw(dirtyRect)
    }
}
private struct NotebookMultiSeriesCanvas: NSViewRepresentable {
    let series: [NotebookChartSeriesSnapshot], style: NotebookLiveChartStyle
    let running: Bool
    @Binding var viewport: PlotViewport?
    let renderState: NotebookMultiSeriesRenderState
    func makeNSView(context: Context) -> NotebookMultiSeriesCanvasView { let view = NotebookMultiSeriesCanvasView(); view.configure(); return view }
    func updateNSView(_ view: NotebookMultiSeriesCanvasView, context: Context) {
        view.renderState = renderState; view.onViewportChanged = { viewport = $0 }
        view.selectViewport(viewport); view.update(series, style: style, running: running)
    }
}
struct NotebookMultiSeriesView: View {
    @ObservedObject var model: NotebookModel
    let component: NotebookBoardComponent, tab: NotebookTab
    var height: CGFloat? = nil
    var sourceCell: NotebookCell? = nil
    @State private var hidden: Set<String> = []
    @State private var legendHeight: CGFloat = 0
    @State private var axisLimits: PlotAxisLimits?
    private var viewport: PlotViewport? { axisLimits?.viewport }
    private var viewportBinding: Binding<PlotViewport?> {
        Binding(get: { viewport }, set: { axisLimits = $0.map(PlotAxisLimits.init) })
    }
    @State private var error: String?
    @StateObject private var renderState = NotebookMultiSeriesRenderState()
    private var all: [NotebookChartSeriesSnapshot] {
        (component.settings.series ?? []).map { settings in
            let chart: NotebookLiveChart?
            if let sourceCell { chart = model.cellChart(settings.id, cell: sourceCell, tab: tab) }
            else { chart = model.liveChart(settings.id, in: tab) }
            return .init(settings: settings, chart: chart ?? NotebookLiveChart(id: settings.id, points: [], total_points: 0, replace_chart: true))
        }
    }
    private var visible: [NotebookChartSeriesSnapshot] { all.filter { !hidden.contains($0.settings.id) } }
    private var style: NotebookLiveChartStyle { NotebookLiveChartStyle(title: component.title, xLabel: component.x_label ?? "X", yLabel: component.y_label ?? "Y", stroke: component.stroke ?? "#86505f", yMin: component.y_min, yMax: component.y_max, xMin: component.x_min, xMax: component.x_max, xStep: component.x_step, yStep: component.y_step, appearance: NotebookLiveChartAppearance(rawValue: component.settings.chart_style ?? "") ?? .plain).applying(axisLimits) }
    private var plotHeight: CGFloat { height.map { max(180, $0 - 60) } ?? 300 }
    private var historyStatus: String? {
        let stale = all.filter { isStale($0.settings.id) }.count
        let limited = all.filter { $0.chart.total_points > UInt64($0.chart.points.count) }.count
        let parts = [stale > 0 ? "Previous samples · stale (\(stale) series)" : nil,
                     limited > 0 ? "Limited history (\(limited) series)" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    private var historyDetails: String {
        all.filter { isStale($0.settings.id) || $0.chart.total_points > UInt64($0.chart.points.count) }.map {
            "\($0.settings.title): \($0.chart.points.count) retained / \($0.chart.total_points) points" + (isStale($0.settings.id) ? " · stale" : "")
        }.joined(separator: "\n")
    }
    var body: some View {
        NotebookLiveContent(updates: model.liveUpdates(in: tab, cell: sourceCell, kind: .charts)) { display }
    }
    private var display: some View {
        // Freeze live data before passing the lazy canvas builder to controls.
        // Otherwise unchanged model references can make SwiftUI reuse a builder
        // that was evaluated before the first chart publication.
        let series = visible
        return VStack(alignment: .leading, spacing: 8) {
            NotebookPlotControls(initialViewport: renderState.domain, viewport: viewportBinding, axisLimits: $axisLimits, onSave: save,
                                 resetBadgeBottomInset: legendHeight) {
                VStack(spacing: 0) {
                    Group {
                        if series.contains(where: { !$0.chart.points.isEmpty }) {
                            NotebookMultiSeriesCanvas(series: series, style: style,
                                running: model.executingWorker, viewport: viewportBinding, renderState: renderState)
                        } else if series.isEmpty {
                            ContentUnavailableView("No visible series", systemImage: "chart.xyaxis.line", description: Text("Enable a series in the legend."))
                        } else { ContentUnavailableView("Waiting for series", systemImage: "chart.xyaxis.line", description: Text("Publish points to the configured channels.")) }
                    }
                    .frame(height: plotHeight)
                    legend.padding(.leading, renderState.legendInsets.leading)
                        .padding(.trailing, renderState.legendInsets.trailing)
                        .padding(.top, renderState.legendInsets.top)
                        .padding(.bottom, renderState.legendInsets.bottom)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: NotebookChartLegendHeight.self, value: proxy.size.height)
                        })
                }
                .modifier(NotebookLiveChartSurface(appearance: style.appearance, shadow: component.shadow ?? false))
                .environment(\.colorScheme, .light)
            }
            .onPreferenceChange(NotebookChartLegendHeight.self) { legendHeight = $0 }
            if let historyStatus {
                Text(historyStatus).font(.caption2).foregroundStyle(NotebookPalette.muted)
                    .fixedSize(horizontal: false, vertical: true).help(historyDetails)
            }
            if let caption = component.caption, !caption.isEmpty { Text(caption).font(.caption).foregroundStyle(NotebookPalette.muted).fixedSize(horizontal: false, vertical: true) }
            if let error { Text(error).font(.caption).foregroundStyle(NotebookPalette.error) }
        }
    }
    private var legend: some View {
        NotebookChartLegendFlow {
            ForEach(component.settings.series ?? []) { series in
                Button { if !hidden.insert(series.id).inserted { hidden.remove(series.id) } } label: {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: hidden.contains(series.id) ? "circle" : "circle.fill")
                            .resizable().frame(width: 7, height: 7).padding(.top, 4)
                        Text(series.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4).frame(minHeight: 24, alignment: .leading).contentShape(Rectangle())
                    .foregroundStyle(Color(nsColor: NotebookPalette.native(UInt32(series.stroke.dropFirst(), radix: 16) ?? 0x86505f)))
                    .opacity(hidden.contains(series.id) ? 0.5 : 1)
                }.buttonStyle(.plain).font(Font(NotebookPlotTypography.tick))
                    .accessibilityLabel("Toggle series \(series.title)")
                    .accessibilityValue(hidden.contains(series.id) ? "Hidden" : "Visible")
                }
        }.fixedSize(horizontal: false, vertical: true).layoutPriority(1)
    }
    private func isStale(_ channel: String) -> Bool {
        if let sourceCell { return model.executingCells[tab.id] != sourceCell.id && model.figureIsStale(for: sourceCell, in: tab) }
        return model.liveChartIsStale(channel, in: tab)
    }
    private func save() {
        let selected = visible
        guard !selected.isEmpty else { error = "Enable at least one series before saving the chart."; return }
        guard let bytes = renderState.png(viewport: viewport, series: selected) else { error = "Unable to render plot."; return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = "series.png"
        if panel.runModal() == .OK, let url = panel.url { do { try bytes.write(to: url, options: .atomic) } catch { self.error = error.localizedDescription } }
    }
}
