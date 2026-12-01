import AppKit
import SwiftUI

private struct P1Failure: Error { let message: String }
private func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw P1Failure(message: message) }
}
@main private enum P1Tests {
    @MainActor static func main() async {
        NSApplication.shared.setActivationPolicy(.accessory)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sputnik-p1-\(UUID())")
        var active: NotebookModel?
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for isolated in [false, true] {
                let path = root.appendingPathComponent(isolated ? "worker.sputnikbook" : "local.sputnikbook")
                try FileManager.default.copyItem(at: URL(fileURLWithPath: "tools/notebook-macos/Samples/Workstation.sputnikbook"), to: path)
                let model = NotebookModel(workerExecutable: isolated ? option("--worker") : nil); active = model
                try await run(model, project: path, isolated: isolated)
                if !isolated { try await presetUITests(model); try await previews(model); try await legendPreviews(model) }
                await shutdown(model); active = nil
            }
            try pureTests()
            print("notebook macOS P1 tests passed")
        } catch {
            if let active { await shutdown(active) }
            fputs("notebook macOS P1 tests failed: \(error)\n", stderr); exit(1)
        }
    }
    private static func option(_ key: String) -> String? { CommandLine.arguments.firstIndex(of: key).flatMap { CommandLine.arguments.indices.contains($0 + 1) ? CommandLine.arguments[$0 + 1] : nil } }
    @MainActor private static func run(_ model: NotebookModel, project: URL, isolated: Bool) async throws {
        let original = try Data(contentsOf: project.appendingPathComponent("project.json"))
        let opened = await withCheckedContinuation { c in model.open(url: project) { c.resume(returning: $0) } }
        try check(opened, model.error ?? "open sample")
        try check(model.snapshot?.tabs.first?.cells.first?.ok == false, "opening is inert")
        let ran = await perform(model, "run_all")
        try check(ran, model.error ?? "run sample")
        var board = model.snapshot!.boards!.first!
        let tab = model.controller(for: board)!
        try check(tab.cells[0].ok && tab.cells[0].result.hasPrefix("0.862"), "metric source evaluates")
        try check(tab.cells[0].output.map(\.text).joined().contains("Experiment finished"), "committed logs remain available")
        let artifacts = NotebookArtifact.capture(NotebookTableSnapshot.decode(tab.cells[1].result_format?.table_json ?? ""), project: project.path)
        try check(artifacts.count == 1 && artifacts[0].url.lastPathComponent == "report.txt" && artifacts[0].belongsToProject(project.path), "artifact records retain source files and classify paths across macOS symlink aliases")
        let preview = try NotebookFilePreview.read(artifacts[0].url)
        try check(preview.text.contains("Sputnik experiment report"), "artifact bounded text preview")
        try check(try Data(contentsOf: project.appendingPathComponent("project.json")) == original, "Run does not save a document")
        let presets = board.allComponents.first { $0.kind == "parameter_presets" }!
        let selected = presets.settings.presets![1]
        try check(NotebookPresetEditing.validate(selected, inputs: model.snapshot!.inputs!, selected: presets.settings.preset_inputs) == nil, "preset validates exact scalar types")
        let applied = await withCheckedContinuation { c in model.setProjectInputs(selected.values) { c.resume(returning: $0) } }
        try check(applied && model.snapshot?.inputs?.first(where: { $0.id == "large" })?.editingText == "9223372036854775807", "preset Apply preserves exact Int64")
        var renamed = presets; var settings = renamed.settings
        settings.presets![1].title = "Fast renamed"; renamed.p1 = settings
        let saved = await withCheckedContinuation { c in model.saveComponent(renamed, board: board) { c.resume(returning: $0) } }
        try check(saved, model.error ?? "save preset")
        board = model.snapshot!.boards!.first!
        var styledChart = board.allComponents.first { $0.kind == "live_chart" }!
        styledChart.shadow = true
        styledChart.x_step = 0.5; styledChart.y_step = 0.05
        var chartSettings = styledChart.settings; chartSettings.chart_style = "graph_paper_amber"; styledChart.p1 = chartSettings
        let styleSaved = await withCheckedContinuation { c in model.saveComponent(styledChart, board: board) { c.resume(returning: $0) } }
        try check(styleSaved, model.error ?? "save live chart appearance")
        board = model.snapshot!.boards!.first!
        let data = try Data(contentsOf: project.appendingPathComponent("project.json"))
        let before = try JSONSerialization.jsonObject(with: original) as! [String: Any], after = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        try check(before["inputs"] as! NSArray == after["inputs"] as! NSArray, "preset save leaves saved defaults unchanged")
        let action = board.allComponents.first { $0.kind == "action" }!
        for expected in ["[25, 1]", "[25, 2]"] {
            let success = await perform(model, "action_run", board: board, component: action)
            try check(success, model.error ?? "action execution")
            let result = model.snapshot?.periodic_results?.first { $0.id == board.id + ":" + action.id }
            try check(!model.actionIsStale(board: board, component: action), "committed action retains its frozen argument provenance")
            try check(result?.ok == true && result?.result == expected, "action freezes accepted arguments and preserves its own runtime: \(result?.error ?? result?.result ?? "missing")")
        }
        try check(model.snapshot?.tabs.first?.cells[0].ok == true, "action runtime does not replace the sheet result")
        let changedArguments = await withCheckedContinuation { c in model.setProjectInputs(["gain": "3.0"]) { c.resume(returning: $0) } }
        try check(changedArguments && model.actionIsStale(board: board, component: action), "changing accepted action arguments marks its previous result stale")
        if isolated {
            var slow = action; slow.function = "slow"; var settings = slow.settings; settings.arguments = []; slow.p1 = settings
            let savedSlow = await withCheckedContinuation { c in model.saveComponent(slow, board: board) { c.resume(returning: $0) } }
            try check(savedSlow, "save slow action")
            var stopped: Bool?
            model.perform("action_run", tab: model.controller(for: board), text: board.id, commandCellID: slow.id) { stopped = $0 }
            let deadline = Date().addingTimeInterval(5)
            while !model.canStop && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
            try check(model.canStop && model.executingTargetID == board.id + ":" + action.id, "execution controls address only the running action")
            model.stopExecution()
            while stopped == nil && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
            let result = model.snapshot?.periodic_results?.first { $0.id == board.id + ":" + action.id }
            try check(stopped != nil && result?.ok == false && result?.error.contains("Cancelled") == true, "action Stop completes and retains a cancellation diagnostic")
            let restored = await withCheckedContinuation { c in model.saveComponent(action, board: board) { c.resume(returning: $0) } }
            try check(restored, "restore action")
        }
        let reopened = await withCheckedContinuation { c in model.open(url: project) { c.resume(returning: $0) } }
        try check(reopened && model.snapshot?.boards?.first?.allComponents.first(where: { $0.kind == "parameter_presets" })?.settings.presets?[1].title == "Fast renamed", "presets survive reopen")
        try check(model.snapshot?.boards?.first?.allComponents.first(where: { $0.id == styledChart.id })?.settings.chart_style == "graph_paper_amber", "chart appearance survives native save and reopen")
        try check(model.snapshot?.boards?.first?.allComponents.first(where: { $0.id == styledChart.id })?.shadow == true, "live chart shadow survives native save and reopen")
        let savedChart = model.snapshot?.boards?.first?.allComponents.first { $0.id == styledChart.id }
        try check(savedChart?.x_step == 0.5 && savedChart?.y_step == 0.05, "tick spacing survives native save and reopen")
        try check(model.snapshot?.inputs?.first(where: { $0.id == "gain" })?.editingText == "1.0", "reopen restores defaults")
        let rerun = await perform(model, "run_all"); try check(rerun, "rerun preview")
    }
    private static func pureTests() throws {
        try check(NotebookMetricValue.make("0.92", settings: .init(precision: 1, percentage: true)).text.contains("92"), "percentage metric")
        try check(NotebookMetricValue.make("9223372036854775807", settings: .init()).text == "9223372036854775807", "metric preserves an integer's exact spelling")
        try check(NotebookMetricValue.make("nan", settings: .init()).number == nil, "non-finite metric rejected")
        try check(NotebookFilePreview.csvShape("a,b\r\n\"x\ny\",\"q\"\"r\"\r\n").rows == 2, "CSV preview handles quotes, escaped quotes, embedded newline and CRLF")
        let logs = NotebookLogEntry.capture([NotebookOutput(stream: "stdout", text: "One"), NotebookOutput(stream: "stdout", text: "\n"), NotebookOutput(stream: "stderr", text: "Two")])
        try check(logs.count == 2 && logs[0].text == "One\n" && logs[1].stream == "stderr", "log fragments combine without reordering streams")
        let input = NotebookProjectInput(id: "i", title: "Integer", type: "integer", value_json: "1", minimum: 0, maximum: 2)
        try check(NotebookPresetEditing.validate(.init(id: "p", title: "P", values: ["i": "3"]), inputs: [input], selected: nil) != nil, "incompatible preset rejected before publication")
        let series = [NotebookChartSeriesSnapshot(settings: .init(id: "a", title: "A", stroke: "#86505f"), chart: .init(id: "a", points: [.init(x: 1, y: 2), .init(x: 2, y: 4)], total_points: 2, replace_chart: true)),
                      NotebookChartSeriesSnapshot(settings: .init(id: "b", title: "B", stroke: "#87512c"), chart: .init(id: "b", points: [.init(x: 1, y: 8)], total_points: 1, replace_chart: true))]
        let scene = NotebookMultiSeriesScene.make(series, style: .init(title: "Series", xLabel: "X", yLabel: "Y", stroke: "#86505f"), size: CGSize(width: 640, height: 340))
        try check(scene?.layers.count == 2 && scene?.bounds[3] == 8, "multi-series uses one domain and separate layers")
        let authored = NotebookLiveChartStyle(title: "Series", xLabel: "X", yLabel: "Y", stroke: "#86505f", yMin: 0, yMax: 100, xMin: 0, xMax: 15)
        let partial = PlotAxisLimits(fields: ["0", "", "15", "100"])!
        let partialScene = NotebookMultiSeriesScene.make(series, style: authored.applying(partial), size: CGSize(width: 640, height: 340))!
        try check(partialScene.bounds == [0, 2, 15, 100], "multi-series automatic minimum includes every visible series")
        let filteredScene = NotebookMultiSeriesScene.make([series[1]], style: authored.applying(partial), size: CGSize(width: 640, height: 340))!
        try check(filteredScene.bounds == [0, 8, 15, 100], "automatic limits follow legend visibility while explicit limits stay fixed")
        let render = NotebookMultiSeriesRenderState()
        render.capture(series, style: .init(title: "Series", xLabel: "X", yLabel: "Y", stroke: "#86505f"), size: CGSize(width: 640, height: 340), scene: scene)
        guard let png = render.png(viewport: nil), let bitmap = NSBitmapImageRep(data: png) else { throw P1Failure(message: "multi-series PNG export failed") }
        try check(bitmap.pixelsWide == 1280 && bitmap.pixelsHigh > 680, "PNG export preserves canvas size and includes a series legend")
        if let output = option("--output") { try png.write(to: URL(fileURLWithPath: output).appendingPathComponent("multi-series-export.png")) }
        try legendTests()
    }

    private static func classSeries() -> [NotebookChartSeriesSnapshot] {
        let names = ["0 самолёт", "1 автомобиль", "2 птица", "3 кот", "4 олень", "5 собака", "6 лягушка", "7 лошадь", "8 корабль", "9 грузовик", "10 фон"]
        let colors = ["#245b73", "#a7513f", "#46745b", "#9e7540", "#7656a3", "#cc6f91", "#168b93", "#b9a126", "#5b67b1", "#dd8230", "#444c56"]
        return names.enumerated().map { index, name in
            .init(settings: .init(id: "class-\(index)", title: name, stroke: colors[index]),
                  chart: .init(id: "class-\(index)", points: [.init(x: 1, y: Double(index * 6 + 10)), .init(x: 2, y: Double(index * 6 + 20))], total_points: 2, replace_chart: true))
        }
    }
    private static func legendTests() throws {
        let series = classSeries(), style = NotebookLiveChartStyle(title: "Validation precision", xLabel: "Epoch", yLabel: "Precision / %", stroke: "#245b73", yMin: 0, yMax: 100)
        let narrow = NotebookChartLegendLayout.measure(series, width: 252)
        let wide = NotebookChartLegendLayout.measure(series, width: 612)
        try check(narrow.frames.count == 11 && narrow.size.height > wide.size.height, "eleven legend entries wrap as chart width shrinks")
        for width: CGFloat in [180, 252, 612] {
            let layout = NotebookChartLegendLayout.measure(series, width: width)
            try check(layout.frames.allSatisfy { $0.minX >= 0 && $0.maxX <= width && $0.minY >= 0 && $0.maxY <= layout.size.height }, "every legend label stays inside its responsive layout")
            for i in layout.frames.indices {
                for j in layout.frames.indices where i != j {
                    try check(!layout.frames[i].intersects(layout.frames[j]), "legend entries do not overlap")
                }
            }
        }
        var long = series[0]
        long = .init(settings: .init(id: "long", title: "Very long class label that must remain fully visible in a narrow exported chart", stroke: "#245b73"), chart: long.chart)
        let wrapped = NotebookChartLegendLayout.measure([long], width: 140)
        try check(wrapped.frames[0].height > 24 && wrapped.frames[0].width <= 140, "long legend titles wrap vertically without truncation")
        try check(NotebookChartLegendLayout(sizes: [], width: 0).size.height == 0, "empty legends have no rows")
        let render = NotebookMultiSeriesRenderState(), size = CGSize(width: 280, height: 300)
        let exportScene = NotebookMultiSeriesScene.make(series, style: style, size: size)!
        let insets = NotebookChartLegendInsets.make(scene: exportScene, viewport: nil, size: size)
        let plotFrame = exportScene.plotFrame(view: exportScene.initialViewport, size: size)
        try check(insets.leading == plotFrame.minX && insets.trailing == size.width - plotFrame.maxX && insets.bottom == exportScene.padding,
                  "legend uses the plot frame's horizontal margins and the paper's bottom inset")
        let exportLegend = NotebookChartLegendLayout.measure(series, width: plotFrame.width)
        render.capture(series, style: style, size: size, scene: exportScene)
        guard let full = render.png(viewport: nil), let bitmap = NSBitmapImageRep(data: full) else { throw P1Failure(message: "eleven-series PNG export failed") }
        try check(bitmap.pixelsWide == 560 && bitmap.pixelsHigh == Int((size.height + insets.top + exportLegend.size.height + insets.bottom) * 2), "PNG reserves the legend with the same margins as the plot")
        let selected = [series[10]]
        guard let filtered = render.png(viewport: PlotViewport([0, 0, 3, 100]), series: selected), let selectedBitmap = NSBitmapImageRep(data: filtered) else { throw P1Failure(message: "filtered PNG export failed") }
        let selectedLegend = NotebookChartLegendLayout.measure(selected, width: plotFrame.width)
        try check(selectedBitmap.pixelsHigh == Int((size.height + insets.top + selectedLegend.size.height + insets.bottom) * 2), "export uses the current visibility selection before a redraw capture")
        try check(render.png(viewport: nil, series: []) == nil, "hiding every series cannot export an old captured chart")
        // Unique magenta identifies a hidden curve and its marker/text in the
        // actual output pixels, not only in the layout's metadata.
        let hidden = NotebookChartSeriesSnapshot(settings: .init(id: "hidden", title: "Hidden magenta", stroke: "#ff00cc"), chart: series[0].chart)
        render.capture([hidden] + selected, style: style, size: size, scene: nil)
        guard let bytes = render.png(viewport: nil, series: selected), let pixels = NSBitmapImageRep(data: bytes) else { throw P1Failure(message: "selection export pixels missing") }
        var magenta = 0, legendInk = 0
        for y in 0..<pixels.pixelsHigh {
            for x in 0..<pixels.pixelsWide {
                guard let color = pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.redComponent > 0.9 && color.greenComponent < 0.1 && color.blueComponent > 0.7 && color.blueComponent < 0.9 { magenta += 1 }
                if y > Int(size.height * 2) && color.redComponent < 0.6 && color.greenComponent < 0.6 && color.blueComponent < 0.6 { legendInk += 1 }
            }
        }
        try check(magenta == 0 && legendInk > 10, "saved pixels include the visible legend and exclude disabled series from both chart and legend")
        for appearance in [NotebookLiveChartAppearance.graphPaperAmber, .graphPaperBlue] {
            var paperStyle = style; paperStyle.appearance = appearance
            let paperSize = CGSize(width: 640, height: 344)
            guard let scene = NotebookMultiSeriesScene.make(series, style: paperStyle, size: paperSize) else { throw P1Failure(message: "graph paper scene missing") }
            let grid = scene.paperGridLines(view: scene.initialViewport, frame: scene.plotFrame(view: scene.initialViewport, size: paperSize))
            try check(scene.version == 2 && scene.paper?.tile != nil && scene.paper?.spacing == 8 && scene.typography?.size == 11, "live graph paper uses plot's versioned paper and typography")
            try check(Set(grid.map(\.level)) == [1, 5, 10], "graph paper includes minor, half-step and major data-space grid lines")
            render.capture(series, style: paperStyle, size: paperSize, scene: scene)
            guard let png = render.png(viewport: nil, series: selected), let image = NSBitmapImageRep(data: png),
                  let background = image.colorAt(x: 0, y: image.pixelsHigh - 1)?.usingColorSpace(.deviceRGB),
                  let expected = PlotCommand.color(appearance.background)?.usingColorSpace(.deviceRGB) else { throw P1Failure(message: "graph paper export missing") }
            try check(abs(background.redComponent - expected.redComponent) < 0.03 && abs(background.blueComponent - expected.blueComponent) < 0.03, "exported legend retains the selected paper background")
            if let output = option("--output") { try png.write(to: URL(fileURLWithPath: output).appendingPathComponent("legend-\(appearance.rawValue).png")) }
        }
        if let output = option("--output") {
            try full.write(to: URL(fileURLWithPath: output).appendingPathComponent("legend-11-export.png"))
            try filtered.write(to: URL(fileURLWithPath: output).appendingPathComponent("legend-filtered-export.png"))
        }
    }

    @MainActor private static func legendPreviews(_ model: NotebookModel) async throws {
        guard var state = model.snapshot else { throw P1Failure(message: "legend preview model missing") }
        let series = classSeries()
        state.tabs[0].cells[0].charts = series.map(\.chart)
        model.snapshot = state
        var component = NotebookBoardComponent(id: "legend-preview", kind: "live_chart", title: "Validation precision · 11 классов", x_label: "Epoch", y_label: "Precision / %", y_min: 0, y_max: 100, p1: .init(series: series.map(\.settings), chart_style: "graph_paper_amber"))
        component.shadow = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 640), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }; window.makeKeyAndOrderFront(nil)
        func canvases(_ view: NSView) -> [NotebookMultiSeriesCanvasView] {
            (view as? NotebookMultiSeriesCanvasView).map { [$0] } ?? view.subviews.flatMap(canvases)
        }
        for stale in [false, true] {
            let original = state.tabs[0]
            let tab = NotebookTab(id: original.id, kind: original.kind, title: original.title, modified: original.modified,
                environment_stale: stale, auto_import: original.auto_import, status: original.status,
                environment_error: original.environment_error, environment_output: original.environment_output,
                selected_cell: original.selected_cell, cells: original.cells)
            var heights: [CGFloat] = []
            for width: CGFloat in [680, 340] {
                window.setContentSize(CGSize(width: width, height: 720))
                let host = NSHostingView(rootView: NotebookBoardRowLayout(height: 440) {
                    NotebookMultiSeriesView(model: model, component: component, tab: tab, height: 404, sourceCell: tab.cells[0])
                        .padding(18).layoutValue(key: BoardGrowsForChartContent.self, value: true)
                }.padding(20).frame(width: width).background(.white).environment(\.colorScheme, .light))
                window.contentView = host
                try await Task.sleep(nanoseconds: 150_000_000); host.layoutSubtreeIfNeeded()
                let height = host.fittingSize.height; heights.append(height)
                window.setContentSize(CGSize(width: width, height: height)); host.layoutSubtreeIfNeeded()
                try check(abs((canvases(host).first?.bounds.height ?? 0) - 344) < 1, "legend wrapping and stale diagnostics keep the plot canvas height unchanged")
                guard let canvas = canvases(host).first else { throw P1Failure(message: "legend chart canvas missing") }
                let canvasRect = canvas.convert(canvas.bounds, to: host)
                let canvasTop = host.isFlipped ? canvasRect.minY : host.bounds.height - canvasRect.maxY
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw P1Failure(message: "legend preview pixels missing") }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let scaleX = Double(bitmap.pixelsWide) / host.bounds.width, scaleY = Double(bitmap.pixelsHigh) / host.bounds.height
                let paper = bitmap.colorAt(x: Int((canvasRect.minX + 6) * scaleX),
                    y: Int((canvasTop + 344 + 14) * scaleY))?.usingColorSpace(.deviceRGB)
                try check((paper?.blueComponent ?? 1) < 0.94, "interactive legend sits on the chart's amber paper, inside its shadow and clipping")
                try snapshot(host, name: "legend-ui-\(Int(width))\(stale ? "-stale" : "").png")
                if !stale {
                    let selected = PlotViewport([0, 0, 1.5, 100])!
                    canvas.onZoom?(selected)
                    try await Task.sleep(nanoseconds: 50_000_000); host.layoutSubtreeIfNeeded()
                    let insets = NotebookChartLegendInsets.make(scene: canvas.scene, viewport: canvas.viewport, size: canvas.bounds.size)
                    let layout = NotebookChartLegendLayout.measure(series, width: canvas.bounds.width - insets.leading - insets.trailing)
                    for enabled in [false, true] {
                        for index in series.indices {
                            let frame = layout.frames[index]
                            try click(host, window: window, x: canvasRect.minX + insets.leading + frame.midX,
                                      fromTop: canvasTop + 344 + insets.top + frame.midY)
                            try await Task.sleep(nanoseconds: 30_000_000); host.layoutSubtreeIfNeeded()
                        }
                        let correct = enabled ? canvases(host).first?.displayed.count == 11 : canvases(host).isEmpty
                        if !correct { try snapshot(host, name: "legend-toggle-failure-\(Int(width))-\(enabled).png") }
                        try check(correct, "legend buttons at width \(width), enabled=\(enabled), remaining=" +
                                  (canvases(host).first?.displayed.map { $0.settings.id }.joined(separator: ",") ?? "none"))
                    }
                    try check(canvases(host).first?.viewport == selected, "legend toggles preserve the selected axes")
                }
            }
            try check(heights[1] > heights[0], "a narrow legend grows the board row instead of shrinking the plot")
        }
    }
    @MainActor private static func presetUITests(_ model: NotebookModel) async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 360), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let host = NSHostingView(rootView: P1PresetHarness(model: model))
        window.contentView = host; window.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 100_000_000); host.layoutSubtreeIfNeeded()
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        guard let field = fields(host).first(where: { $0.placeholderString == "Preset name" }) else { throw P1Failure(message: "native preset name field missing") }
        field.selectText(nil)
        guard let editor = field.currentEditor() as? NSTextView else { throw P1Failure(message: "preset field editor missing") }
        editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count)); editor.insertText("UI trial", replacementRange: editor.selectedRange()); window.makeFirstResponder(nil)
        try await Task.sleep(nanoseconds: 30_000_000)
        let rect = field.convert(field.bounds, to: host)
        try click(host, window: window, x: host.bounds.width - 80, fromTop: host.isFlipped ? rect.midY : host.bounds.height - rect.midY)
        var deadline = Date().addingTimeInterval(5)
        while Date() < deadline && model.snapshot?.boards?.first?.allComponents.first(where: { $0.kind == "parameter_presets" })?.settings.presets?.contains(where: { $0.title == "UI trial" }) != true { try await Task.sleep(nanoseconds: 20_000_000) }
        try check(model.snapshot?.boards?.first?.allComponents.first(where: { $0.kind == "parameter_presets" })?.settings.presets?.contains(where: { $0.title == "UI trial" }) == true, "native Capture current saves a named set")
        let changed = await withCheckedContinuation { c in model.setProjectInputs(["gain":"3.0"]) { c.resume(returning: $0) } }
        try check(changed, "change input after capture")
        try await Task.sleep(nanoseconds: 70_000_000); host.layoutSubtreeIfNeeded()
        guard let current = fields(host).first(where: { $0.placeholderString == "Preset name" }) else { throw P1Failure(message: "preset field disappeared") }
        let currentRect = current.convert(current.bounds, to: host)
        let top = host.isFlipped ? currentRect.minY : host.bounds.height - currentRect.maxY
        try snapshot(host, name: "preset-ui.png")
        try click(host, window: window, x: 70, fromTop: top - 21)
        deadline = Date().addingTimeInterval(5)
        while Date() < deadline && model.snapshot?.inputs?.first(where: { $0.id == "gain" })?.editingText != "1.0" { try await Task.sleep(nanoseconds: 20_000_000) }
        try check(model.snapshot?.inputs?.first(where: { $0.id == "gain" })?.editingText == "1.0", "native Apply preset restores the captured parameter batch")
    }
    @MainActor private static func click(_ view: NSView, window: NSWindow, x: Double, fromTop: Double) throws {
        let point = view.convert(NSPoint(x: x, y: view.isFlipped ? fromTop : view.bounds.height - fromTop), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { throw P1Failure(message: "mouse event missing") }
            window.sendEvent(event)
        }
    }
    @MainActor private static func previews(_ model: NotebookModel) async throws {
        guard let board = model.snapshot?.boards?.first else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 900), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }; window.makeKeyAndOrderFront(nil)
        for scheme in [ColorScheme.light, .dark] {
            let host = NSHostingView(rootView: NotebookBoardView(model: model, board: board, onDesign: {}).environment(\.colorScheme, scheme))
            window.contentView = host; try await Task.sleep(nanoseconds: 150_000_000); host.layoutSubtreeIfNeeded()
            try snapshot(host, name: scheme == .light ? "runtime-light.png" : "runtime-dark.png")
            window.setContentSize(NSSize(width: 1120, height: 740))
            let designer = NSHostingView(rootView: NotebookBoardEditor(model: model, board: board, document: model.documentIdentity).environment(\.colorScheme, scheme))
            window.contentView = designer; try await Task.sleep(nanoseconds: 150_000_000); designer.layoutSubtreeIfNeeded()
            try snapshot(designer, name: scheme == .light ? "designer-light.png" : "designer-dark.png")
            model.boardEditorOpen = false; window.setContentSize(NSSize(width: 1120, height: 900))
            var details = board; details.components = board.components.filter { ["files", "details"].contains($0.row ?? "") }; details.rows = board.rows?.filter { ["files", "details"].contains($0.id) }
            let lower = NSHostingView(rootView: NotebookBoardView(model: model, board: details, onDesign: {}).environment(\.colorScheme, scheme))
            window.contentView = lower; try await Task.sleep(nanoseconds: 100_000_000); lower.layoutSubtreeIfNeeded()
            try snapshot(lower, name: scheme == .light ? "files-logs-light.png" : "files-logs-dark.png")
        }
    }
    @MainActor private static func snapshot(_ view: NSView, name: String) throws {
        guard let output = option("--output"), let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let root = URL(fileURLWithPath: output); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try bitmap.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent(name))
    }
    @MainActor private static func perform(_ model: NotebookModel, _ action: String, board: NotebookBoard? = nil, component: NotebookBoardComponent? = nil) async -> Bool {
        await withCheckedContinuation { c in model.perform(action, tab: board.flatMap { model.controller(for: $0) }, text: board?.id ?? "", commandCellID: component?.id) { c.resume(returning: $0) } }
    }
    @MainActor private static func shutdown(_ model: NotebookModel) async { await withCheckedContinuation { c in model.shutdown { c.resume() } } }
}

private struct P1PresetHarness: View {
    @ObservedObject var model: NotebookModel
    var body: some View {
        if let board = model.snapshot?.boards?.first, let component = board.allComponents.first(where: { $0.kind == "parameter_presets" }) {
            NotebookPresetView(model: model, board: board, component: component).padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(NotebookPalette.ink).background(NotebookPalette.canvas).environment(\.colorScheme, .light)
        }
    }
}
