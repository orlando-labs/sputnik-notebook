# Sputnik Notebook for macOS — first native host

The first GUI is a **native SwiftUI/AppKit application**, not a browser or an
Electron wrapper. `NSTextView` supplies syntax-colored source editing, rich-text
blocks, selection, clipboard, native undo and two-space Tab insertion in code.
The compiled C++ notebook
host owns source and immutable presentation through a small C ABI. All code
execution runs in separate worker processes by default.
This is an opt-in development app, not a signed/notarized public release.

## Build and launch

Requires macOS 14+, Xcode Command Line Tools with Swift, and OpenSSL **3.x**
development libraries. The native package currently assembles the build
machine's architecture; it is not a universal binary.

```sh
make -j4 notebook-macos
open "build/Sputnik Notebook.app"
open -a "build/Sputnik Notebook.app" tools/notebook-macos/Samples/Welcome.sputnikbook
open -a "build/Sputnik Notebook.app" "tools/notebook-macos/Samples/Rich Text.sputnikbook"
make test-notebook-macos
```

### Build identity

Each macOS build embeds an immutable `sputnik.notebook.build.v1` identity in its
UI executable: Notebook SemVer and bundle build number from `Info.plist`, exact
Sputnik language/VM SemVer from `runtime/version.h`, full commits and source
cleanliness for both repositories, build channel/ID, and SHA-256 of the producing
compiler executable. The compiler's `--version` must match the runtime headers.
Dirty checkouts are explicitly marked; a commit alone does not identify their
uncommitted changes. The compiler fingerprint additionally identifies the actual
compiler bytes used to build native packages, before bundle relocation/signing.

**Sputnik Notebook → About Sputnik Notebook** displays the versions, build label
and full commits, with uncommitted-change or unknown-source-state markers.
This works for both `.app` and direct executable launches, without reading Git
or running a compiler when the About panel opens. `SputnikNotebook --build-info`
prints the embedded JSON and exits without starting AppKit.

```sh
make -j4 notebook-macos NOTEBOOK_BUILD_CHANNEL=nightly NOTEBOOK_BUILD_ID=2026-11-01.42
make -j4 notebook-macos NOTEBOOK_BUILD_CHANNEL=daily NOTEBOOK_BUILD_ID=2026-11-01
make -j4 notebook-macos NOTEBOOK_BUILD_CHANNEL=release
make test-notebook-build-info
```

The default channel is `development`; the optional build ID accepts letters,
digits, dots, underscores, plus and minus. Channel/ID and Git changes are checked
on every build. Unchanged metadata preserves its timestamp for incremental builds.
There is no automatic wall-clock timestamp in the identity.

Packaging exports the compiled identity to `Contents/Resources/build-info.json`
and sets the bundle version fields from it. It verifies the producing compiler's
fingerprint before relocating/signing the bundled tools. Repackaging cannot
silently associate an existing UI binary with a different compiler or current
Git revision. A runtime update requires a new Notebook release; release numbers
of Notebook and Sputnik remain independent.

Source archives without Git still record exact SemVer; their revision and
cleanliness are `null`. CI can supply full original commits through
`NOTEBOOK_SOURCE_REVISION` and `SPUTNIK_SOURCE_REVISION`. A supplied commit must
agree with HEAD when Git is present. Nightly/daily builds require the Sputnik
commit; an archive must provide `SPUTNIK_SOURCE_REVISION`. Cleanliness remains
unknown for archives even with a supplied commit.

### Navigation and live presentation updates

Opening or creating a notebook immediately displays an animated activity card
over the welcome screen or previous notebook. It names the notebook, shows elapsed
time, and follows the actual file reading, saved-result restoration, decoding and
workspace preparation stages. The indicator is indeterminate: these operations
do not expose a reliable work total. The previous notebook stays protected until
the replacement is fully loaded; failures dismiss the indicator and preserve its
drafts. Opening remains inert and never executes notebook code.

The multi-tab host loads its module-source snapshot once and supplies it to each
sheet, rather than repeatedly rereading the same modules and project manifest.
Saved image inputs and previous results still load when opening the notebook.
`make test-notebook-opening` verifies loading-state lifecycle and failure recovery,
the native activity card, and the shared module-source snapshot. For phase timings,
run `build/notebook_macos_model_tests --opening-benchmark /path/to/copy.sputnikbook`.
To verify the indicator inside the full workspace against a large saved notebook,
run `build/notebook_macos_board_layout_tests --opening-project /path/to/copy.sputnikbook --output /existing/output/directory`.
This opens the supplied copy without executing it and captures the loading and
loaded workspace states.

Sheet selection updates the local selection immediately, including while a worker
is running. A lightweight `select` command follows on the serial owner queue; it
does not submit source drafts, enter global busy state, or request a document
snapshot. The next edit/save/execution operation submits pending drafts through
the existing command path. An editor buffer that cannot be represented still
blocks navigation. Board selection is also local.

Live cell data, contact timestamps and telemetry do not publish changes on the
document's `ObservableObject`. Mounted consumers observe sheet/cell presentation
signals instead. Execution phase and running-cell markers publish only when they
change. This keeps frequent progress and timer updates out of the sidebar and
source editors. Sidebar sections and board rows use lazy stacks; native sheet
editors remain mounted to preserve their buffers and Undo stacks when scrolling.

Image previews share a bounded cache (128 MiB / 256 entries), keyed by immutable
panel identity and decode size. Replacing a panel or its plot scene invalidates
the identity. Read-only text previews retain parsed Markdown/rich text and only
redo interpolation when published variables change.

`make test-notebook-responsiveness` checks immediate selection across 32 sheets,
absence of navigation snapshots, retained drafts and owner selection after Save
All, navigation during Run All and Stop, scoped live notifications, preview reuse
and Markdown cache invalidation. A native UI regression streams chart points
through a real worker and verifies that the mounted multi-series canvas advances
without publishing document changes. The model executable also accepts
`--navigation-benchmark /path/to/copy.sputnikbook` for a read-only navigation
measurement on a larger fixture.

### Project library

The welcome screen's **Notebook Library** and each project's details can be
expanded or collapsed. **Last Opened** is the default order; **Date Created**
sorts newest first and **Name (A–Z)** uses the package name. Details expose the
full selectable path, opening/creation dates, **Copy Path**, and **Show in Finder**.
Missing packages retain their saved name with a separate **Missing** badge;
opening and Finder actions are disabled until the package is restored. Availability refreshes when
the app becomes active or the user presses Refresh.

Each row has a **Remove from Library** (×) button, including missing packages.
It removes only the catalog entry and its expanded details; the notebook stays
on disk. Removal persists across relaunches, even when AppKit still remembers the
URL. Opening the notebook or adding it from a folder adds it to the library again.

The app stores the catalog independently of AppKit's bounded recent history in
`NotebookProjectLibrary.v1` in its preferences. The first launch with the library
imports recent-document URLs once, retaining their order and unavailable paths.
AppKit does not expose their historical opening dates; these show **Before library
import** until the next successful open. Creation dates come from the filesystem
and are retained when a package goes missing. Successful New/Open actions update
library recency; failed opens and folder scans do not.

**Add from Folder…** scans the selected directory recursively on a background
queue and adds packages without opening or evaluating them. It skips hidden
directories, package contents and symbolic links encountered during traversal.
Canonical paths prevent duplicates across repeated scans and directory aliases.
Unreadable subdirectories are counted in the result; failure to read the chosen
root leaves the catalog intact. Sort order and library disclosure state persist.

`make test-notebook-library` checks migration, persistence, removal, all sort orders,
missing/restored files, recursive scans, duplicates and scan failures, then renders
the expanded, collapsed, empty and light/dark welcome views. Snapshots are written
to `build/notebook-library/`. The model regressions also check successful/failed
opening effects on the library.

### Worker execution

```sh
open -n "build/Sputnik Notebook.app"
make test-notebook-worker
make test-notebook-worker-ui
```

Run / Run All / Apply and board inputs use a lazy, persistent worker per sheet.
Module Run has its own worker. Automatic Watch evaluation uses the same
execution lifecycle and controls. Progress and charts update during execution. **Stop** (also ⌘.) requests
cooperative cancellation, including child tasks and ensure cleanup. **Force Stop**
requires confirmation and terminates that worker; completion waits for confirmed
process exit. **Restart Worker** resets runtime state without evaluating anything;
the next explicit Run creates a fresh worker. No automatic replay occurs.

Source/rich-text editing stays enabled during execution. Save, structure changes
and tab switching wait until it finishes. New drafts—including reverting to the
pre-run text—survive late snapshots and Force Stop. Retained results are marked
stale after forced termination. Only the host saves documents; the worker does
not write source or project metadata. The helper executable and its libraries
are included in the development `.app` bundle.

No launch flag is required, and GUI execution never falls back to a local VM.
Apply uses saved module sources and rejects unsaved module tabs. Cross-sheet
invalidation after Apply is conservative. Source synchronization is limited by
the 8 MiB command-frame budget. isputnik retains its existing backend.

When `../plot/native/plot_png.c` exists, the build also links plot's
2D/3D PNG renderer into the application. Override the checkout location with
`SPUTNIK_PLOT_DIR=/path/to/plot`. This is a bundled renderer, not a runtime
download, plugin installation, or blanket FFI grant. The Sputnik module source
is linked from its package directory, not copied into `modules`. Generate an example with:

```sh
python3 tools/notebook-macos/make-plot-sample.py build/notebook-macos/Plots.sputnikbook
open -a "build/Sputnik Notebook.app" build/notebook-macos/Plots.sputnikbook
```

Run All in that project renders two panels. The generator refuses to overwrite
an existing project. Without the renderer checkout, the rest of the native app
still builds; PNG rendering reports plot's unsupported-backend error.
Use `--bundle` only when an explicit copy of the Sputnik sources is wanted.
See [directory dependencies](../../../sputnik-lang/docs/engineering/notebook-dependencies-v1.md) for the shared
isputnik/macOS import workflow and native-extension limitations.

The ordinary CLI/Linux build does not depend on Swift, AppKit or this target.
The `.app` contains the executable, its non-system dylibs, and a copy of the
build machine's system CA bundle. Dylib install names are relative to the app,
not Homebrew. `SSL_CERT_FILE`, if already supplied by the user, takes precedence.
Certificates are a build-time snapshot, not a live macOS Keychain integration.
Packaging applies an **ad-hoc development signature**. Distribution still needs
release signing, notarization, licensing review and testing on the target OS.
Packaging raises the bundle's minimum OS to the highest deployment target of
its executable and bundled libraries. The current machine's Homebrew OpenSSL
was built for **macOS 26**, so this particular `.app` requires macOS 26 despite
the UI's 14.0 deployment target. Building for older Macs requires compatible
OpenSSL binaries too. Only the current build host has been verified.

The app declares `org.sputniklang.notebook-project` and the `.sputnikbook` package
document type. Finder can treat the project directory as one document after
registering the app. No document migration is required: isputnik and the GUI
open the same [`project.json` format](../../../sputnik-lang/docs/engineering/notebook-project-v1.md).

## Working in the app

The first [board implementation](notebook-boards-v1.md) adds a **Boards** section,
a grid/property designer, typed project inputs, value/figure bindings and
explicit cell-run buttons. Saving a board/input opts the project into schema
version 2 (or retains version 3); existing sheet/module-only documents remain version 1.
Linking an external package opts into version 3.

- **New / Open** use native file panels. Opening reads source; it never runs
  cells or initializes module code. The sidebar selects stable sheet/module
  sessions without saving or executing them.
- **Save / ⌘S** saves the active tab; **Save All / ⇧⌘S** saves every modified
  buffer. Unsaved changes, including drafts in inactive tabs, are checked on
  Open, New, Close and Quit. A conflict with an external editor is reported;
  it never silently overwrites the external edit.
- **Run Selected / ⌘Return** evaluates the selected cell and its invalidation
  plan. **Run All / ⇧⌘Return** explicitly includes Manual cells. Watch/Manual
  policies and stale dependencies are the same as in isputnik. Editing does not
  execute source automatically in this first UI.
- Cells show results, stdout/stderr, diagnostic text and local variables.
  Add, move and delete operate on stable CellIds. Delete asks for confirmation;
  structural cell edits are only persisted by Save. Code collapse is currently
  view-only, and is not stored in the project.
- **Add text block / ⌥⌘T** inserts an inert, editable text block. Its toolbar
  supports body text, three paragraph heading sizes, inline code, bold, italic,
  underline, bullet and numbered lists, and native editable tables. Headings
  and lists operate on whole selected paragraphs, including at an empty caret.
  Enter continues lists; Enter on an empty item exits. Tables support row/column
  insertion and removal; Tab/Shift-Tab navigate cells, Enter adds an in-cell line
  break, and **Continue after table** leaves the table. Paste inserts plain text; web content,
  attachments and arbitrary RTF are not imported. Source and formatting save
  together, including style-only changes, and formatting supports Undo/Redo.
- Text templates accept `{{name}}` (optional surrounding whitespace), or use
  **Insert variable / {}** for a searchable list of published variables.
  **Preview** substitutes values; **Edit** retains placeholders and its Undo
  stack. Only assignments in preceding code cells of this sheet are visible,
  with the nearest definition winning. Strings display without debug quotes.
  Missing values show `unavailable`; edits, failed or dirty preceding cells and
  stale environments mark cached values `stale`. Run code to refresh them.
  Values update with runtime snapshots, including Watch updates. No expressions,
  recursive substitution or code execution occur in text; resolved values are
  never saved into the template. Each displayed value is capped at 4096 characters.
- Code and module editors color Sputnik keywords, numbers, strings, comments and
  identifiers as you type, including incomplete source. Highlighting is lexical;
  it does not compile or run code and does not modify the source document.
- The sidebar's **+** creates a sheet or bundled module using an identifier
  `[A-Za-z_][A-Za-z0-9_]*`. These are explicit, immediately saved **project
  structure** operations, independent of other unsaved source buffers.
- Modules have a full-profile editor for `class`, `def`, `export`, etc. Their
  **Run Isolated** does not install definitions into sheets. To use definitions
  in a sheet: save the module, enable **Auto-import**, select the sheet and
  **Apply Modules / ⇧⌘A**. Apply uses saved module files, refuses unsaved module
  buffers, and follows the existing transactional environment restart rules.
- **Dependencies → +** links a local package directory without copying it.
  Apply, then use `import plot` / `from plot import figure` in cells. The same
  imports can select bundled modules instead of ambient Auto-import. Dependencies
  can be unlinked through their context menu; external package files are never
  deleted. Apply refreshes external source edits. See the dependency guide above.
- The Sputnik package installer shows declared worker grants, including their
  targets, and the native loading grants for native builds. A green check marks
  each grant the selected worker already has. **Use Package and Add Grants…**
  confirms the missing grants before installing and applies them to that sheet
  after the package is ready.
  **Worker Settings** offers a searchable grant catalogue and an optional target
  for each grant added to the draft.
- Each installed Sputnik package has **Check for Updates** in its row. The check
  uses the current execution host's registry without installing or restarting
  workers. It shows **Up to date**, a retryable error, or **Update to VERSION…**.
  Stable installations skip previews and withdrawn releases. The update button
  opens that exact release in the existing installer, preserving the package's
  storage scope and reviewing build options and permissions before installation.
- Missing-grant diagnostics offer **Add Required Grants…** directly beside the
  error, including native execution trust errors, cell output, board actions,
  Periodic Work, task failures and saved run details. Its menu offers **This
  sheet**, **All current sheets**, and **Entire notebook, always**. The review
  lists the exact missing grants before applying the existing additive worker
  settings flow. Only the last option creates defaults for future sheets;
  affected workers restart, existing grants are preserved, and cells are not
  replayed automatically. Recovery does not require a dependency catalog or
  dependency helper.
  Recovery lets the user edit each capability's target, use `*`, or apply
  **Grant All Targets (=*)** within the selected scope. Empty targets, injected
  grant lines and targets that do not cover the failed request are rejected.
  Applying permissions preserves the original diagnostic and source highlight,
  marks the affected error **Grants applied · rerun required**, and replaces its
  grant menu with a rerun action. Only reevaluation clears the old failure;
  unrelated failures keep their existing state.
- **Dependencies → Review Permissions** collects missing permissions for the whole book. The review
  combines previously used permissions with installed package declarations,
  preserves their book/sheet scopes, offers **All / None**, and lets the receiver
  edit machine-specific targets before applying the selection. Missing packages
  must be restored and the review reloaded to discover their declarations.
  Every grant change automatically updates `permissions.json` inside the book,
  including revocations. The book is ready to copy at any time: no preparation,
  separate save, or handoff setting is required. Existing local settings are
  merged automatically when reopening the book, including incomplete portable
  records. Existing server grants are captured automatically on connection and
  server downloads. Connecting to a host without grants preserves the incoming
  requests for review.
  A new execution host automatically offers review when these requests are
  unfulfilled. Requests never authorize execution: actual local grants remain
  in `~/Library/Application Support/Sputnik Notebook/Remote/local-worker-grants.json`,
  and remote grants remain in the Core's `metadata.sqlite`.
  The **New Sheet** dialog lists installed packages' required grants with
  **All / None** before creation. It displays inherited book grants separately;
  **None** removes only additional selections.

Text blocks have portable plain-text source plus versioned UTF-16 style ranges;
they are not HTML, RTF, or executable cells. isputnik displays their plain text
read-only while running the surrounding code normally. Editing or moving text
does not invalidate code or reinitialize modules. isputnik shows interpolation
templates literally; native Preview resolves them. The shared format preserves unknown cell/UI metadata. Unsupported cell kinds
are read-only and block execution of their sheet; they are not reinterpreted as
code or silently discarded. Native source editors require valid UTF-8 without
embedded NUL; incompatible source files fail opening instead of being rewritten
lossily. Runtime output can contain arbitrary bytes and is made display-safe.

## Ownership and scheduling

`notebook-core/native/notebook.cpp` adapts `ProjectTabs`, `Session`, and the existing checked
project persistence APIs. It does not maintain a second dependency engine.
Only UTF-8 JSON value snapshots cross the C/Swift boundary; heap Values and
borrowed Session pointers never cross it. Every handle operation, destruction
included, belongs to one serial worker queue. Compiling/running does not block
the AppKit main thread. UI mutation controls are disabled during explicit work,
except draft editing in isolated-worker preview. Its independent control handle
contains no Session/UI pointers and can outlive the host safely.

Editor drafts are keyed by `(tab ID, CellId)` and flushed in order before an
explicit command. A failed save retains them as modified Session buffers; a
failed source submission retains the unsubmitted Swift draft. Result snapshots
cannot overwrite newer drafts. Editor views are keyed by CellId, not position,
so reordering does not attach another cell's undo history to the source.

The GUI checks existing workers' activity every 100 ms while idle. Poll only
consumes mailbox notifications; Watch handles runtime events and evaluations
inside the worker with normal cancellation and live output. RuntimePumpDispatch
provides coalescing and recovery deadlines. Code drafts suspend automatic
execution; inert text drafts do not. Session source/environment barriers remain
in force after submission. Stop pauses automatic work until explicit execution.
An unrepresentable editor buffer remains unsaved and blocks replacement until
corrected or undone. Shutdown completion follows host destruction.

Save All is **not one multi-file transaction**: successful earlier tab saves
remain committed if a later file conflicts. Module initialization can have
external side effects; the runtime transaction does not roll those back.
Runtime capabilities can be explicitly configured per worker through
**Worker Settings…**; see the [grant settings guide](notebook-remote-ui.md#worker-settings-и-runtime-grants).
The app does not claim App Sandbox isolation. Documents should still come from
trusted sources before execution.

## Figures with plot

`notebook` is a builtin; it does not need an import. `figure` / `figure3d` come
from the `plot` module's exports, using the project's normal bundled-module
auto-import and Apply flow. For example, in a code cell:

```sputnik
p = figure(width: 800, height: 540).line([[0, 0], [1, 1], [2, 4]])
q = figure3d(width: 800, height: 540).surface([[0, 1], [1, 0]])
notebook.show(q, caption: "Surface", order: 2)
notebook.show(p, caption: "Curve", order: 1)
```

- `notebook.show(obj, caption: null, order: 0)` returns `null` and stages a
  PNG panel. It supports plot `Figure`, `Figure3D`, and PNG `Rendered`
  objects. Figures render through their normal `bytes(format: :png)` method;
  explicitly rendered SVG objects are not embedded in this version.
- All calls in one successful cell form one figure, sorted by ascending order.
  Multiple panels get `a)`, `b)`, … labels and individual captions. Equal keys
  retain invocation order; omitted order is `0`, so omitting every key retains
  invocation order too. `caption` accepts a string or `null`.
- Keys support finite Int/Float, Bool, Str, Symbol and lexicographic List/Tuple
  values, including `desc(...)`. Keys in the same figure must be mutually
  comparable; mixed incomparable types are an error. Custom object comparators
  and arbitrary heap objects are not used as keys. Keys are copied at the call,
  so subsequent mutation of a list key cannot reorder earlier panels.
- Clicking a panel opens a lightbox with previous/next, zoom/Fit, **Save PNG…**,
  and the native **Share…** menu. Save writes the original PNG bytes. A lightbox
  retains its opened snapshot if a Watch reevaluation produces a new figure.
- The batch is run-local and is published only after the cell and its slot
  transaction succeed. A rerun replaces the complete batch; a successful run
  with no `show` clears it. Failure keeps the last successful figure marked
  stale, including across a source-triggered environment rebuild. Calls from
  detached/parallel work, module initialization, or ordinary non-notebook
  execution are rejected: `show` requires an active synchronous notebook cell.
- Only immutable PNG bytes, dimensions and caption text reach Swift, never
  Sputnik object pointers. ImageIO checks the image format and dimensions before
  display. Limits are 8192 pixels per side / 16 megapixels, 16 MiB per PNG,
  64 panels / 64 MiB per cell, and 64 KiB per caption. This is bounded display
  output, not a disk cache or a general object display protocol.

Figure output is transient and is not saved into `project.json`. Reopening a
notebook requires running its cells again. isputnik shares the runtime API but
does not display images; this build integrates the PNG renderer specifically
into the macOS host, not the standalone CLI executable.

## Deliberate first-version limits

One project window, code/module editing, textual results and PNG figures. Rich text has a
small portable style vocabulary, not a full word processor: no nested lists,
merged cells or nested tables. Interpolation is name-only and sheet-local;
module imports and arbitrary expressions are not picker sources. A Delphi-like component
designer is not yet implemented. There is no interrupt/Stop for running Sputnik
code: a long/infinite computation leaves the UI responsive but its runtime
queue occupied, and closing/replacing waits for it to finish (or requires an
OS-level force quit). There is no autosave/recovery journal or external-change
merge UI yet. Source collapse and editor undo are not persisted across reopen.

## Verification

`make test-notebook-macos` builds the app, exercises the C++ bridge and the Swift
model and rich-text/syntax editors, then launches a real native window with a
temporary project containing formatted text and two code cells.
The GUI smoke test evaluates `x = 21` → `x * 2`, checks `42`, renders the hosted
view to PNG, and verifies that execution did not save the source document.
Regression tests cover Unicode style ranges, style-only saving, Undo/Redo,
malformed formatting, lexical edge cases and inert text in mixed sheets.
Rendering uses the view itself, not screen recording or accessibility permission.
With the plot checkout present, the same target also checks real 2D/3D
rendering, stable panel ordering, fault rollback, empty-batch replacement,
dimension/type errors, UTF-8 captions and PNG decoding, then renders the plot
sample in a second native-window smoke test. `make test-notebook-plots` runs
just this integration slice. `build/binder_tests` covers `self`, `fs` and
`notebook` name resolution needed by the bundled library.
The AppKit/model tests require a logged-in macOS desktop session. A process
sandbox that denies application registration can abort inside macOS before the
test code runs; execute these tests from a normal local terminal in that case.

## UI palette

The native host's default uses the light and dark website palettes in
`tools/notebook-macos/NotebookPalette.swift`: Night Sky (`#2a2a35`), Foxglove
(`#b98391`) and Lily White (`#e2e2da`). Its surfaces, muted text and readable
rose accent (`#86505f`) match `site/public/styles.css`. SwiftUI controls and
AppKit source, rich-text and result views share these colors; source syntax
colors also match the website. Plot data retains its own declared colors.

`Sputnik Notebook → Settings…` (`⌘,`) selects Light or Dark. The choice is
saved in application preferences and applies immediately to the workspace,
Settings and native dialogs. Dark surfaces use Night Sky with Lily White text
and Foxglove accents. Adaptive AppKit colors update existing source, rich-text
and result storage without replacing text or resetting selection and Undo.
**Appearance → Color Scheme** adds thirteen reference palettes beside
**Sputnik · Default**. `NotebookColorPreset` stores stable preference IDs and
the reference HEX swatches. New presets use neutral paper/graphite surfaces
with subtle palette tints; stronger reference hues stay in accents and swatch
previews. Main text also uses a lightly tinted neutral. Derived text colors keep
new presets readable (at least 4.5:1 text contrast). The original palette is
preserved exactly and remains the fallback for missing or unknown
`NotebookColorPreset` preferences. Light/dark and color-preset choices are independent.
SwiftUI observes preset changes through `Observation`; AppKit's existing dynamic
colors resolve the current preset and native views redraw without replacing text.
`make test-notebook-themes` checks preference restoration, all presets in both
themes, syntax contrast and a real-window switch, including changed rendered
colors, editor identity, selection, Undo and closing Settings independently of
the notebook. GUI smoke runs use in-memory preferences and do not change the
user's saved appearance.

Additional presets separate the sidebar from the workspace by lightness,
with at least 1.2:1 surface contrast and 1.25:1 between selected navigation
rows and their sidebar. Selected sheets, modules and boards also use a readable
accent outline. `--theme-snapshot-dir <directory>` on the theme smoke test saves
the actual workspace in every preset and light/dark mode for visual review.


## VM и regexp — обновление 2026-10-28

При изменении VM пересобираются общий `libNotebookCore.a`, worker,
remote CLI/agent/gateway, Swift host и компилятор внутри `.app`.
`isputnik` и native notebook-web также используют обновлённый runtime.
Regexp теперь зависит от PCRE2; macOS bundle содержит `libpcre2-8`,
его license notice и `pcre2.h` в SDK. Подсветка поддерживает `~=`,
флаги `r"…"mi` и вложенные кавычки в интерполяции tagged strings.

Проверены regexp/Unicode/`$_` в Session и isolated worker, direct core API
в VM/full-native, remote API, подпись готового приложения и UI smoke через
bundled worker. Результаты и SHA-256 артефактов:
[VM/regexp upgrade](../evidence/2026-10-28/vm-regexp-upgrade/local-build.json).
