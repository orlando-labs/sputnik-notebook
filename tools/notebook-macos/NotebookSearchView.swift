import SwiftUI
import AppKit

struct NotebookSearchView: View {
    @ObservedObject var model: NotebookModel
    @ObservedObject var search: NotebookSearchController
    private enum Field: Hashable { case query, replacement }
    @FocusState private var focused: Field?
    @State private var replacementFocus: Field?
    init(model: NotebookModel) { self.model = model; self.search = model.search }
    private var configuration: String { "\(search.query)|\(search.regexp)|\(search.matchCase)|\(search.wholeWord)|\(search.scope)|\(search.code)|\(search.text)|\(search.values)" }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(search.replacementVisible ? "Replace in Notebook" : "Find in Notebook").font(.headline)
                Spacer()
                Button { model.searchVisible = false; search.cancel() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Close search")
            }
            HStack(spacing: 6) {
                Button { search.replacementVisible.toggle() } label: { Image(systemName: search.replacementVisible ? "chevron.down" : "chevron.right") }
                    .buttonStyle(.plain).help("Toggle Replace")
                    .accessibilityLabel("Toggle Replace").accessibilityIdentifier("notebook-search-toggle-replace")
                TextField("Find text or regular expression…", text: $search.query)
                    .textFieldStyle(.roundedBorder).focused($focused, equals: .query)
                    .accessibilityIdentifier("notebook-search-query")
                    .onSubmit { model.advanceSearch(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1, focus: false) }
            }
            if search.replacementVisible {
                TextField("Replace", text: $search.replacement)
                    .textFieldStyle(.roundedBorder).focused($focused, equals: .replacement)
                    .accessibilityIdentifier("notebook-search-replacement")
                    .onSubmit { replace(backwards: NSApp.currentEvent?.modifierFlags.contains(.shift) == true) }
                    .help(search.regexp ? "Capture groups: $0, $1…$99, ${name}; $$ inserts a dollar sign" : "Replacement text; leave empty to delete matches")
                HStack {
                    Button("Replace") { replace() }
                        .disabled(!model.canReplaceCurrentSearch).help("Replace and find next (Enter in Replace); find previous with Shift+Enter")
                        .accessibilityIdentifier("notebook-search-replace-one")
                    Button("Replace All") { replace(all: true) }
                        .disabled(!model.canReplaceSearch || !search.complete || model.replaceableSearchCount == 0)
                        .help("Replace all editable matches in the selected scope")
                        .accessibilityIdentifier("notebook-search-replace-all")
                }
            }
            HStack(spacing: 8) {
                Toggle("Aa", isOn: $search.matchCase).help("Match case").accessibilityLabel("Match case")
                Toggle("ab", isOn: $search.wholeWord).help("Whole word").accessibilityLabel("Whole word")
                Toggle(".*", isOn: $search.regexp).help("Regular expression (PCRE2)").accessibilityLabel("Regular expression")
            }.toggleStyle(.button)
            Picker("Scope", selection: $search.scope) {
                Text("Cell").tag("cell"); Text("Page").tag("page"); Text("Notebook").tag("notebook")
            }.pickerStyle(.segmented)
            HStack {
                Toggle("Code", isOn: $search.code)
                Toggle("Text", isOn: $search.text)
                Toggle("Values", isOn: $search.values)
            }.font(.caption)
            HStack {
                if search.busy { ProgressView().controlSize(.small); Text("Searching…") }
                else {
                    Text(search.query.isEmpty ? "Enter a search query" : "\(search.selected >= 0 ? "\(search.selected + 1) of " : "")\(search.matches.count)\(search.complete ? "" : "+") matches · \(Set(search.matches.compactMap { search.fields[$0.fieldKey]?.origin.ownerId }).count) sources")
                }
                Spacer()
                Button { model.advanceSearch(-1, focus: false) } label: { Image(systemName: "chevron.up") }.accessibilityLabel("Previous match")
                Button { model.advanceSearch(1, focus: false) } label: { Image(systemName: "chevron.down") }.accessibilityLabel("Next match")
                Button { search.schedule(model.scopedSearchFields(), immediate: true) } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Refresh search values")
            }.font(.caption).buttonStyle(.plain)
            if !search.replacementStatus.isEmpty { Text(search.replacementStatus).font(.caption).foregroundStyle(NotebookPalette.muted) }
            if !search.error.isEmpty { Text(search.error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            if !search.complete && search.error.isEmpty {
                Text("Partial search: \(search.limitReasons.joined(separator: ", ")). Refine the query or scope.")
                    .font(.caption).foregroundStyle(NotebookPalette.muted)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(search.matches.enumerated()), id: \.element.id) { index, match in
                            if let field = search.fields[match.fieldKey] {
                                Button {
                                    focused = nil
                                    search.selected = index
                                    _ = model.revealSearchMatch(match)
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(field.label).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                                        Text(position(field, match)).font(.caption2).foregroundStyle(NotebookPalette.muted)
                                        if search.replacementVisible && !field.isReplaceable { Text("Read-only").font(.caption2).foregroundStyle(NotebookPalette.muted) }
                                        Text(highlight(match.snippet, ranges: match.snippetRangesUtf16))
                                            .font(.system(size: 11, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
                                        .background(search.selected == index ? NotebookPalette.sidebarSelection : .clear, in: RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(.plain).id(match.id)
                                    .accessibilityIdentifier("notebook-search-match-\(index)")
                            }
                        }
                    }
                }
                .onChange(of: search.selected) { if search.matches.indices.contains(search.selected) { proxy.scrollTo(search.matches[search.selected].id, anchor: .center) } }
            }
            if let navigation = model.searchNavigation {
                Divider()
                Text(navigation.origin.label).font(.caption).lineLimit(3)
                ScrollView([.horizontal, .vertical]) {
                    Text(highlight(navigation.text, ranges: [navigation.range])).font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 130)
            }
        }
        .padding(12).frame(minWidth: 300, idealWidth: 350, maxWidth: 380, maxHeight: .infinity)
        .background(NotebookPalette.sidebar)
        .disabled(search.replacing)
        .onAppear { focused = .query }
        .onChange(of: search.focusRequest) { focused = .query }
        .onChange(of: configuration) {
            search.replacementStatus = ""
            // Only search input requests navigation. Background corpus refreshes
            // after source edits must preserve the editor's caret and selection.
            search.schedule(model.scopedSearchFields()) {
                if focused != nil, !model.boardEditorOpen, search.matches.indices.contains(search.selected) {
                    _ = model.revealSearchMatch(search.matches[search.selected], focus: false)
                }
            }
        }
        .onChange(of: search.replacement) { search.replacementStatus = ""; search.schedule(model.scopedSearchFields(), preservingSelection: true) }
        .onChange(of: search.replacementVisible) { search.schedule(model.scopedSearchFields(), preservingSelection: true) }
        .onChange(of: search.replacing) {
            if !search.replacing, let replacementFocus { focused = replacementFocus }
        }
        .onReceive(model.$searchBoardDraft) { _ in DispatchQueue.main.async { if model.searchVisible { search.schedule(model.scopedSearchFields()) } } }
        .onExitCommand { model.searchVisible = false; search.cancel() }
        .accessibilityIdentifier("notebook-search-panel")
    }
    private func replace(all: Bool = false, backwards: Bool = false) {
        replacementFocus = focused
        model.replaceSearch(all: all, backwards: backwards)
    }
    private func highlight(_ text: String, ranges: [NotebookSearchRange]) -> AttributedString {
        if text.isEmpty && ranges.contains(where: { $0.start == 0 && $0.end == 0 }) { return AttributedString("▏") }
        let value = NSMutableAttributedString(string: String(text.prefix(16384)))
        for range in ranges where range.start >= 0 && range.end <= value.length {
            if range.end > range.start { value.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.4), range: range.nsRange) }
            else if range.start < value.length { value.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: NSRange(location: range.start, length: 1)) }
            else { value.append(NSAttributedString(string: "▏")) }
        }
        return AttributedString(value)
    }
    private func position(_ field: NotebookSearchField, _ match: NotebookSearchMatch) -> String {
        if let table = field.origin.table { return (table.rowNumber.map { "Snapshot row \($0) · " } ?? "") + "Column \(table.columnID)" }
        if ["label", "value"].contains(field.representation) && !field.text.contains(where: { $0.isNewline }) { return "\(field.representation) · \(field.origin.field)" }
        return "\(field.representation) · Line \(match.location.startLine), column \(match.location.startColumn)"
    }
}
