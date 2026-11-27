# Code bookmarks

Swift and web notebooks support line bookmarks in code cells and modules.

* Click a line's gutter to add or remove its bookmark.
* Use **⌘F2** on macOS or **Ctrl/⌘F2** in the web editor to toggle the current line.
* Use **F2** and **Shift F2** to move through bookmarks across sheets and modules.
* Open **Bookmarks** in the native toolbar/menu or the web sidebar to see source
  excerpts, jump directly to an entry, or remove it. The web editor also provides
  a **Bookmark line** button for keyboards without function keys.

Navigation opens the current source draft, expands a collapsed cell, scrolls to
the bookmarked line and selects it. It does not save source or execute code.

Bookmarks retain stable tab/module and cell IDs, a zero-based line, and up to
240 UTF-16 units of the line and its immediate neighbors. During editing,
unchanged line prefixes and suffixes move anchors with insertions/deletions;
matching text inside the changed block handles moved lines. Editing a marked
line updates its excerpt. A deleted line falls back to the closest surviving
line; bookmarks that merge onto the same line are deduplicated. On reopening,
line text and neighboring context help locate anchors after external changes.
Repeated code and wholly rewritten source can only be resolved approximately.

Bookmarks are stored in the optional root `bookmarks` array in `project.json`.
Both clients read and write the same representation. Each entry contains a
string `id`, `kind` (`sheet` or `module`), `ownerId` (the sheet or module ID),
optional `cellId` (code cells only), `line`, `text`, `before` and `after`.
Cell IDs remain decimal strings; module editor cells have no portable identity.
Existing notebook versions remain supported because this uses preserved root
metadata and requires no schema version increase.

Adding, removing or rebasing a bookmark marks the notebook as changed. Use
**Save** / **Save All** in Swift or **Save notebook** in the web app to persist
it alongside the document. A native module Save also saves bookmark metadata.
Draft exports include current bookmarks without saving source to disk. Copies,
archive exports/imports and remote sync retain the same entries, so reopening
the notebook in either client shows its saved bookmarks without browser or Mac
settings. Navigation and code execution never implicitly execute bookmarked
source. Missing targets remain visible as unavailable entries that can be
removed. Each notebook supports up to 2000 bookmarks. Web viewers may navigate
saved bookmarks; editing them requires notebook write access.

On opening an older notebook, each client merges its previous local bookmarks
into the portable document draft. Existing IDs and target/line pairs are
deduplicated. The previous `UserDefaults` / `localStorage` records are removed
only after a successful notebook Save, so a failed save keeps the old marks.

Both implementations use the shared cases in
`tests/fixtures/notebook-bookmarks/anchors.json`, including Unicode, CRLF, empty
buffers, repeated lines, insertions and deletions. Native integration coverage
is available through `make test-notebook-bookmarks`; web coverage is in
`frontend/test/bookmarks.spec.ts` (run from `apps/notebook-web/frontend` with
`npx playwright test test/bookmarks.spec.ts`).

`tests/fixtures/notebook-bookmarks/portable.json` defines the shared notebook
representation, including a cell ID above JavaScript's exact integer range and
string bookmark IDs created by either client. Integration tests verify native
copy/reopen, draft export, module Save, archive transfer to a clean browser
context, legacy migration, and preservation of unrelated numeric metadata.
