import AppKit
import Foundation
import SwiftUI

private struct BookmarkFixture: Decodable {
    var name: String, source: String, line: Int, edited: String, expectedLine: Int, expectedText: String
}

@main struct NotebookBookmarksTests {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let fixtures = try JSONDecoder().decode([BookmarkFixture].self, from: Data(contentsOf: URL(fileURLWithPath: "tests/fixtures/notebook-bookmarks/anchors.json")))
        for fixture in fixtures {
            let bookmark = NotebookCodeBookmark.at(tab: "sheet:main", cell: "9007199254740993", source: fixture.source, line: fixture.line)
            let updated = bookmark.rebased(from: fixture.source, to: fixture.edited)
            precondition(updated.line == fixture.expectedLine, fixture.name)
            precondition(updated.text == fixture.expectedText, fixture.name)
            precondition((fixture.edited as NSString).substring(with: updated.selection(in: fixture.edited)) == fixture.expectedText, fixture.name)
            let restored = try JSONDecoder().decode(NotebookCodeBookmark.self, from: JSONEncoder().encode(updated))
            precondition(restored == updated)
        }
        let longUnicode = NotebookCodeBookmark.at(tab: "sheet:main", cell: "1", source: String(repeating: "x", count: 239) + "😀", line: 0)
        precondition(longUnicode.text == String(repeating: "x", count: 239))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-bookmarks-\(UUID().uuidString).sputnikbook")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("modules"), withIntermediateDirectories: true)
        let defaultsKey = "sputnik.code-bookmarks.v1:" + root.standardizedFileURL.path
        defer { try? FileManager.default.removeItem(at: root); UserDefaults.standard.removeObject(forKey: defaultsKey) }
        let manifest = ##"{"format":"sputnik-notebook","version":4,"title":"Bookmarks","active_sheet":"main","sheets":[{"id":"main","title":"Main","cells":[{"id":"9007199254740993","kind":"code","source":"head = 1\n# 😀 target\ntail = 2\n","mode":"manual"}]},{"id":"other","title":"Other","cells":[{"id":"1","kind":"code","source":"# other\n","mode":"manual"}]}],"modules":[{"id":"models.reader","path":"modules/reader.spu"}],"auto_imports":[],"inputs":[],"boards":[],"dependencies":[]}"##
        let manifestURL = root.appendingPathComponent("project.json")
        try manifest.write(to: manifestURL, atomically: true, encoding: .utf8)
        try "package models.reader\n# module target\n".write(to: root.appendingPathComponent("modules/reader.spu"), atomically: true, encoding: .utf8)
        let model = NotebookModel(library: NotebookLibrary(defaults: nil, recentProjects: []))
        let opened = await withCheckedContinuation { continuation in model.open(url: root) { continuation.resume(returning: $0) } }
        precondition(opened, model.error ?? "open failed")
        let tab = model.snapshot!.tabs.first { $0.id == "sheet:main" }!, cell = tab.cells[0]
        model.toggleBookmark(line: 1, cell: cell, tab: tab)
        precondition(model.bookmarkLines(cell: cell, tab: tab) == [1])
        model.editSource("intro = 0\nhead = 1\n# 😀 target\ntail = 2\n", cell: cell, tab: tab)
        precondition(model.bookmarks[0].line == 2)
        precondition(model.revealBookmark(model.bookmarks[0]))
        let selection = model.cellNavigation!.selection!
        precondition((selection.source as NSString).substring(with: selection.characters!) == "# 😀 target")
        let module = model.snapshot!.tabs.first { $0.id == "module:models.reader" }!
        model.toggleBookmark(line: 1, cell: module.cells[0], tab: module)
        model.advanceBookmark(1)
        precondition(model.activeTab?.id == tab.id)
        model.advanceBookmark(-1)
        precondition(model.activeTab?.id == module.id)
        precondition(model.runHistory.runs.isEmpty)
        let savedManifest = try String(contentsOf: manifestURL)
        precondition(savedManifest == manifest, "bookmarks must not save or execute code")
        precondition(model.bookmarksModified && model.hasUnsavedChanges)
        // Draft export carries marks while the on-disk baseline remains untouched.
        let exported = try await model.remote.exportSnapshot!()
        let envelope = try JSONSerialization.jsonObject(with: Data(exported.current.utf8)) as! [String: Any]
        let exportedDocument = try JSONSerialization.jsonObject(with: Data((envelope["document"] as! String).utf8)) as! [String: Any]
        precondition((exportedDocument["bookmarks"] as? [Any])?.count == 2)
        precondition(tryData(manifestURL) == Data(manifest.utf8))
        let other = model.snapshot!.tabs.first { $0.id == "sheet:other" }!
        precondition(model.bookmarkLines(cell: other.cells[0], tab: other).isEmpty)
        let saved = await withCheckedContinuation { continuation in model.perform("save_all") { continuation.resume(returning: $0) } }
        precondition(saved, model.error ?? "save failed")
        precondition(!model.bookmarksModified && !model.hasUnsavedChanges)
        let persisted = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as! [String: Any]
        let portableEntries = persisted["bookmarks"] as! [[String: Any]]
        precondition(portableEntries.count == 2 && portableEntries[0]["kind"] as? String == "sheet" && portableEntries[0]["ownerId"] as? String == "main")
        precondition(portableEntries[0]["cellId"] as? String == cell.id && portableEntries[1]["cellId"] == nil)
        precondition(portableEntries.allSatisfy { $0["tab"] == nil && $0["cell"] == nil })
        // Copying to a different path proves that bookmarks travel in the book.
        let copiedRoot = root.deletingLastPathComponent().appendingPathComponent("notebook-bookmarks-copy-\(UUID().uuidString).sputnikbook")
        try FileManager.default.copyItem(at: root, to: copiedRoot)
        defer { try? FileManager.default.removeItem(at: copiedRoot) }
        let restored = NotebookModel(library: NotebookLibrary(defaults: nil, recentProjects: []))
        let reopened = await withCheckedContinuation { continuation in restored.open(url: copiedRoot) { continuation.resume(returning: $0) } }
        precondition(reopened && restored.bookmarks.count == 2 && restored.bookmarks[0].line == 2)
        precondition(restored.revealBookmark(restored.bookmarks[1]) && restored.activeTab?.id == module.id)
        restored.toggleBookmark(line: 1, cell: module.cells[0], tab: module)
        precondition(restored.bookmarks.count == 1)
        restored.removeBookmark(restored.bookmarks[0].id)
        precondition(restored.bookmarks.isEmpty)
        let removed = await withCheckedContinuation { continuation in restored.perform("save", tab: restored.activeTab) { continuation.resume(returning: $0) } }
        precondition(removed && !restored.bookmarksModified)
        let copiedDocument = try JSONSerialization.jsonObject(with: Data(contentsOf: copiedRoot.appendingPathComponent("project.json"))) as! [String: Any]
        precondition((copiedDocument["bookmarks"] as? [Any])?.isEmpty == true, "module Save publishes metadata even without source edits")
        var coreError: UnsafeMutablePointer<CChar>?
        let core = sputnik_notebook_open(copiedRoot.path, 0, "Bookmarks", &coreError)!
        defer { sputnik_notebook_destroy(core); sputnik_notebook_string_free(coreError) }
        precondition(sputnik_notebook_external(core, 1, &coreError) != 0)
        let restoredJSON = String(decoding: try JSONSerialization.data(withJSONObject: persisted), as: UTF8.self)
        precondition(sputnik_notebook_restore_document(core, restoredJSON, &coreError) != 0)
        let restoredSnapshot = sputnik_notebook_snapshot(core, &coreError)!
        defer { sputnik_notebook_string_free(restoredSnapshot) }
        let coreState = try JSONDecoder().decode(NotebookSnapshot.self, from: Data(String(cString: restoredSnapshot).utf8))
        precondition(coreState.bookmarks?.count == 2 && coreState.saved_bookmarks?.isEmpty == true,
                     "remote bookmark restore is a portable draft until local Save")

        // Read the shared web/native schema, preserving arbitrary string IDs.
        let portable = try Data(contentsOf: URL(fileURLWithPath: "tests/fixtures/notebook-bookmarks/portable.json"))
        let portableObject = try JSONSerialization.jsonObject(with: portable) as! [String: Any]
        let fixtureEntries = try JSONDecoder().decode([NotebookCodeBookmark].self, from: JSONSerialization.data(withJSONObject: portableObject["bookmarks"]!))
        precondition(fixtureEntries[0].id == "bookmark_web_cell" && fixtureEntries[1].tab == "module:models.reader")
        let encodedEntries = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fixtureEntries)) as! NSArray
        precondition(encodedEntries.isEqual(to: portableObject["bookmarks"] as! [Any]))
        let fixtureRoot = root.deletingLastPathComponent().appendingPathComponent("notebook-bookmarks-fixture-\(UUID().uuidString).sputnikbook")
        try FileManager.default.createDirectory(at: fixtureRoot.appendingPathComponent("modules"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        try portable.write(to: fixtureRoot.appendingPathComponent("project.json"))
        try "package models.reader\n# module target\n".write(to: fixtureRoot.appendingPathComponent("modules/reader.spu"), atomically: true, encoding: .utf8)
        let fixtureModel = NotebookModel(library: NotebookLibrary(defaults: nil, recentProjects: []))
        let fixtureOpened = await withCheckedContinuation { continuation in fixtureModel.open(url: fixtureRoot) { continuation.resume(returning: $0) } }
        precondition(fixtureOpened && fixtureModel.bookmarks == fixtureEntries)
        let pristineExport = try await fixtureModel.remote.exportSnapshot!()
        precondition(pristineExport.current == pristineExport.disk, "unchanged portable bookmarks keep the original manifest bytes")
        precondition(fixtureModel.revealBookmark(fixtureEntries[0]) && fixtureModel.revealBookmark(fixtureEntries[1]))
        // Legacy local marks are merged once and removed only after a successful Save.
        let legacyKey = "sputnik.code-bookmarks.v1:" + fixtureRoot.standardizedFileURL.path
        let legacy = [["id": UUID().uuidString, "tab": "sheet:main", "cell": cell.id, "line": 0, "text": "head = 1", "before": "", "after": "# 😀 target"]] as [[String: Any]]
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: legacy), forKey: legacyKey)
        defer { UserDefaults.standard.removeObject(forKey: legacyKey) }
        let migrated = await withCheckedContinuation { continuation in fixtureModel.open(url: fixtureRoot) { continuation.resume(returning: $0) } }
        precondition(migrated && fixtureModel.bookmarks.count == 3 && fixtureModel.bookmarksModified)
        let migrationSaved = await withCheckedContinuation { continuation in fixtureModel.perform("save_all") { continuation.resume(returning: $0) } }
        precondition(migrationSaved && UserDefaults.standard.data(forKey: legacyKey) == nil)
        let fixtureSaved = try String(contentsOf: fixtureRoot.appendingPathComponent("project.json"))
        precondition(fixtureSaved.contains("9223372036854775807"), "opaque numeric metadata remains exact")

        // Native shortcuts and gutter use the editor's live caret, including CRLF and emoji.
        let view = FocusTrackingTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 160))
        view.string = "😀\r\ntarget\n"
        view.showsLineNumbers = true
        var toggled: Int?, direction: Int?
        view.onToggleBookmark = { toggled = $0 }
        view.onNavigateBookmark = { direction = $0 }
        view.updateDecorations([])
        view.setSelectedRange(NSRange(location: 4, length: 0))
        view.toggleCodeBookmark(nil)
        precondition(toggled == 1)
        let next = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{F705}", charactersIgnoringModifiers: "\u{F705}", isARepeat: false, keyCode: 120)!
        view.keyDown(with: next)
        precondition(direction == 1)
        await withCheckedContinuation { continuation in model.shutdown { continuation.resume() } }
        await withCheckedContinuation { continuation in restored.shutdown { continuation.resume() } }
        await withCheckedContinuation { continuation in fixtureModel.shutdown { continuation.resume() } }
        print("notebook macOS bookmark tests passed")
    }
    private static func tryData(_ url: URL) -> Data { (try? Data(contentsOf: url)) ?? Data() }
}
