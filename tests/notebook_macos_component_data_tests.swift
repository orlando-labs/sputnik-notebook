import AppKit
import SwiftUI

private struct ComponentDataFailure: Error { let message: String }
@main private enum ComponentDataTests {
    static func check(_ ok: @autoclosure () -> Bool, _ message: String) throws { if !ok() { throw ComponentDataFailure(message: message) } }
    static func option(_ key: String) -> String? { CommandLine.arguments.firstIndex(of: key).flatMap { CommandLine.arguments.indices.contains($0 + 1) ? CommandLine.arguments[$0 + 1] : nil } }
    @MainActor static func action(_ model: NotebookModel, _ name: String) async -> Bool { await withCheckedContinuation { c in model.perform(name) { c.resume(returning: $0) } } }
    static func viewportTests() throws {
        try check(NotebookAnnotationNumberField.parse("0.125") == 0.125 && NotebookAnnotationNumberField.parse("0,125") == 0.125, "audio and attribute number inputs retain decimal precision")
        try check(NotebookAnnotationNumberField.parse("12", integersOnly: true) == 12 && NotebookAnnotationNumberField.parse("0", integersOnly: true) == 0, "image coordinate inputs accept whole pixels")
        try check(NotebookAnnotationNumberField.parse("0.125", integersOnly: true) == nil && NotebookAnnotationNumberField.parse("0,125", integersOnly: true) == nil, "image coordinate inputs reject fractions with either decimal separator")
        try check(NotebookAnnotationNumberField.parse("1.00000000000000001", integersOnly: true) == nil, "fractional input cannot become valid through floating-point rounding")
        try check(NotebookAnnotationNumberField.parse("1.5oops") == nil && NotebookAnnotationNumberField.parse("NaN") == nil && NotebookAnnotationNumberField.parse("1e309") == nil, "coordinate parsing rejects partial and non-finite values")
        let size = CGSize(width: 600, height: 400), width = 1200, height = 800
        let fit = NotebookImageAnnotationViewport()
        let zoom = fit.zoomed(to: 4, size: size, width: width, height: height)
        let pan = zoom.panned(CGSize(width: 120, height: -80), size: size, width: width, height: height)
        let rect = pan.imageRect(size, width: width, height: height)
        let source = NotebookImageAnnotationViewport.sourcePoint(CGPoint(x: 300, y: 200), rect: rect, width: width, height: height)
        try check(abs(source.x - 540) < 1e-9 && abs(source.y - 440) < 1e-9, "zoom/pan maps drawn coordinates back to original pixels")
        let edge = pan.panned(CGSize(width: 1e6, height: -1e6), size: size, width: width, height: height).imageRect(size, width: width, height: height)
        try check(edge.minX == 0 && edge.maxY == size.height, "pan stays inside image edges")
        let actual = fit.actualSize(size, width: width, height: height).imageRect(size, width: width, height: height)
        try check(actual.width == Double(width) && actual.height == Double(height), "100% shows original source pixels")
        let shape = NotebookImageAnnotations.Shape(id: "focus", kind: "rect", label: "", x: 800, y: 400, width: 100, height: 80)
        let focused = fit.focusing(shape, size: size, width: width, height: height).imageRect(size, width: width, height: height)
        let middle = NotebookImageAnnotationViewport.sourcePoint(CGPoint(x: 300, y: 200), rect: focused, width: width, height: height)
        try check(abs(middle.x - 850) < 1e-9 && abs(middle.y - 440) < 1e-9, "zoom to selection centers its source coordinates")
        let small = fit.actualSize(size, width: 2, height: 2).imageRect(size, width: 2, height: 2)
        try check(small.width == 2 && small.height == 2, "100% also works for tiny images")
        try pixelSnappingTests()
        typealias Shape = NotebookImageAnnotations.Shape
        let points: [Shape.Vertex] = [.init(x: 0, y: 0), .init(x: 1200, y: 0), .init(x: 1200, y: 800), .init(x: 600, y: 400), .init(x: 0, y: 800)]
        let polygon = Shape.polygon(label: "segment", points: points, width: width, height: height)!
        try check(polygon.x == 0 && polygon.y == 0 && polygon.width == 1200 && polygon.height == 800 && polygon.points == points, "concave segmentation retains boundary vertices and its bounds")
        try check(Shape.polygonError(points.reversed(), width: width, height: height) == nil, "both polygon winding orders work")
        for invalid: [Shape.Vertex] in [[], Array(points.prefix(2)), points + [points[0]], Array(repeating: points[0], count: 513), [.init(x: 0, y: 0), .init(x: 1, y: 1), .init(x: 2, y: 2)], [.init(x: 0, y: 0), .init(x: 1200, y: 800), .init(x: 1200, y: 0), .init(x: 0, y: 400)], [.init(x: 0, y: 0), .init(x: 1200, y: 0), .init(x: 600, y: 0), .init(x: 600, y: 800)], [.init(x: 0, y: 0), .init(x: 1201, y: 0), .init(x: 0, y: 800)], [.init(x: 0, y: 0), .init(x: 1.5, y: 0), .init(x: 0, y: 800)]] {
            try check(Shape.polygonError(invalid, width: width, height: height) != nil, "invalid segmentation geometry rejected")
        }
        let decodedPolygon = try JSONDecoder().decode(Shape.self, from: JSONEncoder().encode(polygon))
        try check(decodedPolygon == polygon, "polygon JSON roundtrip preserves vertices")
        let editable = Shape.polygon(label: "object", points: [.init(x: 4, y: 4), .init(x: 28, y: 4), .init(x: 28, y: 28), .init(x: 4, y: 28)], width: 32, height: 32)!
        for scale in [0.25, 1.0, 4.0, 16.0] {
            let rect = fit.zoomed(to: scale, size: size, width: 32, height: 32).panned(CGSize(width: 60, height: -30), size: size, width: 32, height: 32).imageRect(size, width: 32, height: 32)
            let start = CGPoint(x: rect.minX + 4 / 32.0 * rect.width, y: rect.minY + 4 / 32.0 * rect.height)
            try check(NotebookImageAnnotationViewport.vertexIndex(at: CGPoint(x: start.x + 5, y: start.y), points: editable.points!, rect: rect, width: 32, height: 32) == 0, "vertex hit radius stays in screen points through zoom/pan")
            let position = CGPoint(x: rect.minX + 7.49 / 32.0 * rect.width, y: rect.minY + 8.6 / 32.0 * rect.height)
            let source = NotebookImageAnnotationViewport.sourcePoint(position, rect: rect, width: 32, height: 32)
            let moved = editable.movingVertex(0, to: source, width: 32, height: 32)!
            try check(moved.points![0] == .init(x: 7, y: 9) && moved.id == editable.id && moved.label == editable.label, "vertex drag snaps source coordinates and preserves region identity")
            try check(Shape.polygonError(moved.points!, width: 32, height: 32) == nil, "snapped vertex remains a valid contour")
        }
        let edgeMove = editable.movingVertex(0, to: CGPoint(x: -10, y: 40), width: 32, height: 32)!
        try check(edgeMove.points![0] == .init(x: 0, y: 32) && edgeMove.x == 0 && edgeMove.height == 28, "drag clamps to inclusive image boundaries and updates bounds")
        let duplicate = editable.movingVertex(0, to: CGPoint(x: 28, y: 28), width: 32, height: 32)!
        try check(Shape.polygonError(duplicate.points!, width: 32, height: 32) != nil, "duplicate vertex drops are rejected before committing")
        var dragHistory = NotebookAnnotationDraft(shapes: [editable])
        let moved = editable.movingVertex(0, to: CGPoint(x: 7, y: 9), width: 32, height: 32)!
        dragHistory.replace([moved]); dragHistory.undoEdit()
        try check(dragHistory.shapes == [editable], "one completed vertex drag is one undo operation")
        dragHistory.redoEdit(); try check(dragHistory.shapes == [moved], "redo restores the snapped contour")
    }
    static func pixelSnappingTests() throws {
        typealias Shape = NotebookImageAnnotations.Shape
        let start = CGPoint(x: 0.35965429, y: 0.74351415), end = CGPoint(x: 1.16304617, y: 1.51205623)
        let size = CGSize(width: 600, height: 400)
        for zoom in [0.01, 1.0, 4.0, 128.0] {
            let viewport = NotebookImageAnnotationViewport().zoomed(to: zoom, size: size, width: 2, height: 2).panned(CGSize(width: 80, height: -50), size: size, width: 2, height: 2)
            let rect = viewport.imageRect(size, width: 2, height: 2)
            func source(_ point: CGPoint) -> CGPoint {
                NotebookImageAnnotationViewport.sourcePoint(CGPoint(x: rect.minX + point.x / 2 * rect.width, y: rect.minY + point.y / 2 * rect.height), rect: rect, width: 2, height: 2)
            }
            for (a, b) in [(start, end), (end, start)] {
                let shape = Shape.drawn(kind: "rect", label: "object", from: source(a), to: source(b), width: 2, height: 2)!
                try check(shape.x == 0 && shape.y == 1 && shape.width == 1 && shape.height == 1, "forward/reverse drags snap to source pixel boundaries independently of zoom/pan")
            }
        }
        let point = Shape.drawn(kind: "point", label: "", from: CGPoint(x: 0.9, y: 1.9), to: .zero, width: 2, height: 2)!
        try check(point.x == 0 && point.y == 1, "a point selects the pixel under the cursor")
        let last = Shape.drawn(kind: "point", label: "", from: CGPoint(x: 2, y: 2), to: .zero, width: 2, height: 2)!
        try check(last.x == 1 && last.y == 1, "point indices stay inside the last pixel")
        let full = Shape.drawn(kind: "rect", label: "", from: .zero, to: CGPoint(x: 2, y: 2), width: 2, height: 2)!
        try check(full.width == 2 && full.height == 2, "rectangle can include the entire image with exclusive right/bottom edges")
        try check(Shape.drawn(kind: "rect", label: "", from: CGPoint(x: 0.1, y: 0.1), to: CGPoint(x: 0.4, y: 0.4), width: 2, height: 2) == nil, "subpixel-only rectangles are not created")
        let legacy = Shape(id: "legacy", kind: "rect", label: "", x: 1.8, y: 1.9, width: 0.1, height: 0.05).snapped(width: 2, height: 2)
        try check(legacy.x == 1 && legacy.y == 1 && legacy.width == 1 && legacy.height == 1, "legacy fractional drafts at the edge retain at least one whole pixel")
        try check(legacy.snapped(width: 2, height: 2) == legacy, "already aligned drafts are unchanged")
    }
    @MainActor static func coordinateInputTests(panel: NotebookFigurePanel, labels: NotebookImageAnnotations) async throws -> NotebookImageAnnotations {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil); defer { window.close() }
        var rectangle = labels
        for kind in ["rect", "point"] {
            var initial = labels
            if kind == "point" { initial.shapes = [.init(id: "point", kind: "point", label: "landmark", x: 0, y: 0)] }
            var applied: NotebookImageAnnotations?
            let binding = NotebookImageAnnotationBinding(channel: labels.channel, accepted: initial, disabled: false, apply: { value, done in applied = value; done(true) })
            window.contentView = NSHostingView(rootView: NotebookImageAnnotatorView(panel: panel, binding: binding).environment(\.locale, Locale(identifier: "en_US_POSIX")))
            try await Task.sleep(nanoseconds: 200_000_000)
            let fields: [(String, String)] = kind == "rect" ? [("X2", "2"), ("Y2", "2"), ("X1", "1"), ("Y1", "1")] : [("X", "1"), ("Y", "1")]
            for (name, value) in fields { try AnnotationSheetTestSupport.edit(name, text: value, window: window); try await Task.sleep(nanoseconds: 30_000_000) }
            for (name, value) in fields {
                for invalid in ["0.25", "0,75", "1oops"] {
                    try AnnotationSheetTestSupport.edit(name, text: invalid, window: window)
                    try await Task.sleep(nanoseconds: 30_000_000)
                    try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
                    try check(applied == nil, "fractional/invalid coordinate text disables Apply for every image coordinate")
                }
                try AnnotationSheetTestSupport.edit(name, text: value, window: window)
            }
            // Crossing the opposite corner or image edge must clamp by a whole
            // pixel rather than introducing nextUp/nextDown fractional values.
            for (name, value) in (kind == "rect" ? [("X1", "2"), ("Y1", "2"), ("X2", "0"), ("Y2", "0")] : [("X", "99"), ("Y", "-3")]) {
                try AnnotationSheetTestSupport.edit(name, text: value, window: window)
                try await Task.sleep(nanoseconds: 30_000_000)
            }
            try await Task.sleep(nanoseconds: 30_000_000)
            try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
            try await Task.sleep(nanoseconds: 80_000_000)
            guard let result = applied, let shape = result.shapes.first else { throw ComponentDataFailure(message: "native image coordinate fields were not applied") }
            if kind == "rect" {
                try check(shape.x == 1 && shape.y == 1 && shape.width == 1 && shape.height == 1, "corner edits preserve whole pixels and minimum 1×1 size in Apply: \(shape)")
                rectangle = result
            } else { try check(shape.x == 1 && shape.y == 0, "point coordinate inputs clamp to integer pixel indices") }
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as! [String: Any]
            let encoded = (json["shapes"] as! [[String: Any]])[0]
            for key in ["x", "y", "width", "height"] {
                if let value = encoded[key] as? NSNumber { try check(value.doubleValue.rounded() == value.doubleValue, "export and Apply encode whole-pixel geometry") }
            }
        }
        return rectangle
    }
    @MainActor static func polygonInputTests(panel: NotebookFigurePanel, labels: NotebookImageAnnotations) async throws -> NotebookImageAnnotations {
        var initial = labels
        var polygon = NotebookImageAnnotations.Shape.polygon(label: "digit segment", points: [.init(x: 0, y: 0), .init(x: 2, y: 0), .init(x: 2, y: 2), .init(x: 0, y: 2)], width: panel.width, height: panel.height)!
        polygon.classes = labels.shapes[0].classes; polygon.attributes = labels.shapes[0].attributes
        initial.shapes = [polygon]
        var applied: NotebookImageAnnotations?
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil); defer { window.close() }
        let binding = NotebookImageAnnotationBinding(channel: labels.channel, accepted: initial, disabled: false, apply: { value, done in applied = value; done(true) })
        window.contentView = NSHostingView(rootView: NotebookImageAnnotatorView(panel: panel, binding: binding).environment(\.locale, Locale(identifier: "en_US_POSIX")))
        try await Task.sleep(nanoseconds: 200_000_000)
        try AnnotationSheetTestSupport.edit("Vertex 1 X", text: "0.5", window: window)
        try await Task.sleep(nanoseconds: 30_000_000)
        try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
        try check(applied == nil, "fractional polygon vertex blocks Apply")
        try AnnotationSheetTestSupport.edit("Vertex 1 X", text: "0", window: window)
        try AnnotationSheetTestSupport.edit("Vertex 1 Y", text: "1", window: window)
        try await Task.sleep(nanoseconds: 30_000_000)
        try AnnotationSheetTestSupport.click("image-vertex-insert-0", window: window)
        try await Task.sleep(nanoseconds: 30_000_000)
        func vertexFields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(vertexFields) }
        try check(vertexFields(window.contentView!).contains { $0.placeholderString == "Vertex 5 X" }, "native insert button adds a vertex")
        try AnnotationSheetTestSupport.click("image-vertex-delete-1", window: window)
        try await Task.sleep(nanoseconds: 30_000_000)
        try check(!vertexFields(window.contentView!).contains { $0.placeholderString == "Vertex 5 X" }, "native delete button removes the inserted vertex")
        try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
        guard let value = applied, let shape = value.shapes.first else { throw ComponentDataFailure(message: "native polygon was not applied") }
        try check(shape.kind == "polygon" && shape.points?.count == 4 && shape.points?[0].y == 1 && shape.width == 2 && shape.height == 2, "native polygon vertex edits, insertion and deletion update Apply")
        var result = labels; result.shapes.append(shape); return result
    }
    @MainActor static func vertexDragTests() async throws {
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<32 { for x in 0..<32 {
            let offset = y * pixels.bytesPerRow + x * 4
            pixels.bitmapData![offset] = 255; pixels.bitmapData![offset+1] = 0
            pixels.bitmapData![offset+2] = 255; pixels.bitmapData![offset+3] = 255
        } }
        let data = pixels.representation(using: .png, properties: [:])!
        let panel = NotebookFigurePanel(mime: "image/png", caption: "Pixel grid vertex drag", width: 32, height: 32, data: data)
        let polygon = NotebookImageAnnotations.Shape.polygon(label: "object", points: [.init(x: 4, y: 4), .init(x: 28, y: 4), .init(x: 28, y: 28), .init(x: 4, y: 28)], width: 32, height: 32)!
        let labels = NotebookImageAnnotations(asset: notebookAssetID(data), channel: "frame", width: 32, height: 32, shapes: [polygon])
        var applied: NotebookImageAnnotations?
        let binding = NotebookImageAnnotationBinding(channel: "frame", accepted: labels, disabled: false, apply: { value, done in applied = value; done(true) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.center(); window.makeKeyAndOrderFront(nil); defer { window.close() }
        window.contentView = NSHostingView(rootView: NotebookImageAnnotatorView(panel: panel, binding: binding).environment(\.locale, Locale(identifier: "en_US_POSIX")))
        try await Task.sleep(nanoseconds: 250_000_000)
        guard let root = window.contentView, let capture = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { throw ComponentDataFailure(message: "Cannot render native annotation canvas") }
        root.layoutSubtreeIfNeeded(); root.cacheDisplay(in: root.bounds, to: capture)
        // SwiftUI's canvas may not have an AX node in an unbundled host. Locate
        // the fixture's magenta image in its actual rendered pixels instead.
        var left = capture.pixelsWide, top = capture.pixelsHigh, right = 0, bottom = 0
        for y in stride(from: 0, to: capture.pixelsHigh, by: 4) { for x in stride(from: 0, to: capture.pixelsWide, by: 4) {
            if let color = capture.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.redComponent > 0.8, color.blueComponent > 0.8, color.greenComponent < 0.6 {
                left = min(left,x); right = max(right,x); top = min(top,y); bottom = max(bottom,y)
            }
        } }
        try check(left < right && top < bottom, "native fixture image is visible")
        let sx = root.bounds.width/Double(capture.pixelsWide), sy = root.bounds.height/Double(capture.pixelsHigh)
        func point(_ x: Double, _ y: Double) -> CGPoint {
            let px = (Double(left) + x/32*Double(right-left)) * sx, py = (Double(top) + y/32*Double(bottom-top)) * sy
            return root.convert(CGPoint(x: px, y: root.isFlipped ? py : root.bounds.height-py), to: nil)
        }
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        func vertexVisible(_ number: Int) -> Bool {
            let coordinates = fields(root).filter { $0.placeholderString == "Vertex \(number) X" || $0.placeholderString == "Vertex \(number) Y" }
            return coordinates.count == 2 && coordinates.allSatisfy { field in
                let frame = field.convert(field.bounds, to: root)
                return !field.visibleRect.isEmpty && root.bounds.contains(frame)
            }
        }
        try check(!vertexVisible(4), "the last vertex starts outside the coordinate inspector viewport")
        try await AnnotationSheetTestSupport.drag(from: point(4,28), to: point(4,28), window: window)
        let revealDeadline = Date().addingTimeInterval(3)
        while !vertexVisible(4) && Date() < revealDeadline {
            try await Task.sleep(nanoseconds: 25_000_000)
            root.layoutSubtreeIfNeeded()
        }
        let vertexFieldRects = fields(root).filter { $0.placeholderString?.hasPrefix("Vertex 4 ") == true }.map { $0.visibleRect }
        try check(vertexVisible(4), "clicking the last vertex reveals both of its coordinate fields: \(vertexFieldRects)")
        try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
        try check(applied?.shapes[0].points == polygon.points, "a marker click does not move the polygon")
        if let output = option("--output"), let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent("vertex-focus.png"))
        }
        try await AnnotationSheetTestSupport.drag(from: point(4,4), to: point(7.25,8.75), window: window)
        try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
        try check(applied?.shapes.count == 1 && applied?.shapes[0].points?[0] == .init(x: 7, y: 9), "native mouse drag snaps the selected vertex without adding a shape: \(String(describing: applied?.shapes))")
        try AnnotationSheetTestSupport.click("image-annotation-undo", window: window)
        try await Task.sleep(nanoseconds: 30_000_000)
        try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
        try check(applied?.shapes[0].points?[0] == .init(x: 4, y: 4), "one native Undo restores the whole vertex drag")
        try AnnotationSheetTestSupport.click("image-annotation-redo", window: window)
        try await Task.sleep(nanoseconds: 30_000_000)
        try await AnnotationSheetTestSupport.drag(from: point(7,9), to: point(28,28), window: window)
        try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
        try check(applied?.shapes[0].points?[0] == .init(x: 7, y: 9), "invalid native drop retains the last valid polygon")
        if let output = option("--output"), let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent("vertex-drag.png"))
        }
    }
    @MainActor static func sampleNavigationTests(panels: [NotebookFigurePanel], labels: NotebookImageAnnotations) async throws {
        var a = labels, b = labels
        a = .init(asset: notebookAssetID(panels[0].data), channel: labels.channel, width: panels[0].width, height: panels[0].height, shapes: [labels.shapes[0]], classes: labels.classes)
        b = .init(asset: notebookAssetID(panels[1].data), channel: labels.channel, width: panels[1].width, height: panels[1].height, shapes: [labels.shapes[0]], classes: labels.classes)
        b.frames = [a]
        var submitted: [NotebookImageAnnotations] = [], reject = false
        let binding = NotebookImageAnnotationBinding(channel: labels.channel, accepted: b, disabled: false, apply: { value, done in submitted.append(value); done(!reject) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil); defer { window.close() }
        window.contentView = NSHostingView(rootView: NotebookImageAnnotatorView(panels: panels, index: 0, binding: binding).environment(\.locale, Locale(identifier: "en_US_POSIX")))
        try await Task.sleep(nanoseconds: 200_000_000)
        try AnnotationSheetTestSupport.edit("X1", text: "0.5", window: window)
        try AnnotationSheetTestSupport.click("image-annotation-next", window: window)
        try check(submitted.isEmpty, "invalid coordinates block sample switching")
        try AnnotationSheetTestSupport.edit("X1", text: "0", window: window)
        if let content = window.contentView, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            content.layoutSubtreeIfNeeded(); content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/private/tmp/sputnik-sample-navigation.png"))
        }
        try AnnotationSheetTestSupport.click("image-annotation-next", window: window)
        try await Task.sleep(nanoseconds: 100_000_000)
        try check(submitted.count == 1 && submitted[0].asset == a.asset && submitted[0].shapes[0].x == 0, "Next saves A before changing samples: \(submitted.map { ($0.asset, $0.shapes[0].x) })")
        try AnnotationSheetTestSupport.edit("Y1", text: "0", window: window)
        try AnnotationSheetTestSupport.click("image-annotation-previous", window: window)
        try await Task.sleep(nanoseconds: 100_000_000)
        try check(submitted.count == 2 && submitted[1].asset == b.asset && submitted[1].shapes[0].y == 0, "Previous saves B independently")
        try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
        try check(submitted.last?.asset == a.asset && submitted.last?.shapes[0].x == 0, "returning to A restores its edited geometry")
        try AnnotationSheetTestSupport.click("image-annotation-next", window: window)
        try await Task.sleep(nanoseconds: 80_000_000)
        try AnnotationSheetTestSupport.edit("X1", text: "0", window: window)
        reject = true
        try AnnotationSheetTestSupport.click("image-annotation-previous", window: window)
        try await Task.sleep(nanoseconds: 80_000_000)
        reject = false
        try AnnotationSheetTestSupport.click("image-annotations-apply", window: window)
        try check(submitted.last?.asset == b.asset && submitted.last?.shapes[0].x == 0, "failed save cancels navigation and retains B's draft")
    }
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.regular)
        Task { @MainActor in await runTests(); exit(0) }
        NSApplication.shared.run()
    }
    @MainActor static func runTests() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("component-data-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Selection.sputnikbook")
        let model = NotebookModel(workerExecutable: option("--worker"), remoteStorage: root.appendingPathComponent("settings"))
        do {
            try viewportTests()
            fputs("Native geometry passed: pixel transforms and segmentation validation\n", stderr)
            if let output = option("--output") { try FileManager.default.createDirectory(at: URL(fileURLWithPath: output), withIntermediateDirectories: true) }
            try await vertexDragTests()
            fputs("Native vertex dragging, snapping, Undo/Redo and invalid drop passed\n", stderr)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "tools/notebook-macos/Samples/Selection and Labels.sputnikbook"), to: project)
            let manifest = project.appendingPathComponent("project.json")
            var document = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as! [String: Any]
            document["dependencies"] = [["path": URL(fileURLWithPath: "../sputnik-lang/packages/notebook_ui").standardizedFileURL.path, "auto_import": false]]
            try JSONSerialization.data(withJSONObject: document).write(to: manifest)
            let opened = await withCheckedContinuation { c in model.open(url: project) { c.resume(returning: $0) } }
            try check(opened, model.error ?? "open")
            let ran = await action(model, "run_all")
            try check(ran && model.activeTab!.cells.allSatisfy(\.ok), model.activeTab!.cells.map { $0.error }.joined(separator: " / ") + " / " + model.activeTab!.environment_error)
            var board = model.snapshot!.boards![0]
            let tableComponent = board.components.first { $0.kind == "table" }!
            let panel = model.presentation(for: model.activeTab!.cells[0], in: model.activeTab!).figures.first { $0.id == "corpus" }!
            let table = NotebookTableSnapshot.decode(String(decoding: panel.data, as: UTF8.self))!
            let row = table.rows[1]
            let keyIndex = table.columns.firstIndex { $0.title == "id" }!
            let selection = NotebookSharedSelection(source: notebookAssetID(panel.data), key: row.values[keyIndex], row: table.columns.enumerated().reduce(into: [:]) { $0[$1.element.title] = row.values[$1.offset] })
            let accepted = await withCheckedContinuation { c in model.editComponentData(selection, kind: "selection", board: board, component: tableComponent) { c.resume(returning: $0) } }
            try check(accepted, model.error ?? "selection Apply")
            try check(model.acceptedComponentData(NotebookSharedSelection.self, kind: "selection", channel: "record")?.key == .text("sample_b"), "selection snapshot decoded")
            var imageComponent = board.components.first { $0.kind == "image_carousel" }!
            let images = model.imageSeries("frames", in: model.activeTab!)!
            let filtered = model.selectedImageSeries(images, component: imageComponent)
            try check(images.images.count == 2 && filtered.images.count == 1 && filtered.images[0].caption == "Sample B", "linked image follows stable asset identity")
            var draft = NotebookAnnotationDraft(shapes: [])
            let schema = [NotebookAnnotationClass(id: "digit", title: "Digit", attributes: [.init(id: "confidence", title: "Confidence", type: "number", options: [])])]
            imageComponent.annotation_classes = schema
            imageComponent = try await AnnotationSheetTestSupport.designerConfiguration(imageComponent)
            board.components[board.components.firstIndex { $0.id == imageComponent.id }!] = imageComponent
            let saved = await withCheckedContinuation { c in model.saveBoard(board) { c.resume(returning: $0) } }
            try check(saved, model.error ?? "designer image schema save")
            fputs("Native designer schema saved\n", stderr)
            board = model.snapshot!.boards![0]; imageComponent = board.components.first { $0.kind == "image_carousel" }!
            try check(imageComponent.annotation_classes == schema.map { var item = $0; item.title = "Configured class"; item.attributes[0].title = "Configured attribute"; return item }, "image designer schema roundtrip")
            let shape = NotebookImageAnnotations.Shape(id: "box", kind: "rect", label: "digit", x: 0, y: 0, width: 1, height: 1, classes: ["digit"], attributes: ["digit": ["confidence": .number(0.75)]])
            draft.replace([shape]); draft.undoEdit(); try check(draft.shapes.isEmpty, "Undo"); draft.redoEdit(); try check(draft.shapes == [shape], "Redo")
            let image = filtered.images[0]
            var labels = NotebookImageAnnotations(asset: notebookAssetID(image.data), channel: "frames", width: image.width, height: image.height, shapes: draft.shapes, classes: imageComponent.annotationClasses)
            labels = try await coordinateInputTests(panel: image, labels: labels)
            fputs("Native bbox and point inputs passed\n", stderr)
            labels = try await polygonInputTests(panel: image, labels: labels)
            fputs("Native polygon inputs passed\n", stderr)
            try await sampleNavigationTests(panels: images.images, labels: labels)
            fputs("Native per-sample switching, autosave and failure retention passed\n", stderr)
            let applied = await withCheckedContinuation { c in model.editComponentData(labels, kind: "annotations", board: board, component: imageComponent) { c.resume(returning: $0) } }
            try check(applied, model.error ?? "annotation Apply")
            try check(model.acceptedComponentData(NotebookImageAnnotations.self, kind: "annotations", channel: imageComponent.annotation_id ?? imageComponent.id + "_labels")?.shapes == labels.shapes, "typed image corners survive backend persistence")
            try check(model.activeTab!.cells[1].dirty, "Apply invalidates consumers without Run")
            let reread = await action(model, "run_all"); try check(reread && model.activeTab!.cells[1].ok, "accepted data survives a new kernel run")
            let result = model.activeTab!.cells[1].result
            try check(result.contains("sample_b") && result.contains("digit"), "kernel receives typed selection and labels")
            let record = try model.runHistory.load(model.runHistory.runs[0].id)
            try check(record.acceptedData?.contains { $0.kind == "annotations" && $0.json.contains("digit") } == true, "history freezes the accepted labels used by Run")
            board = model.snapshot!.boards![0]
            if let output = option("--output") {
                let directory = URL(fileURLWithPath: output); try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 1160), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil); defer { window.close() }
                for scheme in [ColorScheme.light, .dark] {
                    let view = NSHostingView(rootView: NotebookBoardView(model: model, board: board, onDesign: {}).environment(\.colorScheme, scheme))
                    window.contentView = view; try await Task.sleep(nanoseconds: 300_000_000); view.layoutSubtreeIfNeeded()
                    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(scheme == .light ? "selection-light.png" : "selection-dark.png"))
                }
                let editor = NSHostingView(rootView: NotebookImageAnnotatorView(panel: image, binding: model.annotationBinding(board: board, component: imageComponent)!))
                window.setContentSize(NSSize(width: 960, height: 680)); window.contentView = editor
                try await Task.sleep(nanoseconds: 200_000_000); editor.layoutSubtreeIfNeeded()
                let bitmap = editor.bitmapImageRepForCachingDisplay(in: editor.bounds)!; editor.cacheDisplay(in: editor.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("annotator.png"))
            }
            // Exercise the actual first-click sheet path after Run, not a standalone editor.
            let sheetWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 780), styleMask: [.titled], backing: .buffered, defer: false)
            sheetWindow.isReleasedWhenClosed = false; sheetWindow.makeKeyAndOrderFront(nil)
            let imageHost = NSHostingView(rootView: NotebookImageView(series: images, carousel: true, allowSave: true, annotationBinding: model.annotationBinding(board: board, component: imageComponent)).padding(20))
            sheetWindow.contentView = imageHost
            try await Task.sleep(nanoseconds: 250_000_000)
            let sheetPNG = option("--output").map { URL(fileURLWithPath: $0).appendingPathComponent("image-sheet-click.png") }
            try await AnnotationSheetTestSupport.opens(window: sheetWindow, button: "image-annotate", editor: "image-annotation-editor", discard: "image-annotations-discard", output: sheetPNG)
            try await AnnotationSheetTestSupport.opens(window: sheetWindow, button: "image-annotate", editor: "image-annotation-editor", discard: "image-annotations-discard")
            sheetWindow.close()
            let media = project.appendingPathComponent("audio")
            try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
            let unused = media.appendingPathComponent("123_456_1.wav")
            let referenced = media.appendingPathComponent("123_456_2.wav")
            try Data([1, 2]).write(to: unused); try Data([3, 4]).write(to: referenced)
            try FileManager.default.createSymbolicLink(atPath: media.appendingPathComponent("123_456_3.wav").path, withDestinationPath: referenced.path)
            let files = try NotebookUnusedMedia.scan(project: project, sources: referenced.lastPathComponent)
            try check(files.map(\.id) == ["audio/123_456_1.wav"], "archive preview excludes references and symlinks")
            let destination = try NotebookUnusedMedia.archive(Set(files.map(\.id)), project: project, sources: referenced.lastPathComponent)!
            try check(!FileManager.default.fileExists(atPath: unused.path) && FileManager.default.fileExists(atPath: destination.appendingPathComponent("audio/123_456_1.wav").path) && FileManager.default.fileExists(atPath: referenced.path), "unused media moves to a recoverable archive")
            await withCheckedContinuation { c in model.shutdown { c.resume() } }
            print("Native component data passed: worker sample, stable row keys, linked image, Apply/invalidation, zoom/pan, native corner/point inputs, annotations, Undo/Redo and themes")
        } catch { fputs("Component data failed: \(error) · \(model.error ?? "")\n", stderr); exit(1) }
    }
}
