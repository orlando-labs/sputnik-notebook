import AppKit
import Charts
import CryptoKit
import Foundation
import SwiftUI

private enum TestError: Error { case failed(String) }
private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw TestError.failed(message) }
}

private enum Renderer: String { case none, legacy, native }
private final class BenchmarkDriver: ObservableObject {
    @Published var renderer = Renderer.none
}

private final class LiveChartFixtureStore: ObservableObject {
    @Published var chart: NotebookLiveChart
    @Published var shadow = false
    var authoredBounds = false
    init(_ chart: NotebookLiveChart) { self.chart = chart }
}

private struct LiveChartFixture: View {
    @ObservedObject var store: LiveChartFixtureStore
    var body: some View {
        NotebookLiveChartView(chart: store.chart, title: "Training loss", xLabel: "Optimizer step",
                              yLabel: "Cross-entropy loss", stroke: "#d97706",
                              yMin: store.authoredBounds ? 0 : nil, yMax: store.authoredBounds ? 100 : nil,
                              xMin: store.authoredBounds ? 0 : nil, xMax: store.authoredBounds ? 15 : nil,
                              shadow: store.shadow).equatable().padding(16)
    }
}

/// Previous implementation, retained only as a benchmark reference.
private struct LegacyChart: View {
    let chart: NotebookLiveChart, title: String, xLabel: String, yLabel: String, color: Color
    var body: some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            Chart(Array(chart.sampledPoints(maxCount: 3600).enumerated()), id: \.offset) { item in
                LineMark(x: .value(xLabel, item.element.x), y: .value(yLabel, item.element.y))
                    .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartXAxisLabel(position: .bottom) { Text(xLabel).font(.caption) }
            .chartYAxisLabel(position: .leading) { Text(yLabel).font(.caption) }
            .chartLegend(.hidden)
        }.frame(height: 360)
    }
}

private struct BenchmarkBoard: View {
    @ObservedObject var model: NotebookModel
    @ObservedObject var driver: BenchmarkDriver
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if driver.renderer != .none, let tab = model.activeTab {
                    let progress = model.boardProgress(in: tab)
                    if !progress.isEmpty { NotebookProgressView(items: progress, running: model.executingWorker) }
                    let loss = model.liveChart("loss", in: tab) ?? NotebookLiveChart(id: "loss", points: [], total_points: 0, replace_chart: true)
                    let accuracy = model.liveChart("accuracy", in: tab) ?? NotebookLiveChart(id: "accuracy", points: [], total_points: 0, replace_chart: true)
                    if driver.renderer == .legacy {
                        LegacyChart(chart: loss, title: "Training loss", xLabel: "Optimizer step",
                                    yLabel: "Cross-entropy loss", color: .orange)
                        LegacyChart(chart: accuracy, title: "Held-out test accuracy", xLabel: "Epoch",
                                    yLabel: "Accuracy (%)", color: .green)
                    } else {
                        NotebookLiveChartView(chart: loss, title: "Training loss", xLabel: "Optimizer step",
                                              yLabel: "Cross-entropy loss", stroke: "#d97706",
                                              running: model.executingWorker).equatable()
                        NotebookLiveChartView(chart: accuracy, title: "Held-out test accuracy", xLabel: "Epoch",
                                              yLabel: "Accuracy (%)", stroke: "#059669", yMin: 0, yMax: 100,
                                              running: model.executingWorker).equatable()
                    }
                } else { Text("Training without visualization").padding(40) }
            }.padding(24)
        }
    }
}

@main
private enum LiveChartTests {
    @MainActor
    static func main() async {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        do {
            try axisLimitsTests()
            try tickSpacingTests()
            if CommandLine.arguments.contains("--axis-editor-ui") { try axisEditorUITests() }
            else { try rendererTests() }
            if let flag = CommandLine.arguments.firstIndex(of: "--training-benchmark") {
                try await trainingBenchmark(worker: CommandLine.arguments[flag + 1],
                                            project: CommandLine.arguments[flag + 2])
            }
            print("notebook macOS live chart tests passed")
        } catch {
            fputs("live chart tests failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func tickSpacingTests() throws {
        let chart = NotebookLiveChart(id: "loss", points: [.init(x: 1, y: 0.265), .init(x: 2, y: 0.445)],
                                      total_points: 2, replace_chart: true)
        for appearance in NotebookLiveChartAppearance.allCases {
            for requested in [false, true] {
                let style = NotebookLiveChartStyle(title: "Loss", xLabel: "Epoch", yLabel: "Loss", stroke: "#2276da",
                    xStep: requested ? 100 : nil, yStep: requested ? 100 : nil, appearance: appearance)
                let size = CGSize(width: 350, height: 240)
                let scene = NotebookLiveChartScene.make(chart: chart, style: style, size: size)!
                for range in [[0, 0.265, 3, 0.445], [1.01, 83.1, 1.09, 96.9], [-0.48, -0.48, -0.26, -0.26],
                              [1e10, 1e-8, 1e10 + 0.1, 1.1e-8]] {
                    let view = PlotViewport(range)!, frame = scene.plotFrame(view: view, size: size)
                    for axis in ["x", "y"] {
                        let ticks = scene.axisTicks(view: view, frame: frame, axis: axis)
                        let low = axis == "x" ? view.xMin : view.yMin, high = axis == "x" ? view.xMax : view.yMax
                        try check(ticks.values.count >= 2 && ticks.values.allSatisfy { $0 >= low && $0 <= high },
                                  "every visible axis needs at least two ticks, including narrow, offset and negative domains")
                        let labels = ticks.values.map { NotebookPlotScene.tick($0, span: min(ticks.step, high - low)) }
                        try check(Set(labels).count >= 2, "tick labels must distinguish the visible values")
                        if scene.paper != nil {
                            let major = scene.paperGridLines(view: view, frame: frame).filter { $0.axis == axis && $0.level == 10 }
                            try check(major.map(\.value) == ticks.values, "paper major lines follow every labeled tick")
                        }
                    }
                }
                if appearance == .graphPaperAmber && !requested {
                    try scene.png(view: scene.initialViewport, width: 350, height: 240)!.write(to:
                        URL(fileURLWithPath: "build/live-chart-axis-ticks-preview.png"))
                }
            }
            let style = NotebookLiveChartStyle(title: "Loss", xLabel: "Epoch", yLabel: "Loss", stroke: "#2276da",
                xStep: 0.5, yStep: 0.05, appearance: appearance)
            let size = CGSize(width: 600, height: 360)
            let scene = NotebookLiveChartScene.make(chart: chart, style: style, size: size)!
            let frame = scene.plotFrame(view: scene.initialViewport, size: size)
            try check(scene.ticks?.x_step == 0.5 && scene.ticks?.y_step == 0.05, "live scene retains authored tick spacing")
            try check(scene.axisTicks(view: scene.initialViewport, frame: frame, axis: "x").step == 0.5 &&
                      scene.axisTicks(view: scene.initialViewport, frame: frame, axis: "y").step == 0.05,
                      "both appearance styles use custom X and Y steps")
            let component = NotebookBoardComponent(id: "loss", kind: "live_chart", title: "Loss", x_step: 0.5, y_step: 0.05)
            let saved = try JSONDecoder().decode(NotebookBoardComponent.self, from: JSONEncoder().encode(component))
            try check(saved.x_step == 0.5 && saved.y_step == 0.05, "tick spacing survives component serialization")
        }
    }

    @MainActor
    private static func axisEditorUITests() throws {
        let store = LiveChartFixtureStore(.init(id: "accuracy", points: [.init(x: 1, y: 60), .init(x: 12, y: 95)], total_points: 2, replace_chart: true))
        store.authoredBounds = true
        let host = NSHostingView(rootView: LiveChartFixture(store: store))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        window.contentView = host; window.makeKeyAndOrderFront(nil)
        func settle() {
            host.layoutSubtreeIfNeeded()
            if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: bitmap) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            host.layoutSubtreeIfNeeded()
        }
        func views<T: NSView>(_ root: NSView, of type: T.Type) -> [T] {
            (root as? T).map { [$0] } ?? root.subviews.flatMap { views($0, of: type) }
        }
        settle()
        let canvas = views(host, of: NotebookLiveChartCanvasView.self).first!
        let button = views(host, of: NSPopUpButton.self).first!, menu = button.menu!
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            menu.cancelTracking()
            if let index = menu.items.firstIndex(where: { $0.title == "Axes…" }) { menu.performActionForItem(at: index) }
        }
        button.performClick(nil); settle()
        func fields() -> [NSTextField] { views(host, of: NSTextField.self).filter { $0.placeholderString == "Automatic" } }
        try check(fields().count == 4, "Axes menu opens four fields with Automatic placeholders")
        func edit(_ index: Int, _ text: String, submit: Bool = true) throws {
            let field = fields()[index]; field.selectText(nil)
            guard let editor = field.currentEditor() as? NSTextView else { throw TestError.failed("axis field editor missing") }
            editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
            editor.insertText(text, replacementRange: editor.selectedRange())
            if submit { editor.insertNewline(nil) } else { window.makeFirstResponder(nil) }
            settle()
        }
        try edit(2, "")
        try check(canvas.viewport?.values == [0, 60, 15, 100] && fields()[2].stringValue.isEmpty,
                  "submitting an empty Y minimum applies automatic data bounds in the actual wrapper")
        store.chart.points.append(.init(x: 20, y: 40)); store.chart.total_points += 1; settle()
        try check(canvas.viewport?.values == [0, 40, 15, 100] && fields()[2].stringValue.isEmpty,
                  "incoming samples move the automatic boundary without replacing its empty field")
        try edit(0, "", submit: false); try edit(1, "", submit: false); try edit(3, "")
        try check(canvas.viewport?.xMax ?? 0 >= 20 && canvas.viewport?.yMin == 40 && canvas.viewport?.yMax == 95 && fields().allSatisfy { $0.stringValue.isEmpty },
                  "clearing every field selects fully automatic axes through the native editor")
        let automatic = canvas.viewport
        try edit(0, "bad")
        try check(canvas.viewport == automatic && fields()[0].stringValue == "bad", "invalid input retains the previous selection and editable draft")
        try edit(0, "")
        let zoom = PlotViewport([2, 50, 10, 90])!
        canvas.onZoom?(zoom); settle()
        try check(canvas.viewport == zoom && fields().allSatisfy { !$0.stringValue.isEmpty }, "drag zoom replaces automatic fields with explicit bounds")
        canvas.onReset?(); settle()
        try check(canvas.viewport?.values == [0, 0, 15, 100], "double-click reset restores authored limits after automatic editing and zoom")
        print("native automatic axis editor tests passed")
    }

    private static func axisLimitsTests() throws {
        let automatic = PlotAxisLimits(fields: ["", " \n", "", ""])!
        try check(automatic.isAutomatic && automatic.viewport == nil,
                  "empty and whitespace bounds select automatic limits")
        let partial = PlotAxisLimits(fields: ["0", "", "15", "100,0"])!
        try check(partial.yMin == nil && partial.yMax == 100 && partial.viewport == nil,
                  "one empty bound remains automatic while the other three stay fixed")
        let manual = PlotAxisLimits(fields: ["0", "20", "15", "100"])!
        try check(manual.viewport == PlotViewport([0, 20, 15, 100]) && PlotAxisLimits(manual.viewport!) == manual,
                  "manual fields and drag zoom share the same explicit limits")
        for fields in [["0", "bad", "15", "100"], ["0", "nan", "15", "100"],
                       ["0", "", "inf", "100"], ["0", "", "1e150", "100"],
                       ["15", "", "0", "100"], ["0", "100", "15", "100"],
                       ["0", "1", "15", "1.00000000000001"]] {
            try check(PlotAxisLimits(fields: fields) == nil,
                      "malformed, nonfinite, reversed and unresolvable explicit bounds remain invalid")
        }
        let style = NotebookLiveChartStyle(title: "Accuracy", xLabel: "Epoch", yLabel: "%", stroke: "#245b73",
                                           yMin: 0, yMax: 100, xMin: 0, xMax: 15)
        var chart = NotebookLiveChart(id: "accuracy", points: [.init(x: 1, y: 60), .init(x: 12, y: 95)],
                                      total_points: 2, replace_chart: true)
        let size = CGSize(width: 900, height: 360)
        let selected = NotebookLiveChartScene.make(chart: chart, style: style.applying(partial), size: size)!
        try check(selected.bounds == [0, 60, 15, 100], "clearing Y minimum overrides the board's saved zero")
        chart.points.append(.init(x: 20, y: 40)); chart.total_points += 1
        let updated = NotebookLiveChartScene.make(chart: chart, style: style.applying(partial), size: size)!
        try check(updated.bounds == [0, 40, 15, 100], "new samples update only automatic limits")
        let autoScene = NotebookLiveChartScene.make(chart: chart, style: style.applying(automatic), size: size)!
        try check(autoScene.bounds[2] >= 20 && autoScene.bounds[1] == 40 && autoScene.bounds[3] == 95,
                  "clearing all four limits follows data beyond the board's saved range")
        let reset = NotebookLiveChartScene.make(chart: chart, style: style.applying(nil), size: size)!
        try check(reset.bounds == [0, 0, 15, 100], "reset restores the authored board range")
        let outside = PlotAxisLimits(fields: ["", "200", "", ""])!
        let outsideScene = NotebookLiveChartScene.make(chart: chart, style: style.applying(outside), size: size)!
        try check(outsideScene.bounds[1] == 200 && outsideScene.bounds[3] > 200,
                  "an automatic opposite bound expands when the explicit bound lies beyond the data")
        try check(partial.resolved(automatic: reset.initialViewport)?.values == [0, 0, 15, 100],
                  "static figures resolve blank limits against their source scene")
        let render = NotebookLiveChartRenderState()
        render.capture(chart: chart, style: style.applying(partial), size: size, scene: updated, backingScale: 2)
        try check(render.png(viewport: partial.viewport) == updated.png(view: updated.initialViewport, size: size, scale: 2),
                  "PNG export preserves mixed automatic and explicit live limits")
    }

    @MainActor
    private static func rendererTests() throws {
        try check(NotebookProgressDuration.eta(current: 25, total: 100, elapsed: 2_000, done: false, running: true) == 6_000,
                  "ETA uses the average completion rate")
        try check(NotebookProgressDuration.eta(current: 3, total: 4, elapsed: 1_000, done: false, running: true) == 334,
                  "ETA rounds remaining milliseconds up")
        for (current, total, elapsed, done, running) in [
            (0.0, 100.0, UInt64(2_000), false, true), (1, 0, 2_000, false, true),
            (100, 100, 2_000, false, true), (101, 100, 2_000, false, true),
            (25, 100, 2_000, true, true), (25, 100, 2_000, false, false),
            (25, 100, 0, false, true), (.nan, 100, 2_000, false, true),
            (25, .infinity, 2_000, false, true), (25, 100, .max, false, true),
        ] {
            try check(NotebookProgressDuration.eta(current: current, total: total, elapsed: elapsed, done: done, running: running) == nil,
                      "stopped, complete, unknown and invalid progress must not display ETA")
        }
        let progressComponent = NotebookBoardComponent(id: "progress", kind: "progress", title: "Training", show_eta: true)
        let savedProgress = try JSONDecoder().decode(NotebookBoardComponent.self, from: JSONEncoder().encode(progressComponent))
        try check(savedProgress.show_eta == true, "ETA visibility survives saving a progress component")
        let progressDurations: [(UInt64, String)] = [
            (60_000, "00:01:00"), (273_900, "00:04:33"), (3_599_999, "00:59:59"),
            (3_600_000, "01:00:00"), (86_399_999, "23:59:59"), (86_400_000, "1d 00:00:00"),
            (90_061_000, "1d 01:01:01"), (172_800_000, "2d 00:00:00"),
            (.max, "213503982334d 14:25:51")
        ]
        for (milliseconds, expected) in progressDurations {
            try check(NotebookProgressDuration.text(milliseconds) == expected, "progress duration at \(milliseconds) ms must be \(expected)")
        }
        try check(NotebookProgressDuration.text(59_000) == "59 s", "short progress durations retain seconds")
        try check(NotebookPlotTypography.title.pointSize == 20 &&
                  NotebookPlotTypography.tick.pointSize == 11 && NotebookPlotTypography.axis.pointSize == 13 &&
                  [NotebookPlotTypography.title, NotebookPlotTypography.tick, NotebookPlotTypography.axis]
                    .allSatisfy(\.isFixedPitch) &&
                  NSFontManager.shared.weight(of: NotebookPlotTypography.title) >
                    NSFontManager.shared.weight(of: NotebookPlotTypography.tick),
                  "native plots use monospaced titles, ticks and axis labels with a semibold title")
        let points = (0..<2400).map {
            NotebookChartPoint(x: Double($0), y: 0.15 + 2 * exp(-Double($0) / 250) + Double($0 % 13) / 100)
        }
        let chart = NotebookLiveChart(id: "loss", points: points, total_points: 2400, replace_chart: true)
        let style = NotebookLiveChartStyle(title: "Training loss", xLabel: "Optimizer step",
                                           yLabel: "Cross-entropy loss", stroke: "#d97706")
        let large = NotebookLiveChartScene.make(chart: chart, style: style, size: CGSize(width: 900, height: 420))!
        let small = NotebookLiveChartScene.make(chart: chart, style: style, size: CGSize(width: 450, height: 320))!
        try check(large.bounds == small.bounds && large.background == "#ffffff" && large.padding == small.padding,
                  "responsive layouts share the plot package style and numeric domain")
        try check(large.originalFrame.width - small.originalFrame.width == 450 &&
                  small.originalFrame.width > 0 &&
                  large.layers[0].commands[0].width == small.layers[0].commands[0].width,
                  "resizing changes geometry without scaling line width or typography")
        let last = large.layers[0].commands[0].points.last!
        let terminal = large.dataPoint(CGPoint(x: last[0], y: last[1]), view: large.initialViewport, frame: large.originalFrame)
        try check(large.layers[0].commands[0].points.count < chart.points.count && abs(terminal.x - 2399) < 1e-9,
                  "display sampling retains the terminal point")
        let output = URL(fileURLWithPath: "build", isDirectory: true)
        try paperTextureTests(chart: chart, style: style, output: output)
        try large.png(view: large.initialViewport, width: 900, height: 420)!.write(to: output.appendingPathComponent("live-chart-plot-style.png"))
        try small.png(view: small.initialViewport, width: 450, height: 320)!.write(to: output.appendingPathComponent("live-chart-plot-style-narrow.png"))
        let accuracy = NotebookLiveChart(id: "accuracy", points: [NotebookChartPoint(x: 1, y: 98)], total_points: 1, replace_chart: true)
        let accuracyStyle = NotebookLiveChartStyle(title: "Held-out test accuracy", xLabel: "Epoch",
                                                   yLabel: "Accuracy (%)", stroke: "#059669", yMin: 0, yMax: 100)
        let accuracyScene = NotebookLiveChartScene.make(chart: accuracy, style: accuracyStyle, size: CGSize(width: 450, height: 320))!
        try check(accuracyScene.bounds[0] == 0 && accuracyScene.bounds[2] == 2 &&
                  accuracyScene.bounds[1] == 0 && accuracyScene.bounds[3] == 100 &&
                  accuracyScene.layers[0].commands[0].kind == 3, "single-epoch accuracy renders a point on a 0–100 percent axis")
        try accuracyScene.png(view: accuracyScene.initialViewport, width: 450, height: 320)!.write(to: output.appendingPathComponent("live-chart-accuracy-style.png"))
        let smallValues = NotebookLiveChart(id: "loss", points: [NotebookChartPoint(x: 0, y: 0.006684), NotebookChartPoint(x: 1, y: 2.37)],
                                           total_points: 2, replace_chart: true)
        let smallValueScene = NotebookLiveChartScene.make(chart: smallValues, style: style, size: CGSize(width: 450, height: 320))!
        let tickText = NotebookPlotScene.tick(0.006684, span: 2.37 - 0.006684) as NSString
        let tickWidth = tickText.size(withAttributes: [.font: NotebookPlotTypography.tick]).width
        try check(smallValueScene.originalFrame.minX - 8 - tickWidth >= 8,
                  "small numeric tick labels have measured space instead of clipping at the canvas edge")

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let view = NotebookLiveChartCanvasView(frame: window.contentView!.bounds)
        let renderState = NotebookLiveChartRenderState()
        view.renderState = renderState
        view.configureInteraction(); window.contentView = view
        view.update(chart: chart, style: style, running: false)
        try check(view.accessibilityLabel()?.contains("Cross-entropy loss") == true,
                  "native chart remains identified to accessibility clients")
        func paint() {
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
        }
        paint()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        try check(renderState.initialViewport == view.scene?.initialViewport,
                  "axis controls receive the displayed automatic range")
        let originalExport = renderState.png(viewport: nil)!
        let originalBitmap = NSBitmapImageRep(data: originalExport)!
        try check(originalBitmap.pixelsWide == Int(900 * renderState.backingScale) &&
                  originalBitmap.pixelsHigh == Int(420 * renderState.backingScale),
                  "PNG export uses the chart's Retina backing scale")
        let builds = view.sceneBuildCount
        var latest = chart
        for i in 1...20 {
            latest.total_points = UInt64(2400 + i)
            latest.points.append(NotebookChartPoint(x: Double(2399 + i), y: 0.25))
            view.update(chart: latest, style: style, running: true)
        }
        try check(view.displayedChart == chart && view.sceneBuildCount == builds,
                  "high-frequency input is coalesced instead of scheduling every intermediate paint")
        try check(renderState.png(viewport: nil) == originalExport,
                  "export freezes the displayed snapshot while newer points await paint")
        view.update(chart: latest, style: style, running: false); paint()
        try check(view.displayedChart == latest && view.sceneBuildCount == builds + 1,
                  "completion immediately flushes all final samples")
        view.update(chart: latest, style: style, running: false); paint()
        try check(view.sceneBuildCount == builds + 1, "progress-only updates do not rebuild the plot scene")
        let zoom = PlotViewport([1000, 0.15, 2000, 0.5])!
        var reportedViewport: PlotViewport?? = nil
        view.onViewportChanged = { reportedViewport = .some($0) }
        view.onZoom?(zoom); paint()
        try check(view.viewport == zoom && reportedViewport == .some(zoom),
                  "zoom reports its selected range to the shared controls and Reset axes badge")
        let zoomExport = renderState.png(viewport: zoom)!
        try check(zoomExport != renderState.png(viewport: nil) &&
                  NSBitmapImageRep(data: zoomExport)?.pixelsWide == originalBitmap.pixelsWide,
                  "PNG export uses the selected axes and the same canvas geometry")
        try zoomExport.write(to: output.appendingPathComponent("live-chart-zoom-export.png"))
        view.onReset?(); paint()
        try check(view.viewport == view.scene?.initialViewport && reportedViewport == .some(nil),
                  "double-click reset clears the selected range and hides Reset axes")
        view.selectViewport(zoom); paint()
        try check(view.viewport == zoom, "explicit axis fields set the same viewport as mouse zoom")
        view.selectViewport(nil); paint()
        view.setFrameSize(CGSize(width: 450, height: 320)); paint()
        try check(view.imageSize == view.bounds.size && view.scene?.originalFrame == small.originalFrame,
                  "native canvas renders at the actual new size")
        window.orderOut(nil)

        // The SwiftUI wrapper must retain the selected viewport, expose its
        // reset badge, and feed it back to the native canvas after updates.
        let store = LiveChartFixtureStore(chart)
        let hosting = NSHostingView(rootView: LiveChartFixture(store: store))
        let hostWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 450),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        hostWindow.contentView = hosting
        hostWindow.orderFront(nil)
        func settleHost() {
            hosting.layoutSubtreeIfNeeded()
            if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            hosting.layoutSubtreeIfNeeded()
        }
        func canvases(_ node: NSView) -> [NotebookLiveChartCanvasView] {
            (node as? NotebookLiveChartCanvasView).map { [$0] } ?? node.subviews.flatMap(canvases)
        }
        settleHost()
        let mounted = canvases(hosting).first!
        try check(canvases(hosting).count == 1, "live wrapper mounts one native canvas with its shared controls")
        mounted.onZoom?(zoom); settleHost()
        try check(mounted.viewport == zoom,
                  "mouse zoom retains the selected range through a SwiftUI wrapper update")
        if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("live-chart-controls-preview.png"))
        }
        store.chart = latest; settleHost()
        try check(mounted.viewport == zoom,
                  "incoming samples retain the user's viewport in the shared controls")
        mounted.onReset?(); settleHost()
        try check(mounted.viewport == mounted.scene?.initialViewport,
                  "reset restores automatic axes through the live wrapper's state binding")

        func snapshotHost() -> NSBitmapImageRep {
            let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds)!
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            return bitmap
        }
        let plain = snapshotHost(), canvasFrame = mounted.convert(mounted.bounds, to: hosting)
        let sceneBuilds = mounted.sceneBuildCount
        store.shadow = true; settleHost()
        let lifted = snapshotHost()
        let scale = Double(plain.pixelsWide) / hosting.bounds.width
        let left = max(0, Int((canvasFrame.minX - 10) * scale)), right = max(left, Int(canvasFrame.minX * scale) - 1)
        var changedPixels = 0
        for y in 0..<plain.pixelsHigh {
            for x in left..<right where plain.colorAt(x: x, y: y) != lifted.colorAt(x: x, y: y) { changedPixels += 1 }
        }
        try check(changedPixels > 0 && mounted.convert(mounted.bounds, to: hosting) == canvasFrame,
                  "enabling shadow changes pixels outside the chart without changing its geometry")
        try check(mounted.sceneBuildCount == sceneBuilds, "shadow changes do not rebuild the data scene")
        try lifted.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("live-chart-shadow-preview.png"))

        let captioned = NotebookLiveChartView(chart: chart, title: "Training loss",
            caption: "Training cross-entropy · every optimizer step. Held-out data is reserved for validation.",
            xLabel: "Optimizer step", yLabel: "Cross-entropy loss", stroke: "#d97706", cellHeight: 320)
        let captionHost = NSHostingView(rootView: captioned.equatable().frame(width: 350))
        hostWindow.setContentSize(CGSize(width: 350, height: 440))
        hostWindow.contentView = captionHost
        func settleCaption() {
            captionHost.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            captionHost.layoutSubtreeIfNeeded()
        }
        settleCaption()
        let captionedHeight = captionHost.fittingSize.height
        hostWindow.setContentSize(CGSize(width: 350, height: captionedHeight)); settleCaption()
        let captionCanvasHeight = canvases(captionHost).first!.bounds.height
        try check(abs(captionCanvasHeight - 320) < 1 && captionedHeight > 340,
                  "wrapped caption increases card height while preserving the plot canvas")
        let captionBitmap = captionHost.bitmapImageRepForCachingDisplay(in: captionHost.bounds)!
        captionHost.cacheDisplay(in: captionHost.bounds, to: captionBitmap)
        try captionBitmap.representation(using: .png, properties: [:])!
            .write(to: output.appendingPathComponent("live-chart-caption-preview.png"))
        var withoutCaption = captioned
        withoutCaption.caption = ""
        captionHost.rootView = withoutCaption.equatable().frame(width: 350)
        settleCaption()
        try check(abs(canvases(captionHost).first!.bounds.height - captionCanvasHeight) < 1 && captionHost.fittingSize.height < captionedHeight - 20,
                  "caption edits update an equatable live chart without changing canvas space")
        hostWindow.orderOut(nil)
    }

    @MainActor
    private static func paperTextureTests(chart: NotebookLiveChart, style: NotebookLiveChartStyle, output: URL) throws {
        for appearance in [NotebookLiveChartAppearance.graphPaperAmber, .graphPaperBlue] {
            var style = style; style.appearance = appearance
            let size = CGSize(width: 450, height: 320)
            guard let scene = NotebookLiveChartScene.make(chart: chart, style: style, size: size),
                  let paper = scene.paper else { throw TestError.failed("live chart paper asset missing") }
            let hash = SHA256.hash(data: paper.rgba).map { String(format: "%02x", $0) }.joined()
            if appearance == .graphPaperAmber {
                // Obtained from the real plot Figure scene fixture as well as
                // generate-chart-paper.s; this detects a redrawn substitute.
                try check(hash == "59eae799239ed87d595bcea9cafd20c6e66f2181bff7a03af727e369fa1be1cd",
                          "live chart uses plot's original raster paper pixels")
            }
            let unique = Set(stride(from: 0, to: paper.rgba.count, by: 4).map { paper.rgba.subdata(in: $0..<($0 + 4)) })
            try check(unique.count >= 18, "paper retains the source raster grain")
            for scale in [1.0, 2.0] {
                guard let png = scene.png(view: scene.initialViewport, size: size, scale: scale),
                      let image = NSBitmapImageRep(data: png) else { throw TestError.failed("paper PNG missing") }
                // Compare a text/grid-free margin against the actual tile,
                // across tile boundaries and at both backing scales.
                for y in 0..<160 {
                    for x in 0..<12 {
                        let source = (y % paper.height * paper.width + x % paper.width) * 4
                        guard let pixels = image.bitmapData else { throw TestError.failed("paper pixel missing") }
                        let pixel = Int(Double(y) * scale) * image.bytesPerRow + Int(Double(x) * scale) * 4
                        for channel in 0..<4 {
                            try check(pixels[pixel + channel] == paper.rgba[source + channel],
                                      "PNG preserves plot's top-left texture phase and grain at \(Int(scale))x")
                        }
                    }
                }
                try png.write(to: output.appendingPathComponent("live-\(appearance.rawValue)-\(Int(scale))x.png"))
            }
        }
    }

    @MainActor
    private static func trainingBenchmark(worker: String, project: String) async throws {
        try check(CommandLine.arguments.contains("--trust-native"), "benchmark requires explicit test-only native trust")
        func option(_ name: String, default value: Int) -> Int {
            guard let index = CommandLine.arguments.firstIndex(of: name), index + 1 < CommandLine.arguments.count else { return value }
            return Int(CommandLine.arguments[index + 1]) ?? value
        }
        let epochs = option("--epochs", default: 2), testLimit = option("--test-limit", default: 1024)
        try check(epochs > 0 && testLimit > 0, "benchmark dimensions must be positive")
        let model = NotebookModel(workerExecutable: worker)
        let driver = BenchmarkDriver()
        let opened = await withCheckedContinuation { continuation in
            model.open(url: URL(fileURLWithPath: project)) { continuation.resume(returning: $0) }
        }
        try check(opened, model.error ?? "benchmark project open failed")
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1000, height: 820),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "MNIST · live chart renderer benchmark"
        window.contentView = NSHostingView(rootView: BenchmarkBoard(model: model, driver: driver))
        window.orderFront(nil)
        do {
            guard let tab = model.activeTab,
                  let training = tab.cells.first(where: { $0.source.contains("metrics = train_mnist") }) else {
                throw TestError.failed("missing training cell")
            }
            var results: [String: [Double]] = [:]
            let nativeOnly = CommandLine.arguments.contains("--native-only")
            let renderers = nativeOnly ? [Renderer.native] : [Renderer.none, .none, .legacy, .native, .native, .legacy, .none]
            for (index, renderer) in renderers.enumerated() {
                driver.renderer = renderer
                let mode = renderer == .none ? "none" : "board"
                let warmup = !nativeOnly && index == 0
                let runEpochs = warmup ? 1 : epochs
                let source = """
                metrics = train_mnist(dataset, device: "mps", epochs: \(runEpochs), batch_size: 128, train_limit: 60000, test_limit: \(testLimit), visualization: :\(mode))
                seconds = metrics[:seconds]
                accuracy = metrics[:accuracy]
                metrics

                """
                guard let current = model.activeTab, let cell = current.cells.first(where: { $0.id == training.id }) else {
                    throw TestError.failed("training cell lost")
                }
                model.editSource(source, cell: cell, tab: current)
                let ran = await withCheckedContinuation { continuation in
                    model.perform("run_all") { continuation.resume(returning: $0) }
                }
                try check(ran, model.error ?? "training run failed")
                guard let result = model.activeTab?.cells.first(where: { $0.id == training.id }),
                      result.ok, let text = result.locals.first(where: { $0.name == "seconds" })?.value,
                      let seconds = Double(text), seconds > 0 else {
                    throw TestError.failed("missing benchmark duration")
                }
                if !warmup { results[renderer.rawValue, default: []].append(seconds) }
                print("\(warmup ? "warmup" : renderer.rawValue): \(seconds) s, \(Double(469 * runEpochs) / seconds) optimizer steps/s")
                fflush(stdout)
                if renderer == .native, let current = model.activeTab {
                    for (id, style) in [
                        ("loss", NotebookLiveChartStyle(title: "Training loss", xLabel: "Optimizer step",
                            yLabel: "Cross-entropy loss", stroke: "#d97706")),
                        ("accuracy", NotebookLiveChartStyle(title: "Held-out test accuracy", xLabel: "Epoch",
                            yLabel: "Accuracy (%)", stroke: "#059669", yMin: 0, yMax: 100))
                    ] {
                        guard let chart = model.liveChart(id, in: current),
                              let scene = NotebookLiveChartScene.make(chart: chart, style: style, size: CGSize(width: 900, height: 420)),
                              let png = scene.png(view: scene.initialViewport, width: 900, height: 420) else {
                            throw TestError.failed("missing completed \(id) series")
                        }
                        try png.write(to: URL(fileURLWithPath: "build/mnist-live-\(id)-preview.png"))
                    }
                }
            }
            func mean(_ renderer: Renderer) -> Double {
                let values = results[renderer.rawValue]!
                return values.reduce(0, +) / Double(values.count)
            }
            if !nativeOnly {
                print("GUI legacy overhead vs none: \((mean(.legacy) / mean(.none) - 1) * 100)%")
                print("GUI native overhead vs none: \((mean(.native) / mean(.none) - 1) * 100)%")
                print("GUI native speedup vs legacy: \((mean(.legacy) / mean(.native) - 1) * 100)%")
            }
            window.orderOut(nil)
            await withCheckedContinuation { continuation in model.shutdown { continuation.resume() } }
        } catch {
            window.orderOut(nil)
            await withCheckedContinuation { continuation in model.shutdown { continuation.resume() } }
            throw error
        }
    }
}
