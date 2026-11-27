import AppKit
import Foundation
import SwiftUI

@main struct NotebookSearchTests {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-search-\(UUID().uuidString).sputnikbook")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("modules"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = #"{"format":"sputnik-notebook","version":2,"title":"Search tests","active_sheet":"main","sheets":[{"id":"main","title":"Same title","cells":[{"id":"9007199254740993","kind":"code","source":"raise ValueError(\"never execute\")\n","mode":"manual"}]},{"id":"other","title":"Same title","cells":[{"id":"1","kind":"code","source":"answer = 42\n","mode":"manual"}]}],"modules":[{"id":"models.reader","path":"modules/reader.spu"}],"auto_imports":[],"inputs":[],"boards":[{"id":"dashboard","title":"Dashboard","sheet":"main","columns":1,"rows":[{"id":"r"}],"components":[{"id":"tabs","kind":"tabs","title":"Workspace","row":"r","span":12,"panels":[{"id":"one","title":"First","rows":[],"components":[]},{"id":"two","title":"Hidden panel","rows":[{"id":"inside"}],"components":[{"id":"note","kind":"rich_text","title":"Explanation","row":"inside","span":12,"text_content":{"source":"needle in inactive panel"}}]}]}]}]}"#
        let manifestURL = root.appendingPathComponent("project.json")
        try manifest.write(to: manifestURL, atomically: true, encoding: .utf8)
        try "package models.reader\n# module needle\n".write(to: root.appendingPathComponent("modules/reader.spu"), atomically: true, encoding: .utf8)
        let model = NotebookModel(library: NotebookLibrary(defaults: nil, recentProjects: []))
        let opened = await withCheckedContinuation { continuation in model.open(url: root) { continuation.resume(returning: $0) } }
        precondition(opened, model.error ?? "open failed")
        let tab = model.snapshot!.tabs.first { $0.id == "sheet:main" }!, cell = tab.cells[0]
        model.editSource("😀я\r\nα = 42\nneedle", cell: cell, tab: tab)
        model.search.query = "needle"; model.search.regexp = true
        model.search.schedule(model.searchFields(), immediate: true)
        try await wait { !model.search.busy }
        precondition(model.search.matches.count == 3)
        let sourceMatch = model.search.matches.first { model.search.fields[$0.fieldKey]?.origin.cellId == cell.id }!
        let sourceOrigin = model.search.fields[sourceMatch.fieldKey]!.origin
        precondition(sourceOrigin.title == "Same title" && sourceOrigin.cellOrdinal == 1 && sourceOrigin.cellId == "9007199254740993")
        precondition(model.revealSearchMatch(sourceMatch))
        precondition(model.activeTab?.id == tab.id && model.selectedCellID == cell.id)
        precondition(model.cellNavigation?.selection?.characters == sourceMatch.rangeUtf16.nsRange)
        precondition(model.cellNavigation?.selection?.source == "😀я\r\nα = 42\nneedle")
        let moduleMatch = model.search.matches.first { model.search.fields[$0.fieldKey]?.origin.kind == "module" }!
        precondition(model.search.fields[moduleMatch.fieldKey]?.origin.modulePath == "modules/reader.spu")
        precondition(model.revealSearchMatch(moduleMatch) && model.activeTab?.id == "module:models.reader")
        let boardMatch = model.search.matches.first { model.search.fields[$0.fieldKey]?.origin.componentId == "note" }!
        precondition(model.revealSearchMatch(boardMatch) && model.activeBoard?.id == "dashboard")
        precondition(model.searchNavigation?.origin.panelPath == [.init(componentId: "tabs", panelId: "two", title: "Hidden panel")])
        precondition(model.searchNavigation?.origin.componentId == "note")
        var designerDraft = model.snapshot!.boards![0]
        designerDraft.id = "unsaved_board"; designerDraft.title = "Unsaved designer"
        model.searchBoardDraft = designerDraft; model.search.scope = "page"
        let draftFields = model.scopedSearchFields()
        precondition(!draftFields.isEmpty && draftFields.allSatisfy { $0.origin.ownerId == "unsaved_board" }, "Find in a new designer targets its draft, not the page behind it")
        model.searchBoardDraft = nil; model.search.scope = "notebook"
        precondition(model.source(for: cell, in: tab) == "😀я\r\nα = 42\nneedle")
        let savedManifest = try String(contentsOf: manifestURL)
        precondition(savedManifest == manifest, "navigation must not save drafts")
        precondition(model.runHistory.runs.isEmpty, "search must not run code")
        // The old source range must be rejected after a draft edit.
        model.editSource("different", cell: cell, tab: tab)
        precondition(!model.revealSearchMatch(sourceMatch))
        model.search.query = "["; model.search.regexp = true; model.search.schedule(model.searchFields(), immediate: true)
        try await wait { !model.search.busy }
        precondition(!model.search.error.isEmpty && model.search.matches.isEmpty)
        model.editSource("", cell: cell, tab: tab)
        let empty = model.searchFields().first { $0.origin.cellId == cell.id && $0.origin.ownerId == tab.id && $0.origin.field == "code" }!
        model.search.query = "^$"; model.search.schedule([empty], immediate: true)
        try await wait { !model.search.busy }
        precondition(model.search.matches.count == 1 && model.search.matches[0].rangeUtf16 == .init(start: 0, end: 0), "empty code buffers participate in regexp search")
        let view = FocusTrackingTextView(frame: .zero)
        view.string = "😀я\r\nα = 42\nneedle"
        precondition(view.revealCharacters(sourceMatch.rangeUtf16.nsRange))
        precondition((view.string as NSString).substring(with: view.selectedRange()) == "needle")
        model.editSource("# draft\r\nprint(\"😀\")\n", cell: cell, tab: tab)
        let output = NotebookOutput(stream: "stdout", text: "😀\n", source_file: "<isputnik-cell-\(cell.id)>", source_line: 2)
        let outputSource = model.outputSource(output, in: tab)!
        precondition(outputSource.range.start_line == 1 && outputSource.label == "Cell 01:2")
        model.showOutputSource(outputSource)
        try await wait("output cell selection") { model.cellNavigation?.selection?.source == outputSource.source }
        precondition(model.cellNavigation?.selection?.range.start_line == 1, "output links select the current cell draft without saving it")
        let moduleOutput = NotebookOutput(stream: "stderr", text: "warning\n", source_file: "/remote/private/book/modules/reader.spu", source_line: 2)
        let moduleSource = model.outputSource(moduleOutput, in: tab)!
        precondition(moduleSource.tab.id == "module:models.reader" && moduleSource.label == "modules/reader.spu:2")
        model.showOutputSource(moduleSource)
        try await wait("output module selection") { model.activeTab?.id == moduleSource.tab.id && model.cellNavigation?.selection?.range.start_line == 1 }
        precondition(model.outputSource(NotebookOutput(stream: "stdout", text: "", source_file: "<isputnik-cell-\(cell.id)>", source_line: 0), in: tab) == nil)
        precondition(model.outputSource(NotebookOutput(stream: "stdout", text: "", source_file: "/private/unknown.s", source_line: 1), in: tab) == nil)
        precondition(model.outputSource(NotebookOutput(stream: "stdout", text: "", source_file: "modules/reader.spu", source_line: 999), in: tab) == nil)
        let manifestAfterOutputNavigation = try String(contentsOf: manifestURL)
        precondition(manifestAfterOutputNavigation == manifest, "output navigation must not save drafts or run code")
        for (text, display) in [("line\n", "line"), ("line\r\n", "line"), ("line\r", "line"), ("line\n\n", "line\n"), ("\n", ""), ("", "")] {
            precondition(NotebookOutput.displayText(text) == display, "only the final line ending is hidden")
        }
        let withNewline = NSHostingView(rootView: NotebookConsoleView(model: model, output: [output], tab: tab).frame(width: 640))
        let withoutNewline = NSHostingView(rootView: NotebookConsoleView(model: model, output: [NotebookOutput(stream: "stdout", text: "😀", source_file: output.source_file, source_line: 2)], tab: tab).frame(width: 640))
        precondition(abs(withNewline.fittingSize.height - withoutNewline.fittingSize.height) < 1, "a final newline must not increase tile height")
        let console = NSHostingView(rootView: NotebookConsoleView(model: model, output: [output, NotebookOutput(stream: "stderr", text: "warning\n")], tab: tab, combined: true))
        let sourceWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        sourceWindow.contentView = console
        console.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 100_000_000)
        console.layoutSubtreeIfNeeded()
        func combinedText(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.accessibilityLabel() == "Combined cell output" { return text }
            return view.subviews.lazy.compactMap(combinedText).first
        }
        let textView = combinedText(console)!
        precondition(textView.isSelectable && !textView.isEditable && textView.string == "😀\nwarning")
        textView.setSelectedRange(NSRange(location: 0, length: 5))
        precondition((textView.string as NSString).substring(with: textView.selectedRange()) == "😀\nwa", "one selectable text surface spans stdout and stderr")
        try await replacements(model, tab: tab, cell: cell)
        try await editingAfterSearch(model, tab: tab, cell: cell)
        let moduleTab = model.snapshot!.tabs.first { $0.kind == "module" }!
        try await editingAfterSearch(model, tab: moduleTab, cell: moduleTab.cells[0])
        await withCheckedContinuation { continuation in model.shutdown { continuation.resume() } }
        print("PASS notebook search: regexp, origins, UTF-16 navigation, editing focus, replace one/all, formatting, scopes and stale edits")
    }
    @MainActor static func editingAfterSearch(_ model: NotebookModel, tab: NotebookTab, cell: NotebookCell) async throws {
        let original = model.source(for: cell, in: tab)
        let source = "publish_images(\"cam-evolution\", frames, caption: \"before/after\")\n"
        model.searchVisible = false
        model.editSource(source, cell: cell, tab: tab)
        model.search.query = "cam-evolution"; model.search.regexp = false
        model.search.replacementVisible = false
        model.search.scope = "notebook"; model.searchVisible = true
        model.search.schedule(model.scopedSearchFields(), immediate: true)
        try await wait { !model.search.busy }
        precondition(model.revealSearchMatch(model.search.matches[0], focus: false))
        let host = NSHostingView(rootView: NotebookView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 850),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer {
            window.contentView = nil; window.close(); model.searchVisible = false
            model.editSource(original, cell: cell, tab: tab)
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 100_000_000)
        model.search.schedule(model.scopedSearchFields(), immediate: true)
        try await wait { !model.search.busy }
        func editor(in view: NSView) -> FocusTrackingTextView? {
            if let text = view as? FocusTrackingTextView { return text }
            return view.subviews.lazy.compactMap { editor(in: $0) }.first
        }
        precondition(model.search.matches.count == 1)
        let match = model.search.matches[0]
        func queryInput(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, field.stringValue == model.search.query { return field }
            return view.subviews.lazy.compactMap { queryInput(in: $0) }.first
        }
        func scrollViews(in view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap { scrollViews(in: $0) }
        }
        host.layoutSubtreeIfNeeded()
        let field = queryInput(in: host)!
        let queryFrame = field.convert(field.bounds, to: host)
        // SwiftUI's accessibility tree is lazy in a headless process. Find the
        // results' native scroll view below the query and send real mouse events.
        let results = scrollViews(in: host).filter { scroll in
            let rect = scroll.convert(scroll.bounds, to: host)
            return rect.minX < queryFrame.midX && rect.maxX > queryFrame.midX &&
                (host.isFlipped ? rect.minY > queryFrame.maxY : rect.maxY < queryFrame.minY)
        }.sorted {
            let a = $0.convert($0.bounds, to: host), b = $1.convert($1.bounds, to: host)
            return host.isFlipped ? a.minY < b.minY : a.maxY > b.maxY
        }.first!
        let clip = results.contentView
        let point = clip.convert(NSPoint(x: clip.bounds.minX + 20,
                                         y: clip.isFlipped ? clip.bounds.minY + 20 : clip.bounds.maxY - 20), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                                          pressure: type == .leftMouseDown ? 1 : 0)!
            window.sendEvent(event)
        }
        try await wait("search result editor focus") {
            guard let textView = editor(in: host) else { return false }
            return window.firstResponder === textView && textView.selectedRange() == match.rangeUtf16.nsRange
        }
        let textView = editor(in: host)!
        let caret = NSMaxRange((source as NSString).range(of: "\"before/after\""))
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        func type(_ characters: String, keyCode: UInt16) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, characters: characters,
                                        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!
            window.sendEvent(event)
        }
        type(",", keyCode: 43)
        let withComma = (source as NSString).replacingCharacters(in: NSRange(location: caret, length: 0), with: ",")
        precondition(textView.string == withComma)
        try await wait { !model.search.busy }
        // Let SwiftUI apply the search completion and any queued selection request.
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(window.firstResponder === textView, "search refresh must keep editor focus")
        precondition(textView.selectedRange() == NSRange(location: caret + 1, length: 0),
                     "search refresh must not reselect a match while editing")
        type(" ", keyCode: 49)
        try await wait { !model.search.busy }
        try await Task.sleep(nanoseconds: 100_000_000)
        let withSpace = (source as NSString).replacingCharacters(in: NSRange(location: caret, length: 0), with: ", ")
        precondition(textView.string == withSpace && model.source(for: cell, in: tab) == textView.string,
                     "Space after search navigation must insert at the caret without erasing the match")
        precondition(textView.selectedRange() == NSRange(location: caret + 2, length: 0))
        model.search.selected = model.search.matches.firstIndex { $0.fieldKey == match.fieldKey }! - 1
        model.advanceSearch(1)
        try await wait("explicit search navigation") { textView.selectedRange() == match.rangeUtf16.nsRange }
        precondition(window.makeFirstResponder(queryInput(in: host)!))
        model.search.query = "before/after"
        let queryRange = (textView.string as NSString).range(of: "before/after")
        try await wait("query edit navigation") {
            model.searchNavigation?.range.nsRange == queryRange && textView.selectedRange() == queryRange
        }
        precondition(window.firstResponder !== textView, "query edits reveal results without taking search input focus")
    }
    @MainActor static func replacements(_ model: NotebookModel, tab: NotebookTab, cell: NotebookCell) async throws {
        func find(_ query: String, replacement: String, scope: String = "cell", regexp: Bool = false) async throws {
            model.search.query = query; model.search.replacement = replacement; model.search.scope = scope; model.search.regexp = regexp
            model.search.replacementVisible = true
            model.search.schedule(model.scopedSearchFields(), immediate: true)
            try await wait { !model.search.busy }
            precondition(model.search.error.isEmpty, model.search.error)
        }
        model.searchVisible = false
        model.editSource("😀 needle needle\r\nneedle", cell: cell, tab: tab)
        try await find("needle", replacement: "next", scope: "notebook")
        let first = model.search.matches.first { model.search.fields[$0.fieldKey]?.origin.ownerId == tab.id && model.search.fields[$0.fieldKey]?.origin.cellId == cell.id }!
        precondition(model.revealSearchMatch(first, focus: false))
        try await find("needle", replacement: "next")
        precondition(model.search.matches.count == 3)
        model.advanceSearch(-1, focus: false)
        precondition(model.search.selected == 2, "previous from a fresh query selects the last match")
        model.advanceSearch(1, focus: false)
        precondition(model.search.selected == 0, "navigation wraps to the first match")
        model.replaceSearch()
        try await wait { !model.search.replacing && !model.search.busy }
        precondition(model.source(for: cell, in: tab) == "😀 next needle\r\nneedle")
        precondition(model.search.selected == 0 && model.searchNavigation?.range == model.search.matches[0].rangeUtf16, "replace selects the next occurrence")
        model.advanceSearch(-1, focus: false)
        model.replaceSearch(backwards: true)
        try await wait { !model.search.replacing && !model.search.busy }
        precondition(model.source(for: cell, in: tab) == "😀 next needle\r\nnext")
        precondition(model.search.selected == 0, "replace backwards selects the previous occurrence")
        try await find("needle", replacement: "")
        model.replaceSearch(all: true)
        try await wait { !model.search.replacing && !model.search.busy }
        precondition(model.source(for: cell, in: tab) == "😀 next \r\nnext" && model.search.matches.isEmpty)
        model.editSource("needle1 needle2", cell: cell, tab: tab)
        try await find("(?<word>needle)([0-9])", replacement: "${word}:$2", regexp: true)
        model.replaceSearch(all: true)
        try await wait { !model.search.replacing && !model.search.busy }
        precondition(model.source(for: cell, in: tab) == "needle:1 needle:2")
        model.editSource("needle needle", cell: cell, tab: tab)
        try await find("needle", replacement: "needle+")
        model.replaceSearch()
        try await wait { !model.search.replacing && !model.search.busy }
        precondition(model.source(for: cell, in: tab) == "needle+ needle" && model.search.selected == 1, "replacement text matching the query must not trap replace at the same occurrence")
        model.search.replacement = "changed"
        model.search.schedule(model.scopedSearchFields(), immediate: true, preservingSelection: true)
        model.search.replacement = "changed again"
        model.search.schedule(model.scopedSearchFields(), immediate: true, preservingSelection: true)
        try await wait { !model.search.busy }
        precondition(model.search.selected == 1, "rapid replacement edits retain the current occurrence across cancelled requests")
        model.editSource("newer buffer", cell: cell, tab: tab)
        model.replaceSearch(all: true)
        precondition(!model.search.error.isEmpty && model.source(for: cell, in: tab) == "newer buffer", "stale offsets cannot edit a changed buffer")
        model.editSource("😀", cell: cell, tab: tab)
        try await find("(?=😀)", replacement: "x", regexp: true)
        model.replaceSearch(all: true)
        try await wait { !model.search.replacing && !model.search.busy }
        precondition(model.source(for: cell, in: tab) == "x😀", "zero-length replacement uses original UTF-16 coordinates")
        let many = String(repeating: "a", count: 10001)
        model.editSource(many, cell: cell, tab: tab)
        try await find("a", replacement: "b")
        precondition(!model.search.complete, "fixture exceeds the matcher result limit")
        model.replaceSearch(all: true)
        precondition(model.source(for: cell, in: tab) == many && !model.search.replacing, "Replace All never edits partial search results")
        model.editSource("x😀", cell: cell, tab: tab)

        // Board edits address hidden nested components by ID and preserve rich formatting.
        var board = model.snapshot!.boards![0]
        let rich = NSMutableAttributedString(string: "needle bold")
        rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 15), range: NSRange(location: 0, length: rich.length))
        let formatted = try RichTextCodec.encode(rich)
        board.components[0].panels![1].components[0].text_content = .init(source: formatted.text, formatting: formatted.formatting)
        let saved = await withCheckedContinuation { continuation in model.saveBoard(board) { continuation.resume(returning: $0) } }
        precondition(saved, model.error ?? "save board failed")
        try await find("needle", replacement: "replacement", scope: "page")
        precondition(model.search.matches.count == 1)
        model.replaceSearch(all: true)
        try await wait { !model.search.replacing && !model.search.busy }
        let content = model.snapshot!.boards![0].allComponents.first { $0.id == "note" }!.text_content!
        precondition(content.source == "replacement bold")
        let decoded = try RichTextCodec.decode(text: content.source, formatting: content.formatting)
        let font = decoded.attribute(.font, at: decoded.length - 1, effectiveRange: nil) as! NSFont
        precondition(NSFontManager.shared.traits(of: font).contains(.boldFontMask), "replacement preserves formatting after changed ranges")
        try await find("Explanation", replacement: "Details", scope: "page")
        model.replaceSearch(all: true)
        try await wait { !model.search.replacing && !model.search.busy }
        precondition(model.snapshot!.boards![0].allComponents.first { $0.id == "note" }?.title == "Details")
        model.editSource("needle needle", cell: cell, tab: tab)
        let other = model.snapshot!.tabs.first { $0.id == "sheet:other" }!
        model.editSource("needle", cell: other.cells[0], tab: other)
        try await find("needle", replacement: "global", scope: "notebook")
        precondition(model.search.matches.count == 4, "global replacement includes another sheet and a closed module")
        model.replaceSearch(all: true)
        try await wait { !model.search.replacing && !model.search.busy }
        precondition(model.source(for: cell, in: tab) == "global global")
        precondition(model.source(for: other.cells[0], in: other) == "global")
        let module = model.snapshot!.tabs.first { $0.kind == "module" }!
        precondition(model.source(for: module.cells[0], in: module).contains("module global"))
        precondition(model.runHistory.runs.isEmpty, "replacement must never execute code")
        model.boardEditorOpen = true; model.searchVisible = false
        model.startSearch(notebook: true, replacing: true)
        precondition(!model.searchVisible && !model.canReplaceSearch, "the form designer does not open the notebook search panel")
        model.boardEditorOpen = false
    }
    @MainActor static func wait(_ label: String = "search", _ predicate: () -> Bool) async throws {
        for _ in 0..<500 { if predicate() { return }; try await Task.sleep(nanoseconds: 10_000_000) }
        preconditionFailure(label + " timed out")
    }
}
