import AppKit
import Combine
import Foundation

struct NotebookSearchOrigin: Codable, Equatable {
    var documentId: String
    var kind: String
    var ownerId: String
    var title: String
    var modulePath: String? = nil
    var cellId: String? = nil
    var cellOrdinal: Int? = nil
    var panelPath: [Panel] = []
    var componentId: String? = nil
    var componentTitle: String? = nil
    var field: String = "source"
    var table: NotebookSearchTableTarget? = nil
    struct Panel: Codable, Equatable { var componentId: String; var panelId: String; var title: String }
    var label: String {
        var parts = ["\(kind.capitalized) · \(title)"]
        if let modulePath { parts.append(modulePath) }
        if let cellId, kind != "module" { parts.append("Cell \(cellOrdinal.map(String.init) ?? cellId) · ID \(cellId)") }
        parts += panelPath.map(\.title)
        if let componentId { parts.append(componentTitle.flatMap { $0.isEmpty ? nil : $0 } ?? componentId) }
        parts.append(table == nil ? field : "Table")
        return parts.joined(separator: " › ")
    }
}
struct NotebookSearchField: Identifiable {
    let key: String
    var origin: NotebookSearchOrigin
    var representation: String
    let text: String
    var provenance: NotebookSearchProvenance? = nil
    var id: String { key }
    var isValue: Bool { ["value", "log", "table"].contains(representation) }
    var isReplaceable: Bool {
        representation == "source" || (origin.kind == "board" && representation == "label" && origin.field != "input.title")
    }
    var label: String { origin.label + (provenance.map { " ← Sheet \($0.sheetId) · Cell \($0.cellId)" + ($0.binding.map { " · \($0)" } ?? "") + ($0.previousRun ? " · Previous run" : $0.stale ? " · Stale" : "") } ?? "") }
}
struct NotebookSearchProvenance {
    var sheetId: String
    var cellId: String
    var binding: String? = nil
    var previousRun = false
    var stale = false
}
struct NotebookSearchRange: Codable, Equatable {
    var start: Int; var end: Int
    var nsRange: NSRange { NSRange(location: start, length: max(0, end - start)) }
}
struct NotebookSearchMatch: Decodable, Identifiable {
    let fieldKey: String
    let rangeUtf16: NotebookSearchRange
    let location: Location
    let snippet: String
    let snippetRangesUtf16: [NotebookSearchRange]
    var replacement: String? = nil
    struct Location: Decodable { let startLine: Int, startColumn: Int, endLine: Int, endColumn: Int }
    var id: String { "\(fieldKey):\(rangeUtf16.start):\(rangeUtf16.end)" }
}
struct NotebookSearchResponse: Decodable {
    var matches: [NotebookSearchMatch]
    var complete: Bool
    var limitReasons: [String]
    var error: String? = nil
    var errorOffsetUtf16: Int? = nil
}
struct NotebookSearchNavigation: Equatable {
    let id = UUID()
    var origin: NotebookSearchOrigin
    var text: String
    var representation: String
    var range: NotebookSearchRange
    var focus = true
    var textReveal: NotebookTextReveal { .init(id: id, text: text, range: range.nsRange, focus: focus) }
}
private final class NotebookSearchJob {
    let control = sputnik_notebook_search_control_create()
    func cancel() { sputnik_notebook_search_cancel(control) }
    deinit { sputnik_notebook_search_control_destroy(control) }
}
final class NotebookSearchController: ObservableObject {
    @Published var query = ""
    @Published var regexp = false
    @Published var matchCase = false
    @Published var wholeWord = false
    @Published var scope = "notebook"
    @Published var code = true
    @Published var text = true
    @Published var values = false
    @Published var replacementVisible = false
    @Published var replacement = ""
    @Published var replacing = false
    @Published var replacementStatus = ""
    @Published private(set) var matches: [NotebookSearchMatch] = []
    @Published private(set) var fields: [String: NotebookSearchField] = [:]
    @Published private(set) var busy = false
    @Published var error = ""
    @Published private(set) var complete = true
    @Published private(set) var limitReasons: [String] = []
    @Published var selected = -1
    @Published var focusRequest = UUID()
    private var generation = 0
    private var job: NotebookSearchJob?
    private var pending: DispatchWorkItem?
    private var pendingSelection: String?
    func cancel() {
        generation += 1; job?.cancel(); job = nil; pending?.cancel(); busy = false; pendingSelection = nil
    }
    func reset() { cancel(); matches = []; fields = [:]; selected = -1; error = ""; replacementStatus = "" }
    func step(_ direction: Int) {
        guard !matches.isEmpty, !busy, !replacing else { return }
        selected = selected < 0 ? (direction < 0 ? matches.count - 1 : 0) : (selected + direction + matches.count) % matches.count
    }
    func schedule(_ corpus: [NotebookSearchField], immediate: Bool = false, preservingSelection: Bool = false, completion: (() -> Void)? = nil) {
        guard !replacing else { return }
        let previous = preservingSelection ? (matches.indices.contains(selected) ? matches[selected].id : pendingSelection) : nil
        cancel()
        pendingSelection = previous
        error = ""; matches = []; selected = -1; complete = true; limitReasons = []
        guard !query.isEmpty else { fields = [:]; return }
        let corpus = corpus.filter { field in field.isValue ? values : field.representation == "source" && field.origin.field == "code" ? code : text }
        fields = Dictionary(corpus.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        var request: [String: Any] = ["query": query, "regexp": regexp, "matchCase": matchCase, "wholeWord": wholeWord,
            "fields": corpus.map { ["key": $0.key, "text": $0.text] }]
        if replacementVisible { request["replacement"] = replacement }
        let own = generation, job = NotebookSearchJob()
        self.job = job; busy = true
        let work = DispatchWorkItem { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                var response: NotebookSearchResponse?
                var message = ""
                do {
                    let data = try JSONSerialization.data(withJSONObject: request)
                    var error: UnsafeMutablePointer<CChar>?
                    let result = sputnik_notebook_search(String(decoding: data, as: UTF8.self), job.control, &error)
                    defer { sputnik_notebook_string_free(result); sputnik_notebook_string_free(error) }
                    guard let result else { throw NotebookFailure(message: error.map { String(cString: $0) } ?? "Search failed") }
                    response = try JSONDecoder().decode(NotebookSearchResponse.self, from: Data(String(cString: result).utf8))
                } catch { message = error.localizedDescription }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == own else { return }
                    self.busy = false; self.job = nil
                    self.matches = response?.matches ?? []
                    self.selected = self.matches.isEmpty ? -1 : 0
                    self.complete = response?.complete ?? false
                    self.limitReasons = response?.limitReasons ?? []
                    self.error = response?.error.map { $0 + (response?.errorOffsetUtf16.map { " · position \($0 + 1)" } ?? "") } ?? message
                    if let previous { self.selected = self.matches.firstIndex { $0.id == previous } ?? self.selected }
                    self.pendingSelection = nil
                    completion?()
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0 : 0.15), execute: work)
    }
}

// Build from the document, never the mounted view tree. IDs retain ancestry;
// display labels and ordinals never serve as navigation addresses.
extension NotebookModel {
    func searchFields() -> [NotebookSearchField] {
        guard let snapshot else { return [] }
        let document = documentIdentity.uuidString
        var fields: [NotebookSearchField] = []
        func add(_ origin: NotebookSearchOrigin, _ representation: String, _ value: String, _ provenance: NotebookSearchProvenance? = nil) {
            guard !value.isEmpty || representation == "source" else { return }
            let keyParts = [origin.kind, origin.ownerId, origin.cellId ?? "", origin.componentId ?? "", origin.field, representation]
            let key = String(decoding: (try? JSONEncoder().encode(keyParts)) ?? Data(), as: UTF8.self)
            fields.append(NotebookSearchField(key: key, origin: origin, representation: representation, text: value, provenance: provenance))
        }
        func rendered(_ source: String, markdown: Bool, variables: [NotebookTextVariable]) -> String {
            let plain = markdown ? (try? AttributedString(markdown: source)).map { String($0.characters) } ?? source : source
            let value = NSMutableString(string: plain)
            let token = try! NSRegularExpression(pattern: #"\{\{([^{}\r\n]+)\}\}"#)
            for match in token.matches(in: plain, range: NSRange(location: 0, length: value.length)).reversed() {
                let name = (plain as NSString).substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let variable = variables.last { $0.name == name }
                let replacement: String
                if let variable {
                    let raw = variable.value.replacingOccurrences(of: "\r\n", with: "\u{2028}").replacingOccurrences(of: "\n", with: "\u{2028}").replacingOccurrences(of: "\r", with: "\u{2028}")
                    let bounded = String(raw.prefix(4096)) + (raw.count > 4096 ? "…" : "")
                    replacement = variable.stale ? "[\(name): \(bounded)]\u{00a0}STALE\u{00a0}" : bounded
                } else { replacement = "[\(name): unavailable]" }
                value.replaceCharacters(in: match.range, with: replacement)
            }
            return value as String
        }
        func addTable(_ json: String, origin: NotebookSearchOrigin) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                  let columns = object["columns"] as? [[String: Any]], let rows = object["rows"] as? [[String: Any]] else { return }
            let version = notebookSearchTableVersion(columns: columns.map { $0["id"] as? String ?? "" }, rows: rows.map { ($0["id"] as? String ?? "", ($0["values"] as? [[String: Any]] ?? []).map { $0["text"] as? String ?? "" }) })
            for column in columns {
                var o = origin; o.field = origin.field + ".table.\(version).column.\(column["id"] as? String ?? "")"
                o.table = .init(snapshot: version, rowID: nil, columnID: column["id"] as? String ?? "", rowNumber: nil)
                add(o, "table", column["title"] as? String ?? "")
            }
            for (index, row) in rows.enumerated() {
                for (column, item) in (row["values"] as? [[String: Any]] ?? []).enumerated() where column < columns.count {
                    var o = origin; o.field = origin.field + ".table.\(version).row.\(row["id"] as? String ?? String(index)).column.\(columns[column]["id"] as? String ?? String(column))"
                    o.table = .init(snapshot: version, rowID: row["id"] as? String ?? String(index), columnID: columns[column]["id"] as? String ?? String(column), rowNumber: index + 1)
                    add(o, "table", item["text"] as? String ?? "")
                }
            }
        }
        for tab in snapshot.tabs {
            for (index, cell) in tab.cells.enumerated() {
                var o = NotebookSearchOrigin(documentId: document, kind: tab.kind, ownerId: tab.id, title: tab.title,
                    modulePath: tab.module_path, cellId: cell.id, cellOrdinal: index + 1, field: cell.kind == "code" ? "code" : "text")
                let source = source(for: cell, in: tab)
                add(o, "source", source)
                if cell.kind == "text" {
                    let plain = rendered(source, markdown: false, variables: textVariables(before: cell, in: tab))
                    if plain != source { add(o, "rendered", plain) }
                }
                let state = presentation(for: cell, in: tab)
                let provenance = NotebookSearchProvenance(sheetId: tab.title, cellId: cell.id, previousRun: state.result?.previous ?? false, stale: state.stale)
                o.field = "result"; if let result = state.result { add(o, "value", result.text, provenance); if let table = result.format?.table_json { addTable(table, origin: o) } }
                o.field = "error"; add(o, "value", cell.error)
                for (n, event) in cell.output.enumerated() { o.field = "log.\(n).\(event.stream)"; add(o, "log", event.text) }
            }
        }
        var boards = snapshot.boards ?? []
        if let draft = searchBoardDraft {
            if let index = boards.firstIndex(where: { $0.id == draft.id }) { boards[index] = draft } else { boards.append(draft) }
        }
        let labelKeys: Set<String> = ["title", "label", "caption", "placeholder", "help", "unit", "x_label", "y_label", "audio_name", "image_series_caption", "transcript"]
        func authored(_ value: Any, path: String, origin: NotebookSearchOrigin) {
            if let object = value as? [String: Any] {
                for key in object.keys.sorted() where key != "panels" && key != "text_content" {
                    if labelKeys.contains(key), let text = object[key] as? String {
                        var o = origin; o.field = path + key; add(o, "label", text)
                    } else if let child = object[key], child is [String: Any] || child is [Any] { authored(child, path: path + key + ".", origin: origin) }
                }
            } else if let array = value as? [Any] { for (i, child) in array.enumerated() { authored(child, path: path + String(i) + ".", origin: origin) } }
        }
        for board in boards {
            let tab = controller(for: board)
            let variables = tab.map { textVariables(in: $0) } ?? []
            let base = NotebookSearchOrigin(documentId: document, kind: "board", ownerId: board.id, title: board.title, field: "title")
            add(base, "label", board.title)
            func walk(_ components: [NotebookBoardComponent], _ panels: [NotebookSearchOrigin.Panel]) {
                for component in components {
                    var o = base; o.panelPath = panels; o.componentId = component.id; o.componentTitle = component.title
                    if let data = try? JSONEncoder().encode(component), let object = try? JSONSerialization.jsonObject(with: data) { authored(object, path: "", origin: o) }
                    if let input = snapshot.inputs?.first(where: { $0.id == component.input }) { o.field = "input.title"; add(o, "label", input.title); o.field = "input.value"; add(o, "value", input.editingText) }
                    if let content = component.text_content {
                        o.field = "text"; add(o, "source", content.source)
                        let plain = rendered(content.source, markdown: component.text_mode == "markdown", variables: variables)
                        if plain != content.source { add(o, "rendered", plain) }
                    }
                    if let cell = tab?.cells.first(where: { $0.id == component.cell }), let tab {
                        let state = presentation(for: cell, in: tab)
                        let provenance = NotebookSearchProvenance(sheetId: tab.title, cellId: cell.id, binding: component.binding, previousRun: state.result?.previous ?? false, stale: state.stale)
                        if ["text", "metric", "result", "log"].contains(component.kind) {
                            o.field = "value"
                            let local = cell.locals.first { $0.name == component.binding && $0.role == "module_cell" && $0.initialized }
                            let raw = (component.binding ?? "").isEmpty ? state.result?.text : local.map { $0.text_value ?? $0.value }
                            let displayed = component.kind == "metric" ? NotebookMetricValue.make(raw, settings: component.settings).text : raw ?? ""
                            add(o, "value", displayed, provenance)
                            if component.kind == "log" { for (i, event) in cell.output.enumerated() { o.field = "log.\(i).\(event.stream)"; add(o, "log", event.text) } }
                        }
                        if ["table", "result"].contains(component.kind), let table = state.result?.format?.table_json { addTable(table, origin: o) }
                        if component.kind == "table" {
                            for panel in state.figures where panel.mime == "application/vnd.sputnik.table+json" && (component.table_id == nil || component.table_id == panel.id) {
                                var tableOrigin = o; tableOrigin.field = "published.\(panel.id ?? "table")"
                                addTable(String(decoding: panel.data, as: UTF8.self), origin: tableOrigin)
                            }
                        }
                        o.field = "error"; add(o, "value", cell.error)
                        for (i, progress) in state.progress.enumerated() { o.field = "progress.\(i)"; add(o, "value", progress.description) }
                    }
                    for panel in component.panels ?? [] {
                        var panelOrigin = o; panelOrigin.field = "panel.\(panel.id).title"; add(panelOrigin, "label", panel.title)
                        walk(panel.components, panels + [.init(componentId: component.id, panelId: panel.id, title: panel.title)])
                    }
                }
            }
            walk(board.components, [])
        }
        return fields
    }
    func scopedSearchFields() -> [NotebookSearchField] {
        let fields = searchFields()
        if search.scope == "notebook" { return fields }
        if let board = searchBoardDraft ?? (boardWindowFocused ? detachedBoard : activeBoard) { return fields.filter { $0.origin.kind == "board" && $0.origin.ownerId == board.id } }
        guard let tab = activeTab else { return [] }
        return fields.filter { $0.origin.ownerId == tab.id && (search.scope != "cell" || $0.origin.cellId == selectedCellID) }
    }
    func startSearch(notebook: Bool, replacing: Bool = false) {
        guard snapshot != nil, !boardEditorOpen, !search.replacing else { return }
        if replacing { search.replacementVisible = true }
        search.scope = notebook ? "notebook" : "page"
        if searchBoardDraft != nil || activeBoard != nil || boardWindowFocused { search.values = true }
        searchVisible = true; search.focusRequest = UUID()
        search.schedule(scopedSearchFields())
    }
}
