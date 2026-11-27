import AppKit
import Foundation

private struct NotebookSearchEdit {
    let field: NotebookSearchField
    let source: String
    let formatting: String
}

extension NotebookModel {
    var canReplaceSearch: Bool {
        snapshot != nil && canEdit && !busy && !boardEditorOpen && !search.busy && !search.replacing && search.error.isEmpty && search.replacementVisible
    }
    var replaceableSearchCount: Int {
        search.matches.filter { search.fields[$0.fieldKey]?.isReplaceable == true }.count
    }
    var canReplaceCurrentSearch: Bool {
        guard canReplaceSearch, let match = search.matches[safeSearchIndex: max(0, search.selected)] else { return false }
        return search.fields[match.fieldKey]?.isReplaceable == true
    }

    func replaceSearch(all: Bool = false, backwards: Bool = false) {
        guard canReplaceSearch, !all || search.complete else { return }
        let selected = max(0, search.selected)
        let candidates = all ? search.matches : search.matches[safeSearchIndex: selected].map { [$0] } ?? []
        let matches = candidates.filter { search.fields[$0.fieldKey]?.isReplaceable == true }
        guard !matches.isEmpty else { return }
        let corpus = scopedSearchFields()
        let current = Dictionary(corpus.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        let order = Dictionary(corpus.enumerated().map { ($0.element.key, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let document = documentIdentity
        var edits: [NotebookSearchEdit] = []
        var boards: [String: NotebookBoard] = [:]
        do {
            // Prepare every edit before changing anything. All ranges refer to
            // the same original buffer; apply from the end, including empty hits.
            for (key, hits) in Dictionary(grouping: matches, by: \.fieldKey) {
                guard let field = search.fields[key], field.origin.documentId == document.uuidString,
                      let fresh = current[key], fresh.text.utf16.elementsEqual(field.text.utf16) else {
                    throw NotebookFailure(message: "Match changed. Refresh search before replacing.")
                }
                let hits = hits.sorted { $0.rangeUtf16.start < $1.rangeUtf16.start || ($0.rangeUtf16.start == $1.rangeUtf16.start && $0.rangeUtf16.end < $1.rangeUtf16.end) }
                var end = 0
                for hit in hits {
                    guard hit.replacement != nil, hit.rangeUtf16.start >= end,
                          hit.rangeUtf16.end >= hit.rangeUtf16.start,
                          hit.rangeUtf16.end <= field.text.utf16.count,
                          Range(hit.rangeUtf16.nsRange, in: field.text) != nil else {
                        throw NotebookFailure(message: "Match changed. Refresh search before replacing.")
                    }
                    end = hit.rangeUtf16.end
                }
                var formatting = ""
                if field.origin.kind == "board", field.representation == "source" {
                    formatting = snapshot?.boards?.first { $0.id == field.origin.ownerId }?.allComponents.first { $0.id == field.origin.componentId }?.text_content?.formatting ?? ""
                } else if let tab = snapshot?.tabs.first(where: { $0.id == field.origin.ownerId }),
                          let cell = tab.cells.first(where: { $0.id == field.origin.cellId }), cell.kind == "text" {
                    formatting = self.formatting(for: cell, in: tab)
                }
                let source: String
                if formatting.isEmpty {
                    let value = NSMutableString(string: field.text)
                    for hit in hits.reversed() { value.replaceCharacters(in: hit.rangeUtf16.nsRange, with: hit.replacement!) }
                    source = value as String
                } else {
                    let value = try NSMutableAttributedString(attributedString: RichTextCodec.decode(text: field.text, formatting: formatting))
                    for hit in hits.reversed() { value.replaceCharacters(in: hit.rangeUtf16.nsRange, with: hit.replacement!) }
                    let encoded = try RichTextCodec.encode(value)
                    source = encoded.text; formatting = encoded.formatting
                }
                let edit = NotebookSearchEdit(field: field, source: source, formatting: formatting)
                if field.origin.kind == "board" {
                    guard var board = boards[field.origin.ownerId] ?? snapshot?.boards?.first(where: { $0.id == field.origin.ownerId }) else {
                        throw NotebookFailure(message: "Board changed. Refresh search before replacing.")
                    }
                    try board.applySearchEdit(edit)
                    boards[board.id] = board
                } else { edits.append(edit) }
            }
        } catch { search.error = error.localizedDescription; return }

        search.replacing = true
        search.replacementStatus = ""
        let boardEdits = boards.values.sorted { $0.id < $1.id }
        func finish(_ success: Bool) {
            guard documentIdentity == document else { search.replacing = false; return }
            if success {
                for edit in edits {
                    guard let tab = snapshot?.tabs.first(where: { $0.id == edit.field.origin.ownerId }),
                          let cell = tab.cells.first(where: { $0.id == edit.field.origin.cellId }) else { continue }
                    if cell.kind == "text" { editRichText(edit.source, formatting: edit.formatting, cell: cell, tab: tab) }
                    else { editSource(edit.source, cell: cell, tab: tab) }
                }
                search.replacementStatus = "Replaced \(matches.count) occurrence\(matches.count == 1 ? "" : "s")."
            }
            let failure = success ? nil : error ?? "Could not replace board text. Refresh search and try again."
            // Snapshot observers enqueue their own refresh. Queue this last so
            // the continuation selecting the next occurrence owns the results.
            DispatchQueue.main.async {
                self.search.replacing = false
                self.search.schedule(self.scopedSearchFields(), immediate: true) {
                    if let failure { self.search.error = failure; return }
                    guard success, !all, let replaced = matches.first, !self.search.matches.isEmpty else { return }
                    let empty = replaced.rangeUtf16.start == replaced.rangeUtf16.end
                    let offset = backwards ? replaced.rangeUtf16.start - (empty ? 1 : 0) : replaced.rangeUtf16.start + (replaced.replacement?.utf16.count ?? 0) + (empty ? 1 : 0)
                    let oldOrder = order[replaced.fieldKey] ?? 0
                    let next = self.search.matches.enumerated().filter { _, match in
                        if match.fieldKey == replaced.fieldKey { return backwards ? match.rangeUtf16.end <= offset : match.rangeUtf16.start >= offset }
                        let index = order[match.fieldKey] ?? 0
                        return backwards ? index < oldOrder : index > oldOrder
                    }
                    self.search.selected = backwards ? (next.last?.offset ?? self.search.matches.count - 1) : (next.first?.offset ?? 0)
                    _ = self.revealSearchMatch(self.search.matches[self.search.selected], focus: false)
                }
            }
        }
        func saveBoard(_ index: Int) {
            guard documentIdentity == document else { search.replacing = false; return }
            guard index < boardEdits.count else { finish(true); return }
            do {
                let json = String(decoding: try JSONEncoder().encode(boardEdits[index]), as: UTF8.self)
                perform("save_board", text: json) { success in
                    if success { saveBoard(index + 1) } else { finish(false) }
                }
            } catch { self.error = error.localizedDescription; finish(false) }
        }
        saveBoard(0)
    }
}

private extension Array {
    subscript(safeSearchIndex index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private extension NotebookBoard {
    mutating func applySearchEdit(_ edit: NotebookSearchEdit) throws {
        let origin = edit.field.origin
        guard let id = origin.componentId else { title = edit.source; return }
        let path = origin.panelPath.map { NotebookBoardGridPath(component: $0.componentId, panel: $0.panelId) }
        guard var grid = grid(at: path), let index = grid.components.firstIndex(where: { $0.id == id }) else {
            throw NotebookFailure(message: "Component changed. Refresh search before replacing.")
        }
        var component = grid.components[index]
        if edit.field.representation == "source" {
            component.text_content = .init(source: edit.source, formatting: edit.formatting)
        } else if let panelIndex = component.panels?.firstIndex(where: { "panel.\($0.id).title" == origin.field }) {
            component.panels?[panelIndex].title = edit.source
        } else {
            let data = try JSONEncoder().encode(component)
            let object = try JSONSerialization.jsonObject(with: data)
            let changed = try replacingSearchLabel(object, path: origin.field.split(separator: ".").map(String.init), text: edit.source)
            component = try JSONDecoder().decode(NotebookBoardComponent.self, from: JSONSerialization.data(withJSONObject: changed))
        }
        grid.components[index] = component
        guard updateGrid(grid, at: path) else { throw NotebookFailure(message: "Board changed. Refresh search before replacing.") }
    }
}

private func replacingSearchLabel(_ object: Any, path: [String], text: String) throws -> Any {
    guard let key = path.first else {
        guard object is String else { throw NotebookFailure(message: "Search field is not editable text.") }
        return text
    }
    let tail = Array(path.dropFirst())
    if var object = object as? [String: Any], let child = object[key] {
        object[key] = try replacingSearchLabel(child, path: tail, text: text); return object
    }
    if var array = object as? [Any], let index = Int(key), array.indices.contains(index) {
        array[index] = try replacingSearchLabel(array[index], path: tail, text: text); return array
    }
    throw NotebookFailure(message: "Search field changed. Refresh search before replacing.")
}
