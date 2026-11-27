import AppKit
import SwiftUI

private final class PlotFixtureStore: ObservableObject {
    @Published var panels: [NotebookFigurePanel]
    @Published var stale = false
    init(_ panels: [NotebookFigurePanel]) { self.panels = panels }
}
private struct LivePlotFixture: View {
    @ObservedObject var store: PlotFixtureStore
    var body: some View { NotebookFigureView(panels: store.panels, stale: store.stale) }
}

@main
private enum NotebookPlotTests {
    static func near(_ a: Double, _ b: Double) { precondition(abs(a - b) < 1e-8, "\(a) != \(b)") }
    static func main() throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let fixture = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") })
            .map { URL(fileURLWithPath: $0) } ?? Bundle.main.url(forResource: "notebook-plot-view-snapshot", withExtension: "json")
            ?? root.appendingPathComponent("build/notebook-plot-view-snapshot.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        let tabs = json["tabs"] as! [[String: Any]]
        let cells = tabs[0]["cells"] as! [[String: Any]]
        let displays = cells[0]["displays"] as! [[String: Any]]
        let panels = try JSONDecoder().decode([NotebookFigurePanel].self,
            from: JSONSerialization.data(withJSONObject: displays))
        precondition(panels.count == 2)
        var lifted = panels[0]
        precondition(!lifted.shadow)
        lifted.shadow = true
        let roundtrip = try JSONDecoder().decode(NotebookFigurePanel.self, from: JSONEncoder().encode(lifted))
        precondition(roundtrip.shadow && roundtrip.data == panels[0].data && roundtrip.plot_scene == panels[0].plot_scene)
        precondition(roundtrip != panels[0])
        if CommandLine.arguments.contains("--shadow-preview") {
            let preview = NSHostingView(rootView: NotebookFigureView(panels: [lifted], stale: false)
                .padding(28).frame(width: 1000).background(Color(red: 0.93, green: 0.93, blue: 0.90)))
            preview.frame = NSRect(x: 0, y: 0, width: 1000, height: 740)
            let window = NSWindow(contentRect: preview.frame, styleMask: [], backing: .buffered, defer: false)
            window.contentView = preview
            preview.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            if let bitmap = preview.bitmapImageRepForCachingDisplay(in: preview.bounds) {
                preview.cacheDisplay(in: preview.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to:
                    fixture.deletingLastPathComponent().appendingPathComponent("plot-viewer-shadow.png"))
            }
        }
        let panel = panels[0]
        let scene = NotebookPlotScene.decode(panel.plot_scene, width: panel.width, height: panel.height)!
        var legendScene = scene
        legendScene.legend = [PlotLegendEntry(name: "train", color: "#a7513f"), PlotLegendEntry(name: "validation", color: "#245b73")]
        precondition(legendScene.legendLayout(width: 800).rows == 1)
        precondition(legendScene.plotFrame(view: legendScene.initialViewport, size: CGSize(width: 800, height: 540)).height < scene.originalFrame.height)
        precondition(legendScene.png(view: legendScene.initialViewport, width: 800, height: 540) != nil)
        let legendBefore = NSBitmapImageRep(data: legendScene.png(view: legendScene.initialViewport, width: 800, height: 540)!)!
        let legendAfter = NSBitmapImageRep(data: legendScene.png(view: PlotViewport([1, 0, 3, 10])!, width: 800, height: 540)!)!
        let legendY = 540 - Int(legendScene.legendLayout(width: 800).height) + 13
        precondition(legendBefore.colorAt(x: 20, y: legendY) == legendAfter.colorAt(x: 20, y: legendY),
                     "zoom keeps the legend at the same screen position")
        precondition(scene.version == 2 && scene.paper?.width == 80 && scene.paper?.tile != nil && scene.fontSize == 16)
        let view = PlotViewport([1, 0, 3, 10])!
        precondition(scene.initialViewport.values == [0, 0, 4, 16])
        precondition(NotebookPlotScene.decode(panels[1].plot_scene, width: 800, height: 540)!.initialViewport == view)
        let size = CGSize(width: 800, height: 540)
        let frame = scene.plotFrame(view: scene.initialViewport, size: size)
        precondition(frame.origin == scene.originalFrame.origin && frame.width == scene.originalFrame.width)
        precondition(frame.maxY <= scene.originalFrame.maxY, "native font metrics can require more bottom space")
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        let data = scene.dataPoint(middle, view: scene.initialViewport, frame: frame)
        near(data.x, 2); near(data.y, 8)
        let screen = scene.screenPoint(data, view: scene.initialViewport, frame: frame)
        near(screen.x, middle.x); near(screen.y, middle.y)
        let selected = scene.selectedViewport(frame.insetBy(dx: frame.width / 4, dy: frame.height / 4),
            view: scene.initialViewport, size: size)!
        precondition(selected.values == [1, 4, 3, 12])
        precondition(scene.selectedViewport(CGRect(x: 0, y: 0, width: 10, height: 10), view: view, size: size) == nil)
        precondition(scene.selectedViewport(CGRect(x: frame.minX, y: frame.minY, width: 2, height: 10), view: view, size: size) == nil)
        precondition(PlotViewport([1, 0, 1, 10]) == nil && PlotViewport([3, 0, 1, 10]) == nil)
        precondition(PlotViewport([0, 0, .infinity, 1]) == nil && PlotViewport([0, 0, 1]) == nil)
        precondition(PlotViewport([1, 0, 1 + 1e-14, 10]) == nil)
        precondition(PlotViewport([0, 0, 1e-320, 1]) == nil)
        precondition(NotebookPlotScene.tick(0.0012345, span: 1e-7) != NotebookPlotScene.tick(0.0012346, span: 1e-7))
        precondition(NotebookPlotScene.tick(0, span: 1e-320) == "0")
        let clip = CGRect(x: 0, y: 0, width: 100, height: 100)
        let clipped = NotebookPlotScene.clipSegment(CGPoint(x: -10000, y: 50), CGPoint(x: 10000, y: 50), to: clip)!
        near(clipped.0.x, 0); near(clipped.1.x, 100)
        precondition(NotebookPlotScene.clipSegment(CGPoint(x: -100, y: -100), CGPoint(x: -50, y: -50), to: clip) == nil)
        let polygon = NotebookPlotScene.clipPolygon([CGPoint(x: -10000, y: -10000), CGPoint(x: 10000, y: -10000),
            CGPoint(x: 10000, y: 10000), CGPoint(x: -10000, y: 10000)], to: clip)
        precondition(polygon.count == 4 && polygon.allSatisfy { $0.x >= 0 && $0.x <= 100 && $0.y >= 0 && $0.y <= 100 })

        let source = try JSONSerialization.jsonObject(with: Data(panel.plot_scene!.utf8)) as! [String: Any]
        func changed(_ change: (inout [String: Any]) -> Void) -> NotebookPlotScene? {
            var object = source; change(&object)
            return NotebookPlotScene.decode(String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8), width: 800, height: 540)
        }
        for fontSize in [11.0, 24.0] {
            let empty = changed {
                $0["bounds"] = [0, 0, 1, 1]; $0["padding"] = 44
                $0["layers"] = []; $0["decorations"] = []; $0["legend"] = []
                $0["title"] = "baseline cross-entropy"; $0["x_label"] = "Epoch"; $0["y_label"] = "Loss"
                $0["typography"] = ["size": fontSize, "color": "#1f2937"]
            }!
            let chartSize = CGSize(width: 940, height: 420)
            let textHeight = ("Epoch" as NSString).size(withAttributes:
                [.font: NotebookPlotTypography.font(ofSize: fontSize * 1.125)]).height
            for entries in [[], [PlotLegendEntry(name: "train", color: "#a7513f")]] {
                var chart = empty; chart.legend = entries
                let f = chart.plotFrame(view: chart.initialViewport, size: chartSize)
                let labelBottom = f.maxY + fontSize + 24 + textHeight
                precondition(labelBottom <= chartSize.height - chart.legendLayout(width: chartSize.width).height - 12,
                             "axis name needs a bottom inset with or without a legend")
            }
            if fontSize == 11 {
                try empty.png(view: empty.initialViewport, width: 940, height: 420)!.write(to:
                    fixture.deletingLastPathComponent().appendingPathComponent("plot-empty-padding.png"))
            }
        }
        let down = changed { $0["y_down"] = true }!
        near(down.dataPoint(frame.origin, view: down.initialViewport, frame: frame).y, 0)
        near(down.screenPoint(CGPoint(x: 0, y: 16), view: down.initialViewport, frame: frame).y, frame.maxY)
        let equal = changed { $0["aspect_equal"] = true }!
        let equalFrame = equal.plotFrame(view: view, size: size)
        near(equalFrame.width / equalFrame.height, 2.0 / 10)
        precondition(changed { $0["version"] = 99 } == nil)
        let legacy = changed {
            $0["version"] = 1; $0.removeValue(forKey: "paper"); $0.removeValue(forKey: "typography"); $0.removeValue(forKey: "ticks")
        }!
        precondition(legacy.version == 1 && legacy.paper == nil && legacy.fontSize == 11)
        precondition(changed { $0["typography"] = ["size": 0, "color": "#000000"] } == nil)
        precondition(changed { $0["ticks"] = ["x_step": -1] } == nil)
        precondition(changed { $0["paper"] = ["ink": "#cc8653", "spacing": 4, "width": 1000000, "height": 40, "rgba": ""] } == nil)
        precondition(changed { $0["paper"] = ["ink": "#cc8653", "spacing": 4, "width": 40, "height": 40, "rgba": "https://invalid.example/"] } == nil)
        for candidate in [scene, down, equal] {
            for range in [scene.initialViewport, view, PlotViewport([-1, -2, 3, 5])!] {
                let f = candidate.plotFrame(view: range, size: size), lines = candidate.paperGridLines(view: range, frame: f)
                for axis in ["x", "y"] {
                    let ticks = candidate.axisTicks(view: range, frame: f, axis: axis).values
                    let major = lines.filter { $0.axis == axis && $0.level == 10 }
                    precondition(major.map(\.value) == ticks, "major grid and tick values agree")
                    for line in major {
                        let p = candidate.screenPoint(axis == "x" ? CGPoint(x: line.value, y: range.yMin) : CGPoint(x: range.xMin, y: line.value), view: range, frame: f)
                        near(line.position, axis == "x" ? p.x : p.y)
                    }
                }
            }
        }
        let fixed = changed { $0["ticks"] = ["x_step": 1, "y_step": 1] }!
        precondition(fixed.axisTicks(view: view, frame: frame, axis: "x").step == 1)
        let far = PlotViewport([-1e12, -1e12, 1e12, 1e12])!
        precondition(fixed.paperGridLines(view: far, frame: fixed.plotFrame(view: far, size: size)).count < 4096)
        precondition(changed { $0["bounds"] = [0, 0, 0, 0] } == nil)
        precondition(changed { $0["frame"] = [0, 0, 100000, 10] } == nil)
        precondition(changed { $0["layers"] = [["kind": "line", "commands": [[99]]]] } == nil)
        precondition(changed { $0["layers"] = [["kind": "line", "commands": [[2, "#000", 1, 1, [[0]], []]]]] } == nil)
        precondition(changed { $0["layers"] = [["kind": "line", "commands": [[2, "#000", 1, 1, [[0, 0]], [0]]]]] } == nil)
        precondition(NotebookPlotScene.decode(String(repeating: "x", count: 4 * 1024 * 1024 + 1), width: 800, height: 540) == nil)
        precondition(NotebookPlotScene.decode(panel.plot_scene, width: Int.max, height: Int.max) == nil)

        let originalPNG = scene.png(view: scene.initialViewport, width: 800, height: 540)!
        let zoomPNG = scene.png(view: view, width: 800, height: 540)!
        precondition(originalPNG != zoomPNG && zoomPNG.count > 1000)
        let streamFixture = fixture.deletingLastPathComponent().appendingPathComponent("chart-stream-scene.json")
        if FileManager.default.fileExists(atPath: streamFixture.path) {
            let streamJSON = try String(contentsOf: streamFixture, encoding: .utf8)
            let streamPanel = NotebookFigurePanel(plot_scene: streamJSON, mime: "application/vnd.sputnik.plot+json",
                caption: "Async loss", width: 900, height: 420, data: Data())
            precondition(streamPanel.scene?.initialViewport.values == [0, 0, 2999, 10])
            precondition(streamPanel.scene?.title == "Loss \"curve\"")
            precondition(streamPanel.image() != nil, "native stream renders and exports without a source PNG")
            let detail = streamPanel.scene!.png(view: PlotViewport([1000, 2, 2000, 8])!, width: 900, height: 420)!
            precondition(NSBitmapImageRep(data: detail)?.pixelsWide == 900, "stream uses the same zoom/export renderer")
        }
        let bitmap = NSBitmapImageRep(data: zoomPNG)!
        precondition(bitmap.pixelsWide == 800 && bitmap.pixelsHigh == 540)
        // The line starts outside the zoom. Clipping must not paint the margin.
        let pixel = bitmap.colorAt(x: 40, y: 460)!.usingColorSpace(.deviceRGB)!
        let originalPixel = NSBitmapImageRep(data: originalPNG)!.colorAt(x: 40, y: 460)!.usingColorSpace(.deviceRGB)!
        near(pixel.redComponent, originalPixel.redComponent); near(pixel.greenComponent, originalPixel.greenComponent); near(pixel.blueComponent, originalPixel.blueComponent)
        try originalPNG.write(to: fixture.deletingLastPathComponent().appendingPathComponent("plot-native-original.png"))
        try zoomPNG.write(to: fixture.deletingLastPathComponent().appendingPathComponent("plot-native-view.png"))

        // Exercise native mouse coordinate conversion at a non-image view size.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 270),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let canvas = PlotCanvasView(frame: CGRect(x: 0, y: 0, width: 400, height: 270))
        canvas.scene = scene; canvas.imageSize = size; canvas.viewport = scene.initialViewport
        var captured: PlotViewport?, opened = 0, resets = 0
        canvas.onZoom = { captured = $0 }; canvas.onOpen = { opened += 1 }; canvas.onReset = { resets += 1 }
        window.contentView = canvas
        func event(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        let start = CGPoint(x: (frame.minX + frame.width / 4) / 2, y: (frame.minY + frame.height / 4) / 2)
        let end = CGPoint(x: (frame.maxX - frame.width / 4) / 2, y: (frame.maxY - frame.height / 4) / 2)
        canvas.mouseDown(with: event(.leftMouseDown, start))
        canvas.mouseDragged(with: event(.leftMouseDragged, end))
        canvas.mouseUp(with: event(.leftMouseUp, end))
        precondition(captured == selected && opened == 0 && canvas.dragStart == nil)
        canvas.mouseDown(with: event(.leftMouseDown, start, clicks: 2))
        precondition(resets == 1)
        canvas.mouseDown(with: event(.leftMouseDown, start)); canvas.mouseUp(with: event(.leftMouseUp, start))
        RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.05))
        precondition(opened == 1)
        canvas.mouseDown(with: event(.leftMouseDown, start)); canvas.mouseUp(with: event(.leftMouseUp, start))
        canvas.mouseDown(with: event(.leftMouseDown, start, clicks: 2))
        RunLoop.main.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.05))
        precondition(opened == 1 && resets == 2, "double click resets without opening the lightbox")
        window.orderOut(nil)

        // A live scene is a new immutable snapshot, but SwiftUI must retain
        // the user's selected domain at the same panel position.
        let store = PlotFixtureStore(panels)
        let hosting = NSHostingView(rootView: LivePlotFixture(store: store))
        let liveWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                                  styleMask: [.titled], backing: .buffered, defer: false)
        liveWindow.contentView = hosting
        func settle() {
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            hosting.layoutSubtreeIfNeeded()
        }
        func canvases(_ view: NSView) -> [PlotCanvasView] {
            (view as? PlotCanvasView).map { [$0] } ?? view.subviews.flatMap(canvases)
        }
        settle()
        precondition(canvases(hosting).count == 2, "both native canvases are mounted")
        canvases(hosting)[0].onZoom?(view); settle()
        precondition(canvases(hosting)[0].viewport == view)
        store.panels[0].plot_scene = panel.plot_scene!.replacingOccurrences(of: "Viewport regression", with: "Live frame updated")
        settle()
        precondition(canvases(hosting)[0].scene?.title == "Live frame updated" && canvases(hosting)[0].viewport == view,
                     "new live geometry retains the selected range")
        canvases(hosting)[0].onReset?(); settle()
        precondition(canvases(hosting)[0].viewport == scene.initialViewport)

        // Wide figures must keep their source ratio even in narrow grid
        // columns. A minimum canvas height used to stretch the entire scene,
        // including text, before the user had resized the window.
        var wideSource = source
        wideSource["frame"] = [44, 68, 852, 308]
        wideSource["padding"] = 44
        wideSource["legend"] = [["name": "train", "color": "#a7513f"], ["name": "validation", "color": "#245b73"]]
        let widePanel = NotebookFigurePanel(
            plot_scene: String(data: try JSONSerialization.data(withJSONObject: wideSource), encoding: .utf8),
            mime: "application/vnd.sputnik.plot+json", caption: "Wide figure", width: 940, height: 420, data: Data())
        precondition(widePanel.scene != nil)
        store.panels = Array(repeating: widePanel, count: 3)
        for stale in [false, true] {
            store.stale = stale
            for width in [1000.0, 1450.0, 760.0, 1200.0] {
                liveWindow.setContentSize(NSSize(width: width, height: 700)); settle()
                let mounted = canvases(hosting)
                precondition(mounted.count == 3)
                let rightEdge = mounted.map { $0.convert($0.bounds, to: hosting).maxX }.max()!
                precondition(abs(rightEdge - (hosting.bounds.width - 13)) <= 2,
                             "figure must use the available width without an empty column at \(width), stale=\(stale)")
                for canvas in mounted {
                    let expectedHeight = canvas.bounds.width * canvas.imageSize.height / canvas.imageSize.width
                    // AppKit rounds the hosted view's frame to screen points.
                    precondition(abs(canvas.bounds.height - expectedHeight) <= 1,
                                 "figure must scale uniformly at width \(width), stale=\(stale): \(canvas.bounds.size)")
                }
            }
        }
        liveWindow.orderOut(nil)
        print("notebook_macos_plot_tests: ok")

        if CommandLine.arguments.contains("--interactive") || Bundle.main.bundleIdentifier == "org.sputniklang.plot-preview-test" {
            NSApp.setActivationPolicy(.regular)
            let fixtureWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            fixtureWindow.title = "Plot View · UI test"; fixtureWindow.isReleasedWhenClosed = false
            fixtureWindow.contentView = NSHostingView(rootView: ScrollView {
                NotebookFigureView(panels: panels, stale: false).padding(24)
            })
            fixtureWindow.center(); fixtureWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true); NSApp.run()
        }
    }
}
