import SwiftUI
import AppKit

private struct NotebookPolygonVertexDrag {
    let original: NotebookImageAnnotations.Shape
    let vertex: Int
    let canMove: Bool
    var moved = false
    var candidate: NotebookImageAnnotations.Shape
}

struct NotebookImageAnnotatorView: View {
    let panels: [NotebookFigurePanel]
    let binding: NotebookImageAnnotationBinding
    @State private var index: Int
    @State private var snappedLegacyCoordinates: Bool
    @State private var baseline: [NotebookImageAnnotations.Shape]
    @State private var frameClasses: [NotebookAnnotationClass]
    @State private var savedSamples: [String: NotebookImageAnnotations] = [:]
    private var panel: NotebookFigurePanel { panels[index] }
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NotebookAnnotationDraft
    @State private var tool = "rect"
    @State private var label = "object"
    @State private var selected: String?
    @State private var preview: NotebookImageAnnotations.Shape?
    @State private var vertices: [NotebookImageAnnotations.Shape.Vertex] = []
    @State private var viewport = NotebookImageAnnotationViewport()
    @State private var panStart: NotebookImageAnnotationViewport?
    @State private var canvasSize = CGSize(width: 660, height: 450)
    @State private var decodedImage: NSImage?
    @State private var saving = false
    @State private var error: String?
    @State private var invalidCoordinates: Set<String> = []
    @State private var vertexDrag: NotebookPolygonVertexDrag?
    @State private var focusedVertex: Int?
    @State private var vertexRevealRequest = 0
    init(panel: NotebookFigurePanel, binding: NotebookImageAnnotationBinding) {
        self.init(panels: [panel], index: 0, binding: binding)
    }
    init(panels: [NotebookFigurePanel], index: Int, binding: NotebookImageAnnotationBinding) {
        precondition(!panels.isEmpty)
        self.panels = panels; self.binding = binding
        let current = max(0, min(index, panels.count - 1)), panel = panels[current]
        _index = State(initialValue: current)
        let accepted = binding.accepted?.sample(matching: panel)
        let previous = accepted?.shapes ?? []
        var shapes = previous.map { $0.snapped(width: panel.width, height: panel.height) }
        _snappedLegacyCoordinates = State(initialValue: shapes != previous)
        let definitions = binding.classes ?? accepted?.classes ?? []
        _frameClasses = State(initialValue: definitions)
        _baseline = State(initialValue: previous)
        for index in shapes.indices {
            shapes[index].classes = (shapes[index].classes ?? []).filter { key in definitions.contains { $0.id == key } }
            shapes[index].attributes = notebookAnnotationAttributes(classes: shapes[index].classes ?? [], values: shapes[index].attributes ?? [:], definitions: definitions)
        }
        _draft = State(initialValue: NotebookAnnotationDraft(shapes: shapes))
        _selected = State(initialValue: shapes.first?.id)
    }
    private var value: NotebookImageAnnotations {
        .init(asset: notebookAssetID(panel.data), channel: binding.channel, width: panel.width, height: panel.height, shapes: draft.shapes, classes: definitions)
    }
    private var definitions: [NotebookAnnotationClass] { binding.classes ?? frameClasses }
    private var selectedShape: NotebookImageAnnotations.Shape? { vertexDrag?.candidate ?? draft.shapes.first { $0.id == selected } }
    private var polygonError: String? {
        draft.shapes.filter { $0.kind == "polygon" }.compactMap { NotebookImageAnnotations.Shape.polygonError($0.points ?? [], width: panel.width, height: panel.height) }.first
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Image annotations").font(.title2.bold())
                if tool == "polygon" {
                    Button("Finish polygon") { finishPolygon() }.disabled(NotebookImageAnnotations.Shape.polygonError(vertices, width: panel.width, height: panel.height) != nil || draft.shapes.count >= 500).accessibilityIdentifier("image-polygon-finish")
                    Button("Cancel polygon") { vertices = []; error = nil }.disabled(vertices.isEmpty).accessibilityIdentifier("image-polygon-cancel")
                    Text("Click vertices, then close the contour · \(vertices.count)/512").font(.caption).foregroundStyle(NotebookPalette.muted)
                }
            }
            if panels.count > 1 {
                HStack {
                    Button("Previous sample") { switchSample(to: index - 1) }.disabled(index == 0).accessibilityIdentifier("image-annotation-previous")
                    Picker("Sample", selection: Binding(get: { index }, set: { switchSample(to: $0) })) {
                        ForEach(panels.indices, id: \.self) { i in Text("\(i + 1) / \(panels.count) · \(panels[i].caption)").tag(i) }
                    }.frame(maxWidth: .infinity).accessibilityIdentifier("image-annotation-sample")
                    Button("Next sample") { switchSample(to: index + 1) }.disabled(index + 1 == panels.count).accessibilityIdentifier("image-annotation-next")
                }.disabled(vertexDrag != nil || !vertices.isEmpty || !invalidCoordinates.isEmpty || polygonError != nil)
            }
            HStack {
                Picker("Tool", selection: $tool) { Text("Rectangle").tag("rect"); Text("Point").tag("point"); Text("Polygon · segmentation").tag("polygon"); Text("Pan").tag("pan") }.frame(width: 240).accessibilityIdentifier("image-annotation-tool")
                TextField("Region title", text: $label).textFieldStyle(.roundedBorder).frame(width: 220)
                Button("Undo") { if !vertices.isEmpty { vertices.removeLast(); error = nil } else { draft.undoEdit() } }.disabled(draft.undo.isEmpty && vertices.isEmpty).accessibilityIdentifier("image-annotation-undo")
                Button("Redo") { draft.redoEdit() }.disabled(draft.redo.isEmpty || !vertices.isEmpty).accessibilityIdentifier("image-annotation-redo")
                Spacer()
                Text("\(panel.width) × \(panel.height) · source pixels").font(.caption).foregroundStyle(NotebookPalette.muted)
            }.disabled(vertexDrag != nil)
            zoomControls.disabled(vertexDrag != nil)
            HStack(alignment: .top, spacing: 14) {
                canvas
                VStack(alignment: .leading) {
                    Text("\(draft.shapes.count) shapes").font(.headline)
                    List(selection: $selected) { ForEach(draft.shapes) { shape in
                        VStack(alignment: .leading) {
                            Text(shape.label.isEmpty ? shape.kind : shape.label)
                            Text("\(shape.kind) · \(shape.x.formatted(.number.precision(.fractionLength(0)))), \(shape.y.formatted(.number.precision(.fractionLength(0))))").font(.caption).foregroundStyle(NotebookPalette.muted)
                        }.tag(shape.id)
                    } }
                    ScrollViewReader { reader in
                    ScrollView { VStack(alignment: .leading, spacing: 8) { if selectedShape != nil {
                        TextField("Label", text: Binding(get: { draft.shapes.first { $0.id == selected }?.label ?? "" }, set: { text in
                            guard let current = draft.shapes.firstIndex(where: { $0.id == selected }), text.utf8.count <= 128, !text.contains("\0") else { return }; var shapes = draft.shapes; shapes[current].label = text; draft.replace(shapes)
                        })).textFieldStyle(.roundedBorder)
                        if draft.shapes.first(where: { $0.id == selected })?.kind == "rect" {
                            HStack { coordinate("X1", property: "x"); coordinate("Y1", property: "y") }
                            HStack { coordinate("X2", property: "right"); coordinate("Y2", property: "bottom") }
                        } else if selectedShape?.kind == "polygon" { polygonCoordinates }
                        else { HStack { coordinate("X", property: "x"); coordinate("Y", property: "y") } }
                        Text(selectedShape?.kind == "polygon" ? "Drag vertex handles · snaps to pixel boundaries · Pan moves the image" : "Whole pixels · origin at top left").font(.caption).foregroundStyle(NotebookPalette.muted)
                        classAssignments
                        Button("Delete shape", role: .destructive) { draft.replace(draft.shapes.filter { $0.id != selected }); selected = nil }
                    } } }.onChange(of: vertexRevealRequest) { _, _ in
                        if let vertex = focusedVertex {
                            withAnimation(.easeInOut(duration: 0.16)) { reader.scrollTo("vertex-editor-\(vertex)", anchor: .center) }
                        }
                    }
                    }.frame(maxHeight: 300)
                }.frame(width: 210).disabled(vertexDrag != nil)
            }
            if let accepted = binding.accepted, accepted.sample(matching: panel) == nil && panels.count == 1 {
                Text("Image changed. This draft belongs to the current image; previous labels will be replaced on Apply.").font(.caption).foregroundStyle(NotebookPalette.sputnik)
            }
            if let error { Text(error).foregroundStyle(NotebookPalette.error) }
            if let polygonError { Text(polygonError).font(.caption).foregroundStyle(NotebookPalette.error) }
            if vertices.count >= 3, let pendingError = NotebookImageAnnotations.Shape.polygonError(vertices, width: panel.width, height: panel.height) { Text(pendingError).font(.caption).foregroundStyle(NotebookPalette.error) }
            if snappedLegacyCoordinates { Text("Previous fractional coordinates were snapped to pixels. Review and Apply.").font(.caption).foregroundStyle(NotebookPalette.sputnik) }
            if let accepted = binding.accepted, (accepted.classes ?? []) != definitions { Text("Class schema changed in Board Designer. Review the updated draft and Apply.").font(.caption).foregroundStyle(NotebookPalette.sputnik) }
            HStack {
                Button("Export JSON…") { export() }.disabled(vertexDrag != nil || !vertices.isEmpty || polygonError != nil)
                Text(panels.count > 1 ? "Switching samples saves edits · Discard closes this draft · Apply saves without Run" : "Draw to annotate · Pan to move · Apply saves without Run").font(.caption).foregroundStyle(NotebookPalette.muted)
                Spacer()
                Button("Discard", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("image-annotations-discard")
                Button("Apply") { saving = true; binding.apply(value) { ok in saving = false; if ok { dismiss() } else { error = "Could not apply annotations. Check the current image and try again." } } }
                    .buttonStyle(.borderedProminent).disabled(vertexDrag != nil || !invalidCoordinates.isEmpty || !vertices.isEmpty || polygonError != nil).keyboardShortcut(.defaultAction).accessibilityIdentifier("image-annotations-apply")
            }
        }.padding(20).frame(width: 960, height: 680).background(NotebookPalette.canvas).foregroundStyle(NotebookPalette.ink)
            .disabled(saving || binding.disabled).interactiveDismissDisabled().accessibilityIdentifier("image-annotation-editor")
            .onChange(of: tool) { _, _ in vertices = []; preview = nil; vertexDrag = nil; error = nil }
            .onChange(of: selected) { _, _ in vertexDrag = nil; focusedVertex = nil }
            .onChange(of: selectedShape?.points?.count) { _, _ in focusedVertex = nil }
            .task(id: index) {
                decodedImage = panel.image(maxPixelSize: max(panel.width, panel.height))
                if decodedImage == nil { error = "Image could not be decoded" }
            }
    }
    private func switchSample(to next: Int) {
        guard panels.indices.contains(next), next != index, !saving, vertexDrag == nil, vertices.isEmpty, invalidCoordinates.isEmpty, polygonError == nil else { return }
        if draft.shapes == baseline { loadSample(next); return }
        let saved = value
        saving = true
        binding.apply(saved) { ok in
            saving = false
            if ok { savedSamples[saved.asset] = saved; loadSample(next) }
            else { error = "Could not save this sample. Its draft is kept; switching was cancelled." }
        }
    }
    private func loadSample(_ next: Int) {
        let image = panels[next]
        let accepted = savedSamples[notebookAssetID(image.data)] ?? binding.accepted?.sample(matching: image)
        let previous = accepted?.shapes ?? []
        let definitions = binding.classes ?? accepted?.classes ?? []
        var shapes = previous.map { $0.snapped(width: image.width, height: image.height) }
        snappedLegacyCoordinates = shapes != previous
        for i in shapes.indices {
            shapes[i].classes = (shapes[i].classes ?? []).filter { key in definitions.contains { $0.id == key } }
            shapes[i].attributes = notebookAnnotationAttributes(classes: shapes[i].classes ?? [], values: shapes[i].attributes ?? [:], definitions: definitions)
        }
        index = next; frameClasses = definitions; baseline = previous
        draft = NotebookAnnotationDraft(shapes: shapes); selected = shapes.first?.id
        vertices = []; preview = nil; vertexDrag = nil; focusedVertex = nil; viewport = NotebookImageAnnotationViewport(); panStart = nil
        invalidCoordinates = []; error = nil
    }
    private var classAssignments: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider(); Text("Classes").font(.headline)
            if definitions.isEmpty { Text("Configure allowed classes in Board Designer.").font(.caption).foregroundStyle(NotebookPalette.muted) }
            ForEach(definitions) { definition in
                Toggle(definition.title, isOn: Binding(get: { selectedShape?.classes?.contains(definition.id) == true }, set: { enabled in editSelected { shape in
                    var assigned = shape.classes ?? []; assigned.removeAll { $0 == definition.id }
                    var attributes = shape.attributes ?? [:]; attributes.removeValue(forKey: definition.id)
                    if enabled { assigned.append(definition.id); attributes[definition.id] = Dictionary(uniqueKeysWithValues: definition.attributes.map { ($0.id, $0.defaultValue) }) }
                    shape.classes = assigned; shape.attributes = attributes
                } })).accessibilityIdentifier("image-class-" + definition.id)
                if selectedShape?.classes?.contains(definition.id) == true { ForEach(definition.attributes) { attribute in
                    NotebookAnnotationAttributeField(attribute: attribute, value: Binding(get: { selectedShape?.attributes?[definition.id]?[attribute.id] ?? attribute.defaultValue }, set: { scalar in editSelected { shape in
                        var values = shape.attributes ?? [:]; values[definition.id, default: [:]][attribute.id] = scalar; shape.attributes = values
                    } }), validity: { valid in
                        let key = definition.id + ":" + attribute.id
                        if valid { invalidCoordinates.remove(key) } else { invalidCoordinates.insert(key) }
                    }).id((selected ?? "") + definition.id + attribute.id)
                } }
            }
        }
    }
    private func editSelected(_ action: (inout NotebookImageAnnotations.Shape) -> Void) {
        guard let index = draft.shapes.firstIndex(where: { $0.id == selected }) else { return }
        var shapes = draft.shapes; action(&shapes[index]); shapes[index].updatePolygonBounds(); draft.replace(shapes)
    }
    private var polygonCoordinates: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array((selectedShape?.points ?? []).indices), id: \.self) { index in
                VStack(alignment: .leading, spacing: 8) {
                Text("Vertex \(index + 1)").font(.caption.bold())
                HStack { vertexCoordinate(index, axis: "x"); vertexCoordinate(index, axis: "y") }
                HStack {
                    Button("Insert after") { insertVertex(index) }.disabled((selectedShape?.points?.count ?? 0) >= 512).accessibilityIdentifier("image-vertex-insert-\(index)")
                    Button("Delete vertex") { editSelected { $0.points?.remove(at: index) } }.disabled((selectedShape?.points?.count ?? 0) <= 3).accessibilityIdentifier("image-vertex-delete-\(index)")
                }.controlSize(.small)
                }.padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(focusedVertex == index ? 0.14 : 0)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.orange.opacity(focusedVertex == index ? 1 : 0), lineWidth: 1.5))
                    .id("vertex-editor-\(index)").accessibilityIdentifier("image-vertex-editor-\(index)")
            }
        }
    }
    private func vertexCoordinate(_ index: Int, axis: String) -> some View {
        let key = "vertex-\(index)-\(axis)"
        return HStack {
            Text(axis.uppercased()).font(.caption)
            NotebookAnnotationNumberField(title: "Vertex \(index + 1) \(axis.uppercased())", value: Binding(get: {
                guard let points = selectedShape?.points, points.indices.contains(index) else { return 0 }
                return axis == "x" ? points[index].x : points[index].y
            }, set: { number in
                guard number.isFinite, number.rounded() == number else { return }
                editSelected { shape in
                    guard shape.points?.indices.contains(index) == true else { return }
                    if axis == "x" { shape.points![index].x = max(0, min(Double(panel.width), number)) }
                    else { shape.points![index].y = max(0, min(Double(panel.height), number)) }
                }
            }), integersOnly: true, validity: { valid in if valid { invalidCoordinates.remove(key) } else { invalidCoordinates.insert(key) } })
                .id((selected ?? "") + key).textFieldStyle(.roundedBorder).accessibilityIdentifier("image-" + key)
        }
    }
    private func insertVertex(_ index: Int) {
        guard let points = selectedShape?.points else { return }
        let a = points[index], b = points[(index + 1) % points.count]
        let vertex = NotebookImageAnnotations.Shape.Vertex(x: ((a.x+b.x)/2).rounded(), y: ((a.y+b.y)/2).rounded())
        guard !points.contains(vertex) else { error = "This edge is too short to insert a whole-pixel vertex."; return }
        editSelected { $0.points?.insert(vertex, at: index + 1) }; error = nil
    }
    private func finishPolygon() {
        guard draft.shapes.count < 500, !label.contains("\0"), label.utf8.count <= 128 else { return }
        guard let shape = NotebookImageAnnotations.Shape.polygon(label: label, points: vertices, width: panel.width, height: panel.height) else {
            error = NotebookImageAnnotations.Shape.polygonError(vertices, width: panel.width, height: panel.height); return
        }
        draft.replace(draft.shapes + [shape]); selected = shape.id; vertices = []; error = nil
    }
    private var zoomControls: some View {
        HStack(spacing: 8) {
            Button("−") { zoom(viewport.zoom / 2) }.accessibilityLabel("Zoom out").accessibilityIdentifier("image-zoom-out")
            Button("+") { zoom(viewport.zoom * 2) }.accessibilityLabel("Zoom in").accessibilityIdentifier("image-zoom-in")
            Button("Fit") { viewport = .init() }.accessibilityIdentifier("image-zoom-fit")
            Button("100%") { viewport = viewport.actualSize(canvasSize, width: panel.width, height: panel.height) }.help("One screen point per source pixel")
            Button("Zoom to selection") {
                if let shape = draft.shapes.first(where: { $0.id == selected }) { viewport = viewport.focusing(shape, size: canvasSize, width: panel.width, height: panel.height) }
            }.disabled(selected == nil).accessibilityIdentifier("image-zoom-selection")
            let scale = viewport.imageRect(canvasSize, width: panel.width, height: panel.height).width / Double(panel.width)
            Text(scale.formatted(.percent.precision(.fractionLength(0...1)))).font(.caption.monospacedDigit()).accessibilityIdentifier("image-zoom-level")
            Spacer()
        }.buttonStyle(.bordered).controlSize(.small)
    }
    private func zoom(_ value: Double) { viewport = viewport.zoomed(to: value, size: canvasSize, width: panel.width, height: panel.height) }
    private var canvas: some View {
        GeometryReader { geometry in
            let rect = viewport.imageRect(geometry.size, width: panel.width, height: panel.height)
            ZStack(alignment: .topLeading) {
                if let image = decodedImage {
                    Image(nsImage: image).resizable().interpolation(.none).frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
                }
                Canvas { context, _ in
                    let shapes = draft.shapes.map { shape in vertexDrag?.original.id == shape.id ? vertexDrag!.candidate : shape }
                    for shape in shapes + (preview.map { [$0] } ?? []) {
                        let x = rect.minX + (shape.x + (shape.kind == "point" ? 0.5 : 0)) / Double(panel.width) * rect.width
                        let y = rect.minY + (shape.y + (shape.kind == "point" ? 0.5 : 0)) / Double(panel.height) * rect.height
                        let bounds = shape.kind == "point" ? CGRect(x: x - 4, y: y - 4, width: 8, height: 8) : CGRect(x: x, y: y, width: (shape.width ?? 0) / Double(panel.width) * rect.width, height: (shape.height ?? 0) / Double(panel.height) * rect.height)
                        let path: Path
                        if shape.kind == "polygon" {
                            path = Path { path in
                                for (index, point) in (shape.points ?? []).enumerated() {
                                    let location = CGPoint(x: rect.minX + point.x / Double(panel.width) * rect.width, y: rect.minY + point.y / Double(panel.height) * rect.height)
                                    if index == 0 { path.move(to: location) } else { path.addLine(to: location) }
                                }
                                path.closeSubpath()
                            }
                        } else { path = shape.kind == "point" ? Path(ellipseIn: bounds) : Path(bounds) }
                        let color = shape.id == selected ? Color.orange : NotebookPalette.sputnik
                        context.fill(path, with: .color(color.opacity(0.12))); context.stroke(path, with: .color(color), lineWidth: 2)
                        context.draw(Text(shape.label).font(.caption.bold()).foregroundColor(color), at: CGPoint(x: x + 3, y: max(0, y - 16)), anchor: .topLeading)
                    }
                    if let shape = selectedShape, shape.kind == "polygon", vertices.isEmpty {
                        for (index, point) in (shape.points ?? []).enumerated() {
                            let x = rect.minX + point.x / Double(panel.width) * rect.width, y = rect.minY + point.y / Double(panel.height) * rect.height
                            let handle = Path(ellipseIn: CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
                            context.fill(handle, with: .color(focusedVertex == index ? .orange : .white)); context.stroke(handle, with: .color(.orange), lineWidth: 2)
                        }
                    }
                    var contour = Path()
                    for (index, point) in vertices.enumerated() {
                        let location = CGPoint(x: rect.minX + point.x / Double(panel.width) * rect.width, y: rect.minY + point.y / Double(panel.height) * rect.height)
                        if index == 0 { contour.move(to: location) } else { contour.addLine(to: location) }
                        context.fill(Path(ellipseIn: CGRect(x: location.x - 4, y: location.y - 4, width: 8, height: 8)), with: .color(.orange))
                    }
                    context.stroke(contour, with: .color(.orange), lineWidth: 2)
                }
            }.frame(width: geometry.size.width, height: geometry.size.height).contentShape(Rectangle()).clipped()
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard !saving, !binding.disabled else { return }
                        if vertexDrag == nil, tool != "pan", vertices.isEmpty,
                           let shape = selectedShape, shape.kind == "polygon",
                           let hit = NotebookImageAnnotationViewport.vertexIndex(at: drag.startLocation, points: shape.points ?? [], rect: rect, width: panel.width, height: panel.height) {
                            focusedVertex = hit; vertexRevealRequest += 1
                            vertexDrag = .init(original: shape, vertex: hit, canMove: invalidCoordinates.isEmpty, candidate: shape); preview = nil; error = nil
                        }
                        if var edit = vertexDrag {
                            edit.moved = edit.moved || hypot(drag.translation.width, drag.translation.height) >= 3
                            guard edit.canMove, edit.moved else { vertexDrag = edit; return }
                            let point = NotebookImageAnnotationViewport.sourcePoint(drag.location, rect: rect, width: panel.width, height: panel.height)
                            if let candidate = edit.original.movingVertex(edit.vertex, to: point, width: panel.width, height: panel.height) { edit.candidate = candidate; vertexDrag = edit }
                            return
                        }
                        if tool == "pan" {
                            if panStart == nil { panStart = viewport }
                            viewport = panStart!.panned(drag.translation, size: geometry.size, width: panel.width, height: panel.height)
                        } else if tool != "polygon" { preview = shape(from: drag, rect: rect) }
                    }
                    .onEnded { drag in
                        if let edit = vertexDrag {
                            defer { vertexDrag = nil; preview = nil; panStart = nil }
                            guard !saving, !binding.disabled, edit.canMove,
                                  edit.moved || hypot(drag.translation.width, drag.translation.height) >= 3 else { return }
                            let point = NotebookImageAnnotationViewport.sourcePoint(drag.location, rect: rect, width: panel.width, height: panel.height)
                            guard let candidate = edit.original.movingVertex(edit.vertex, to: point, width: panel.width, height: panel.height) else { return }
                            if let invalid = NotebookImageAnnotations.Shape.polygonError(candidate.points ?? [], width: panel.width, height: panel.height) {
                                error = "Vertex move cancelled. " + invalid
                            } else {
                                var shapes = draft.shapes
                                if let i = shapes.firstIndex(where: { $0.id == edit.original.id }) { shapes[i] = candidate; draft.replace(shapes) }
                                error = nil
                            }
                            return
                        }
                        guard !saving, !binding.disabled else { preview = nil; panStart = nil; return }
                        if tool == "polygon", rect.contains(drag.startLocation), draft.shapes.count < 500 {
                            let point = NotebookImageAnnotationViewport.sourcePoint(drag.location, rect: rect, width: panel.width, height: panel.height)
                            let vertex = NotebookImageAnnotations.Shape.Vertex(x: point.x.rounded(), y: point.y.rounded())
                            if vertices.count >= 3, let first = vertices.first, hypot((point.x-first.x)/Double(panel.width)*rect.width, (point.y-first.y)/Double(panel.height)*rect.height) <= 6 { finishPolygon() }
                            else if vertices.count < 512 { vertices.append(vertex); error = nil }
                        } else if tool != "pan", tool != "polygon", let shape = shape(from: drag, rect: rect), draft.shapes.count < 500 { draft.replace(draft.shapes + [shape]); selected = shape.id }
                        preview = nil; panStart = nil
                    })
                .onAppear { canvasSize = geometry.size }.onChange(of: geometry.size) { _, size in canvasSize = size }
        }.background(NotebookPalette.canvas).frame(minWidth: 450, minHeight: 400)
            .accessibilityElement(children: .ignore).accessibilityLabel("Annotation canvas").accessibilityIdentifier("image-annotation-canvas")
    }
    private func coordinate(_ title: String, property: String) -> some View {
        HStack {
            Text(title).font(.caption)
            NotebookAnnotationNumberField(title: title, value: Binding<Double>(get: {
                guard let shape = draft.shapes.first(where: { $0.id == selected }) else { return 0 }
                switch property { case "x": return shape.x; case "y": return shape.y; case "right": return shape.x + (shape.width ?? 0); default: return shape.y + (shape.height ?? 0) }
            }, set: { number in
                guard number.isFinite, number.rounded() == number, let index = draft.shapes.firstIndex(where: { $0.id == selected }) else { return }
                var shapes = draft.shapes, shape = shapes[index]
                if shape.kind == "rect" {
                    let right = shape.x + (shape.width ?? 1), bottom = shape.y + (shape.height ?? 1)
                    switch property {
                    case "x": shape.x = max(0, min(right - 1, number)); shape.width = right - shape.x
                    case "y": shape.y = max(0, min(bottom - 1, number)); shape.height = bottom - shape.y
                    case "right": shape.width = max(shape.x + 1, min(Double(panel.width), number)) - shape.x
                    default: shape.height = max(shape.y + 1, min(Double(panel.height), number)) - shape.y
                    }
                } else if property == "x" { shape.x = min(Double(panel.width - 1), max(0, number)) }
                else { shape.y = min(Double(panel.height - 1), max(0, number)) }
                shapes[index] = shape; draft.replace(shapes)
            }), integersOnly: true, validity: { valid in if valid { invalidCoordinates.remove(property) } else { invalidCoordinates.insert(property) } })
                .id((selected ?? "") + property).textFieldStyle(.roundedBorder).accessibilityIdentifier("image-coordinate-" + property)
        }
    }
    private func shape(from drag: DragGesture.Value, rect: CGRect) -> NotebookImageAnnotations.Shape? {
        guard rect.contains(drag.startLocation), !label.contains("\0"), label.utf8.count <= 128 else { return nil }
        func point(_ p: CGPoint) -> CGPoint { NotebookImageAnnotationViewport.sourcePoint(p, rect: rect, width: panel.width, height: panel.height) }
        let a = point(drag.startLocation), b = point(drag.location)
        return .drawn(kind: tool, label: label, from: a, to: b, width: panel.width, height: panel.height)
    }
    private func export() {
        let save = NSSavePanel(); save.nameFieldStringValue = "annotations.json"
        guard save.runModal() == .OK, let url = save.url else { return }
        do { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try encoder.encode(value).write(to: url, options: .atomic) }
        catch { self.error = error.localizedDescription }
    }
}
