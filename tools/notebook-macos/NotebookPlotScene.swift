import AppKit

struct PlotViewport: Equatable {
    var xMin: Double, yMin: Double, xMax: Double, yMax: Double
    var values: [Double] { [xMin, yMin, xMax, yMax] }
    init?(_ values: [Double]) {
        guard values.count == 4, values.allSatisfy({ $0.isFinite && abs($0) < 1e150 }),
              values[2] > values[0], values[3] > values[1],
              (values[2] - values[0]).isFinite, (values[3] - values[1]).isFinite else { return nil }
        // Avoid unstable inversions and indistinguishable tick labels after
        // repeated rubber-band zooms at machine precision.
        guard values[2] - values[0] > max(1e-150, max(abs(values[0]), abs(values[2])) * 1e-13),
              values[3] - values[1] > max(1e-150, max(abs(values[1]), abs(values[3])) * 1e-13) else { return nil }
        xMin = values[0]; yMin = values[1]; xMax = values[2]; yMax = values[3]
    }
}

/// An unset viewer limit follows the data, including future live samples.
/// A nil selection restores the board's authored limits instead.
struct PlotAxisLimits: Equatable {
    let xMin: Double?, yMin: Double?, xMax: Double?, yMax: Double?
    var values: [Double?] { [xMin, yMin, xMax, yMax] }
    var viewport: PlotViewport? { PlotViewport(values.compactMap { $0 }) }
    var isAutomatic: Bool { values.allSatisfy { $0 == nil } }

    init(_ viewport: PlotViewport) {
        xMin = viewport.xMin; yMin = viewport.yMin; xMax = viewport.xMax; yMax = viewport.yMax
    }

    init?(fields: [String]) {
        guard fields.count == 4 else { return nil }
        var values: [Double?] = []
        for field in fields {
            let text = field.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { values.append(nil); continue }
            guard let value = Double(text.replacingOccurrences(of: ",", with: ".")),
                  value.isFinite, abs(value) < 1e150 else { return nil }
            values.append(value)
        }
        xMin = values[0]; yMin = values[1]; xMax = values[2]; yMax = values[3]
        guard resolved(automatic: PlotViewport([0, 0, 1, 1])!) != nil else { return nil }
    }

    func resolved(automatic: PlotViewport) -> PlotViewport? {
        var bounds = zip(values, automatic.values).map { $0 ?? $1 }
        for axis in 0...1 {
            let scale = max(abs(bounds[axis]), abs(bounds[axis + 2]))
            if bounds[axis + 2] - bounds[axis] <= max(1e-150, scale * 1e-13) {
                let delta = max(1, scale * 2e-6)
                if values[axis] != nil && values[axis + 2] == nil {
                    bounds[axis + 2] = bounds[axis] + delta
                } else if values[axis] == nil && values[axis + 2] != nil {
                    bounds[axis] = bounds[axis + 2] - delta
                }
            }
        }
        return PlotViewport(bounds)
    }
}

private enum PlotSceneError: Error { case invalid }

/// Carry plot's monospaced chart aesthetic into native figures and live
/// charts. Measurement, on-screen drawing and PNG export share font metrics.
enum NotebookPlotTypography {
    static func font(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }
    static let title = font(ofSize: 20, weight: .semibold)
    static let tick = font(ofSize: 11)
    static let axis = font(ofSize: 13)
    static let titleColor = PlotCommand.color("#111827")!
    static let tickColor = PlotCommand.color("#4b5563")!
    static let axisColor = PlotCommand.color("#374151")!
    static let gridColor = PlotCommand.color("#e5e7eb")!
    static let borderColor = PlotCommand.color("#9ca3af")!
}

struct PlotCommand: Decodable {
    let kind: Int
    var fill = "none", stroke = "none", text = ""
    var width = 0.0, opacity = 1.0, radius = 0.0, size = 12.0, align = 0
    var points: [[Double]] = [], rings: [[[Double]]] = [], dash: [Double] = []
    var position: [Double] = []

    init(line: [[Double]], stroke: String, width: Double) {
        kind = 2; points = line; self.stroke = stroke; self.width = width
    }

    init(point: [Double], color: String, radius: Double) {
        kind = 3; points = [point]; fill = color; self.radius = radius
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        kind = try c.decode(Int.self)
        switch kind {
        case 1:
            fill = try c.decode(String.self); stroke = try c.decode(String.self)
            width = try c.decode(Double.self); opacity = try c.decode(Double.self)
            rings = try c.decode([[[Double]]].self)
        case 2:
            stroke = try c.decode(String.self); width = try c.decode(Double.self)
            opacity = try c.decode(Double.self); points = try c.decode([[Double]].self)
            if !c.isAtEnd { dash = try c.decode([Double].self) }
        case 3:
            fill = try c.decode(String.self); stroke = try c.decode(String.self)
            width = try c.decode(Double.self); opacity = try c.decode(Double.self)
            radius = try c.decode(Double.self); points = try c.decode([[Double]].self)
        case 4:
            fill = try c.decode(String.self); size = try c.decode(Double.self)
            position = [try c.decode(Double.self), try c.decode(Double.self)]
            align = try c.decode(Int.self); text = try c.decode(String.self)
        default: throw PlotSceneError.invalid
        }
        guard c.isAtEnd, [width, opacity, radius, size].allSatisfy(\.isFinite),
              (0...1024).contains(width), (0...1).contains(opacity), (0...1024).contains(radius),
              (1...512).contains(size), (0...2).contains(align), text.utf8.count <= 65536,
              Self.color(fill) != nil, Self.color(stroke) != nil,
              dash.count <= 64, dash.allSatisfy({ $0.isFinite && $0 >= 0.1 && $0 <= 10000 }),
              (points + rings.flatMap { $0 } + (position.isEmpty ? [] : [position])).allSatisfy(Self.validPoint)
        else { throw PlotSceneError.invalid }
    }

    static func validPoint(_ p: [Double]) -> Bool { p.count == 2 && p.allSatisfy { $0.isFinite && abs($0) < 1e150 } }
    static func color(_ value: String) -> NSColor? {
        if value == "none" || value == "transparent" { return .clear }
        guard value.first == "#" else { return nil }
        var hex = String(value.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 || hex.count == 8, let v = UInt64(hex, radix: 16) else { return nil }
        let rgba = hex.count == 6 ? (v << 8) | 255 : v
        return NSColor(srgbRed: Double((rgba >> 24) & 255) / 255,
                       green: Double((rgba >> 16) & 255) / 255,
                       blue: Double((rgba >> 8) & 255) / 255, alpha: Double(rgba & 255) / 255)
    }
}

struct PlotSceneLayer: Decodable {
    let kind: String
    let commands: [PlotCommand]
    var guide_value: Double? = nil
    var anchor: [Double]? = nil
    var offset: [Double]? = nil
    var label_at: String? = nil
}

struct PlotTypography: Decodable {
    let size: Double, color: String
    var valid: Bool { size.isFinite && (1...128).contains(size) && PlotCommand.color(color) != nil }
}
struct PlotTickSteps: Decodable {
    let x_step: Double?, y_step: Double?
    var valid: Bool { [x_step, y_step].allSatisfy { $0.map { $0.isFinite && $0 >= 1e-150 && $0 < 1e150 } ?? true } }
}
struct PlotPaper: Decodable {
    let ink: String, spacing: Int, width: Int, height: Int, rgba: Data
    private(set) var tile: NSImage? = nil
    private enum CodingKeys: String, CodingKey { case ink, spacing, width, height, rgba }
    mutating func prepare() -> Bool {
        guard (4...32).contains(spacing), width == spacing * 10, height == width,
              rgba.count == width * height * 4, PlotCommand.color(ink) != nil,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bitmapFormat: .alphaNonpremultiplied,
                bytesPerRow: width * 4, bitsPerPixel: 32), let pixels = bitmap.bitmapData else { return false }
        rgba.copyBytes(to: pixels, count: rgba.count)
        let image = NSImage(size: NSSize(width: width, height: height)); image.addRepresentation(bitmap)
        tile = image
        return true
    }
}
struct PlotGridLine {
    let axis: String, value: Double, position: Double, level: Int
}

/// Portable closed drawing vocabulary; no code, callbacks, file references or
/// VM objects. Both preview and exported zoomed PNG use this same renderer.
struct PlotLegendEntry: Decodable {
    let name: String, color: String
}

struct NotebookPlotScene: Decodable {
    let version: Int, bounds: [Double], frame: [Double]
    let padding: Double, color_scale: Bool, aspect_equal: Bool
    let y_down: Bool, axes: Bool, background: String, title: String, x_label: String, y_label: String
    let layers: [PlotSceneLayer], decorations: [PlotCommand]
    var typography: PlotTypography? = nil
    var ticks: PlotTickSteps? = nil
    var paper: PlotPaper? = nil
    var legend: [PlotLegendEntry]? = nil

    static func decode(_ json: String?, width: Int, height: Int) -> NotebookPlotScene? {
        guard let json, !json.isEmpty, json.utf8.count <= 4 * 1024 * 1024,
              width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 16_000_000,
              var scene = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              [1, 2].contains(scene.version), PlotViewport(scene.bounds) != nil, scene.frame.count == 4,
              scene.frame.allSatisfy(\.isFinite), scene.frame[0] >= 0, scene.frame[1] >= 0,
              scene.frame[2] > 0, scene.frame[3] > 0,
              scene.frame[0] + scene.frame[2] <= Double(width) + 0.001,
              scene.frame[1] + scene.frame[3] <= Double(height) + 0.001,
              scene.padding.isFinite, scene.padding >= 0, scene.padding < Double(min(width, height)) / 2,
              Double(width) - 2 * scene.padding - (scene.color_scale ? 72 : 0) > 0,
              Double(height) - 2 * scene.padding - (scene.title.isEmpty ? 0 : 24) > 0,
              PlotCommand.color(scene.background) != nil, scene.layers.count <= 10000,
              [scene.title, scene.x_label, scene.y_label].allSatisfy({ $0.utf8.count <= 65536 }) else { return nil }
        if let legend = scene.legend {
            guard legend.count <= 64, legend.allSatisfy({ $0.name.utf8.count <= 1024 && PlotCommand.color($0.color) != nil }) else { return nil }
        }
        if scene.version == 2 {
            guard scene.typography?.valid == true, scene.ticks?.valid == true else { return nil }
            if scene.paper != nil && !scene.paper!.prepare() { return nil }
        } else if scene.typography != nil || scene.ticks != nil || scene.paper != nil { return nil }
        var nodes = 0
        for layer in scene.layers {
            guard ["line", "points", "polygons", "mesh", "guide", "vline", "hline", "annotation"].contains(layer.kind),
                  layer.guide_value.map({ $0.isFinite && abs($0) < 1e150 }) ?? true,
                  layer.anchor.map(PlotCommand.validPoint) ?? true,
                  layer.offset.map(PlotCommand.validPoint) ?? true else { return nil }
            if ["vline", "hline"].contains(layer.kind) && layer.guide_value == nil { return nil }
            if ["vline", "hline", "guide", "annotation"].contains(layer.kind) &&
                (layer.anchor == nil || layer.offset == nil || !["start", "middle", "end"].contains(layer.label_at ?? "")) { return nil }
            nodes += layer.commands.reduce(0) { $0 + 1 + $1.points.count + $1.rings.reduce(0) { $0 + $1.count } }
        }
        nodes += scene.decorations.reduce(0) { $0 + 1 + $1.points.count + $1.rings.reduce(0) { $0 + $1.count } }
        guard nodes <= 100000 else { return nil }
        return scene
    }

    var initialViewport: PlotViewport { PlotViewport(bounds)! }
    var originalFrame: CGRect { CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]) }
    var fontSize: Double { typography?.size ?? 11 }
    func legendLayout(width: Double) -> (columns: Int, rows: Int, height: Double) {
        guard let legend, !legend.isEmpty else { return (1, 0, 0) }
        let longest = legend.map { Double($0.name.count) * fontSize * 0.64 + 48 }.max() ?? 80
        let columns = max(1, min(legend.count, Int(max(1, width - 32) / longest)))
        let rows = (legend.count + columns - 1) / columns
        return (columns, rows, Double(rows) * (fontSize + 13) + 16)
    }
    func plotFrame(view: PlotViewport, size: CGSize) -> CGRect {
        var left = padding, right = padding, bottom = padding
        if axes && typography != nil {
            // Reserve the tick/axis text height and a 12 px inset, independently of the legend.
            let tickHeight = ("0" as NSString).size(withAttributes:
                [.font: NotebookPlotTypography.font(ofSize: fontSize)]).height
            bottom = max(bottom, tickHeight + 24)
            if !x_label.isEmpty {
                let axisHeight = (x_label as NSString).size(withAttributes:
                    [.font: NotebookPlotTypography.font(ofSize: fontSize * 1.125)]).height
                bottom = max(bottom, fontSize + 24 + axisHeight + 12)
            }
            let advance = fontSize * 0.64, span = view.yMax - view.yMin
            for i in 0...5 { left = max(left, Double(Self.tick(view.yMin + Double(i) / 5 * span, span: span).count) * advance + 12) }
            left = max(left, Double(Self.tick(view.xMin, span: view.xMax - view.xMin).count) * advance / 2 + 4)
            right = max(right, Double(Self.tick(view.xMax, span: view.xMax - view.xMin).count) * advance / 2 + 4)
            let available = max(1, size.width - (color_scale ? 72 : 0)), margins = available - min(48, available / 2)
            if left + right > margins { let scale = margins / (left + right); left *= scale; right *= scale }
        }
        var f = CGRect(x: left, y: padding + (title.isEmpty ? 0 : 24),
                       width: size.width - left - right - (color_scale ? 72 : 0),
                       height: max(1, size.height - padding - bottom - (title.isEmpty ? 0 : 24) - legendLayout(width: size.width).height))
        if aspect_equal {
            let scale = min(f.width / (view.xMax - view.xMin), f.height / (view.yMax - view.yMin))
            let w = (view.xMax - view.xMin) * scale, h = (view.yMax - view.yMin) * scale
            f = CGRect(x: f.minX + (f.width - w) / 2, y: f.minY + (f.height - h) / 2, width: w, height: h)
        }
        return f
    }
    static func tickValues(low: Double, high: Double, step: Double) -> [Double] {
        let first = ceil(low / step - 1e-9), last = floor(high / step + 1e-9), count = last - first + 1
        guard count.isFinite, count >= 0, count <= 4096 else { return [] }
        let tolerance = max(abs(low), abs(high)) * Double.ulpOfOne * 4
        return (0..<Int(count)).compactMap {
            let raw = (first + Double($0)) * step, value = abs(raw) < step * 1e-9 ? 0 : raw
            guard value >= low - tolerance, value <= high + tolerance else { return nil }
            return max(low, min(high, value))
        }
    }
    func axisTicks(view: PlotViewport, frame f: CGRect, axis: String) -> (step: Double, values: [Double]) {
        let low = axis == "x" ? view.xMin : view.yMin, high = axis == "x" ? view.xMax : view.yMax
        let span = high - low, pixels = axis == "x" ? f.width : f.height
        var step = axis == "x" ? ticks?.x_step : ticks?.y_step
        let automatic = step == nil
        if step == nil && paper == nil {
            var count = axis == "x" ? max(2, min(5, Int(pixels / 85))) : 5
            if axis == "x" && low.rounded() == low && high.rounded() == high {
                while count > 1 && span.truncatingRemainder(dividingBy: Double(count)) != 0 { count -= 1 }
            }
            return (span / Double(count), (0...count).map { low + Double($0) / Double(count) * span })
        }
        if step == nil {
            let intervals = max(2, min(10, floor(pixels / Double(paper!.spacing * 10))))
            let raw = span / intervals, unit = pow(10, floor(log10(raw)))
            step = unit * 10
            for factor in [10.0, 5, 2.5, 2, 1] { if unit * factor >= raw { step = unit * factor } }
        }
        var effective = step!
        if span / effective > 200 { effective *= pow(10, ceil(log10(span / effective / 200))) }
        var values = Self.tickValues(low: low, high: high, step: effective)
        // Rounding up to a nice step can leave only one zero-anchored tick.
        // Refine automatic steps; keep explicit spacing and label the bounds
        // when the selected range contains fewer than two requested ticks.
        if automatic && values.count < 2 {
            effective /= 2
            values = Self.tickValues(low: low, high: high, step: effective)
        }
        if values.count < 2 { values = Array(Set(values + [low, high])).sorted() }
        return (effective, values)
    }
    func paperGridLines(view: PlotViewport, frame f: CGRect) -> [PlotGridLine] {
        guard paper != nil else { return [] }
        var lines: [PlotGridLine] = []
        for axis in ["x", "y"] {
            let ticks = axisTicks(view: view, frame: f, axis: axis), step = ticks.step
            var axisLines: [PlotGridLine] = []
            for raw in Self.tickValues(low: axis == "x" ? view.xMin : view.yMin, high: axis == "x" ? view.xMax : view.yMax, step: step / 10) {
                var value = raw, level = abs(raw / (step / 2) - (raw / (step / 2)).rounded()) < 1e-7 ? 5 : 1
                if abs(raw / step - (raw / step).rounded()) < 1e-7 {
                    level = 10
                    value = max(axis == "x" ? view.xMin : view.yMin, min(axis == "x" ? view.xMax : view.yMax, (raw / step).rounded() * step))
                }
                let p = screenPoint(axis == "x" ? CGPoint(x: value, y: view.yMin) : CGPoint(x: view.xMin, y: value), view: view, frame: f)
                axisLines.append(PlotGridLine(axis: axis, value: value, position: axis == "x" ? p.x : p.y, level: level))
            }
            for value in ticks.values where !axisLines.contains(where: { $0.level == 10 && $0.value == value }) {
                let p = screenPoint(axis == "x" ? CGPoint(x: value, y: view.yMin) : CGPoint(x: view.xMin, y: value), view: view, frame: f)
                axisLines.append(PlotGridLine(axis: axis, value: value, position: axis == "x" ? p.x : p.y, level: 10))
            }
            lines += axisLines.sorted { $0.value < $1.value }
        }
        return lines
    }
    func dataPoint(_ p: CGPoint, view: PlotViewport, frame f: CGRect) -> CGPoint {
        CGPoint(x: view.xMin + (p.x - f.minX) / f.width * (view.xMax - view.xMin),
                y: y_down ? view.yMin + (p.y - f.minY) / f.height * (view.yMax - view.yMin)
                          : view.yMax - (p.y - f.minY) / f.height * (view.yMax - view.yMin))
    }
    func screenPoint(_ p: CGPoint, view: PlotViewport, frame f: CGRect) -> CGPoint {
        CGPoint(x: f.minX + (p.x - view.xMin) / (view.xMax - view.xMin) * f.width,
                y: f.minY + (y_down ? (p.y - view.yMin) : (view.yMax - p.y)) / (view.yMax - view.yMin) * f.height)
    }
    func selectedViewport(_ rectangle: CGRect, view: PlotViewport, size: CGSize) -> PlotViewport? {
        let f = plotFrame(view: view, size: size), r = rectangle.intersection(f)
        guard !r.isNull, r.width >= 4, r.height >= 4 else { return nil }
        let a = dataPoint(r.origin, view: view, frame: f)
        let b = dataPoint(CGPoint(x: r.maxX, y: r.maxY), view: view, frame: f)
        return PlotViewport([min(a.x, b.x), min(a.y, b.y), max(a.x, b.x), max(a.y, b.y)])
    }

    static func tick(_ value: Double, span: Double) -> String {
        guard value.isFinite, span.isFinite, span > 0 else { return "—" }
        let precision = ceil(log10(max(abs(value), 1e-150)) - log10(span)) + 3
        let digits = Int(min(16, max(4, precision)))
        return String(format: "%.*g", locale: Locale(identifier: "en_US_POSIX"), digits, value == 0 ? 0 : value)
    }

    // Clip before handing paths to Core Graphics: a perfectly ordinary data
    // series can project far beyond the canvas after repeated zooms. The
    // expanded clip keeps artificial polygon edges outside the visible plot.
    static func clipSegment(_ a: CGPoint, _ b: CGPoint, to r: CGRect) -> (CGPoint, CGPoint)? {
        let dx = b.x - a.x, dy = b.y - a.y
        guard [a.x, a.y, b.x, b.y, dx, dy].allSatisfy(\.isFinite) else { return nil }
        var low = 0.0, high = 1.0
        for (p, q) in zip([-dx, dx, -dy, dy], [a.x - r.minX, r.maxX - a.x, a.y - r.minY, r.maxY - a.y]) {
            if p == 0 { if q < 0 { return nil } }
            else if p < 0 { low = max(low, q / p) }
            else { high = min(high, q / p) }
        }
        guard low <= high else { return nil }
        func at(_ t: Double) -> CGPoint {
            CGPoint(x: min(r.maxX, max(r.minX, a.x + dx * t)), y: min(r.maxY, max(r.minY, a.y + dy * t)))
        }
        return (at(low), at(high))
    }

    static func clipPolygon(_ source: [CGPoint], to r: CGRect) -> [CGPoint] {
        guard source.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return [] }
        var points = source
        for edge in 0..<4 {
            let horizontal = edge >= 2, limit = [r.minX, r.maxX, r.minY, r.maxY][edge]
            func coordinate(_ p: CGPoint) -> Double { horizontal ? p.y : p.x }
            func inside(_ p: CGPoint) -> Bool { edge % 2 == 0 ? coordinate(p) >= limit : coordinate(p) <= limit }
            func intersection(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
                let t = (limit - coordinate(a)) / (coordinate(b) - coordinate(a))
                return horizontal ? CGPoint(x: a.x + (b.x - a.x) * t, y: limit)
                                  : CGPoint(x: limit, y: a.y + (b.y - a.y) * t)
            }
            guard var previous = points.last else { return [] }
            var output: [CGPoint] = []
            for point in points {
                if inside(previous) != inside(point) { output.append(intersection(previous, point)) }
                if inside(point) { output.append(point) }
                previous = point
            }
            points = output
        }
        return points
    }

    func drawBackground(size: CGSize) {
        Self.drawBackground(background: background, paper: paper, size: size)
    }

    static func drawBackground(background: String, paper: PlotPaper?, size: CGSize) {
        PlotCommand.color(background)!.setFill(); NSBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
        if let tile = paper?.tile {
            // Preserve the source raster's top-left phase and individual grain
            // pixels, including at Retina scale and in exported PNGs.
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: CGRect(origin: .zero, size: size)).addClip()
            for y in stride(from: CGFloat.zero, to: size.height, by: tile.size.height) {
                for x in stride(from: CGFloat.zero, to: size.width, by: tile.size.width) {
                    tile.draw(in: CGRect(origin: CGPoint(x: x, y: y), size: tile.size), from: .zero,
                              operation: .sourceOver, fraction: 1, respectFlipped: true,
                              hints: [.interpolation: NSImageInterpolation.none])
                }
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    func draw(view: PlotViewport, size: CGSize) {
        let f = plotFrame(view: view, size: size)
        guard f.width > 0, f.height > 0 else { return }
        drawBackground(size: size)
        let tickFont = typography.map { NotebookPlotTypography.font(ofSize: $0.size) } ?? NotebookPlotTypography.tick
        let axisFont = typography.map { NotebookPlotTypography.font(ofSize: $0.size * 1.125) } ?? NotebookPlotTypography.axis
        let titleFont = typography.map { NotebookPlotTypography.font(ofSize: $0.size * 1.625, weight: .semibold) } ?? NotebookPlotTypography.title
        let textColor = typography.flatMap { PlotCommand.color($0.color) } ?? NotebookPlotTypography.tickColor
        func label(_ text: String, _ p: CGPoint, font: NSFont, color: NSColor, align: Int, clipped: Bool = false) {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let string = text as NSString, extent = string.size(withAttributes: attributes)
            let r = CGRect(x: p.x - extent.width * Double(align) / 2, y: p.y, width: extent.width, height: extent.height)
            if !clipped || f.contains(r) { string.draw(at: r.origin, withAttributes: attributes) }
        }
        func line(_ a: CGPoint, _ b: CGPoint, _ color: NSColor, width: Double = 1) {
            color.setStroke(); let path = NSBezierPath(); path.move(to: a); path.line(to: b); path.lineWidth = width; path.stroke()
        }
        if let paper {
            NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect: f).addClip()
            let ink = PlotCommand.color(paper.ink)!
            for grid in paperGridLines(view: view, frame: f) {
                let width = grid.level == 10 ? 1.1 : grid.level == 5 ? 0.8 : 0.55
                let opacity = grid.level == 10 ? 0.65 : grid.level == 5 ? 0.45 : 0.28
                line(grid.axis == "x" ? CGPoint(x: grid.position, y: f.minY) : CGPoint(x: f.minX, y: grid.position),
                     grid.axis == "x" ? CGPoint(x: grid.position, y: f.maxY) : CGPoint(x: f.maxX, y: grid.position),
                     ink.withAlphaComponent(ink.alphaComponent * opacity), width: width)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        if !title.isEmpty {
            label(title, CGPoint(x: size.width / 2, y: typography == nil ? 18 : 20), font: titleFont,
                  color: typography == nil ? NotebookPlotTypography.titleColor : textColor, align: 1)
        }
        if axes {
            let xs = axisTicks(view: view, frame: f, axis: "x"), ys = axisTicks(view: view, frame: f, axis: "y")
            for value in xs.values {
                let x = screenPoint(CGPoint(x: value, y: view.yMin), view: view, frame: f).x
                if paper == nil { line(CGPoint(x: x, y: f.minY), CGPoint(x: x, y: f.maxY), NotebookPlotTypography.gridColor) }
                label(Self.tick(value, span: min(xs.step, view.xMax - view.xMin)), CGPoint(x: x, y: f.maxY + (typography == nil ? 9 : 12)),
                      font: tickFont, color: textColor, align: 1)
            }
            for value in ys.values {
                let y = screenPoint(CGPoint(x: view.xMin, y: value), view: view, frame: f).y
                if paper == nil { line(CGPoint(x: f.minX, y: y), CGPoint(x: f.maxX, y: y), NotebookPlotTypography.gridColor) }
                label(Self.tick(value, span: min(ys.step, view.yMax - view.yMin)), CGPoint(x: f.minX - (typography == nil ? 8 : 12), y: y - fontSize / 2),
                      font: tickFont, color: textColor, align: 2)
            }
            label(x_label, CGPoint(x: f.midX, y: f.maxY + (typography == nil ? 33 : fontSize + 24)), font: axisFont,
                  color: typography == nil ? NotebookPlotTypography.axisColor : textColor, align: 1)
            label(y_label, CGPoint(x: f.minX, y: f.minY - axisFont.pointSize - (typography == nil ? 9 : 16)), font: axisFont,
                  color: typography == nil ? NotebookPlotTypography.axisColor : textColor, align: 0)
        }
        func drawCommand(_ c: PlotCommand, layer: PlotSceneLayer?) {
            func point(_ p: [Double]) -> CGPoint {
                if layer == nil { return CGPoint(x: p[0] + f.maxX - originalFrame.maxX, y: p[1] + f.minY - originalFrame.minY) }
                return screenPoint(dataPoint(CGPoint(x: p[0], y: p[1]), view: initialViewport, frame: originalFrame), view: view, frame: f)
            }
            let path = NSBezierPath(); path.windingRule = .evenOdd; path.lineJoinStyle = .round; path.lineCapStyle = .round
            path.lineWidth = c.width
            if !c.dash.isEmpty { c.dash.map { CGFloat($0) }.withUnsafeBufferPointer { path.setLineDash($0.baseAddress!, count: $0.count, phase: 0) } }
            func ring(_ points: [[Double]], close: Bool) {
                let projected = points.map(point)
                let clip = f.insetBy(dx: -max(2, c.width), dy: -max(2, c.width))
                if close {
                    let clipped = layer == nil ? projected : Self.clipPolygon(projected, to: clip)
                    for (i, p) in clipped.enumerated() {
                        if i == 0 { path.move(to: p) } else { path.line(to: p) }
                    }
                    if !clipped.isEmpty { path.close() }
                } else {
                    for (a, b) in zip(projected, projected.dropFirst()) {
                        if let (start, end) = Self.clipSegment(a, b, to: clip) {
                            if path.isEmpty || path.currentPoint != start { path.move(to: start) }
                            path.line(to: end)
                        }
                    }
                }
            }
            switch c.kind {
            case 1: for r in c.rings { ring(r, close: true) }
            case 2:
                if let layer, let value = layer.guide_value {
                    if layer.kind == "vline" {
                        let x = screenPoint(CGPoint(x: value, y: view.yMin), view: view, frame: f).x
                        guard x.isFinite, x >= f.minX - c.width, x <= f.maxX + c.width else { return }
                        path.move(to: CGPoint(x: x, y: f.minY)); path.line(to: CGPoint(x: x, y: f.maxY))
                    } else {
                        let y = screenPoint(CGPoint(x: view.xMin, y: value), view: view, frame: f).y
                        guard y.isFinite, y >= f.minY - c.width, y <= f.maxY + c.width else { return }
                        path.move(to: CGPoint(x: f.minX, y: y)); path.line(to: CGPoint(x: f.maxX, y: y))
                    }
                } else { ring(c.points, close: false) }
            case 3:
                for p in c.points { let p = point(p); if f.insetBy(dx: -c.radius, dy: -c.radius).contains(p) {
                    path.appendOval(in: CGRect(x: p.x - c.radius, y: p.y - c.radius, width: c.radius * 2, height: c.radius * 2))
                } }
            case 4:
                var p = point(c.position)
                if let layer, let anchor = layer.anchor, let offset = layer.offset {
                    var a = CGPoint(x: anchor[0], y: anchor[1])
                    let t = layer.label_at == "start" ? 0.0 : layer.label_at == "end" ? 1.0 : 0.5
                    if layer.kind == "vline" { a.y = y_down ? view.yMin + t * (view.yMax - view.yMin) : view.yMax - t * (view.yMax - view.yMin) }
                    if layer.kind == "hline" { a.x = view.xMin + t * (view.xMax - view.xMin) }
                    p = screenPoint(a, view: view, frame: f); p.x += offset[0]; p.y += offset[1]
                }
                label(c.text, p, font: NotebookPlotTypography.font(ofSize: c.size),
                      color: PlotCommand.color(c.fill)!, align: c.align, clipped: layer != nil)
                return
            default: return
            }
            let fill = PlotCommand.color(c.fill)!, stroke = PlotCommand.color(c.stroke)!
            fill.withAlphaComponent(fill.alphaComponent * c.opacity).setFill(); path.fill()
            if c.width > 0 { stroke.withAlphaComponent(stroke.alphaComponent * c.opacity).setStroke(); path.stroke() }
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: f).addClip()
        for layer in layers { for c in layer.commands { drawCommand(c, layer: layer) } }
        NSGraphicsContext.restoreGraphicsState()
        if axes { (typography == nil ? NotebookPlotTypography.borderColor : PlotCommand.color("#64748b")!).setStroke(); let border = NSBezierPath(rect: f); border.lineWidth = 1; border.stroke() }
        for c in decorations { drawCommand(c, layer: nil) }
        if let legend, !legend.isEmpty {
            let layout = legendLayout(width: size.width), cell = max(1, size.width - 32) / Double(layout.columns)
            let top = size.height - layout.height + 8
            for (index, entry) in legend.enumerated() {
                let x = 16 + Double(index % layout.columns) * cell
                let y = top + Double(index / layout.columns) * (fontSize + 13)
                line(CGPoint(x: x, y: y + fontSize / 2), CGPoint(x: x + 24, y: y + fontSize / 2),
                     PlotCommand.color(entry.color)!, width: 2)
                label(entry.name, CGPoint(x: x + 32, y: y), font: tickFont, color: textColor, align: 0)
            }
        }
    }

    func png(view: PlotViewport, width: Int, height: Int) -> Data? {
        png(view: view, size: CGSize(width: width, height: height), scale: 1)
    }

    /// Export UI points at the display's backing scale, preserving font and
    /// stroke proportions instead of laying out a larger, different chart.
    func png(view: PlotViewport, size: CGSize, scale: Double) -> Data? {
        guard size.width.isFinite, size.height.isFinite, scale.isFinite, scale >= 1, scale <= 4,
              size.width > 0, size.height > 0, size.width * scale <= 8192, size.height * scale <= 8192 else { return nil }
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 16_000_000,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        let cg = graphics.cgContext
        cg.translateBy(x: 0, y: CGFloat(height)); cg.scaleBy(x: 1, y: -1)
        cg.scaleBy(x: Double(width) / size.width, y: Double(height) / size.height)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        draw(view: view, size: size)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
