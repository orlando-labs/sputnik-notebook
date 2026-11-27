# Notebook result viewer

Cell results have a collapsed, selectable preview (600 characters / six lines),
an expandable native scrolling text view, and a copy action. Arrays, tuples,
sets and maps offer Inspect / Pretty representations. Pretty is generated from
the runtime value, not by attempting to parse an inspection string; quotes,
commas and braces inside strings are preserved.

Secondary actions live in the **…** menu at the upper-right corner: Inspect /
Pretty, Wrap lines, Find, and Copy. Wrap lines is enabled by default; disabling
it preserves line widths and enables horizontal scrolling in both the collapsed
preview and the expanded/search view. This per-result display choice survives
result updates and representation changes while the viewer remains mounted.
Search controls are shown only after Find is requested.
Expand / Collapse remains a lightweight inline action only when the collapsed
preview actually hides captured text. This includes the character/newline
budget and six-line wrapping at the current width, measured using the same
SwiftUI text layout as the preview. Resizing, changing representation, and
replacing a result recompute this condition. A runtime truncation flag alone
does not create an Expand button when all captured text is already visible.

Find performs literal substring search over the **entire captured representation**,
including text outside the collapsed preview. It highlights all non-overlapping
matches, emphasizes the active match, shows the count, and wraps next/previous
navigation. Enter moves forward. Matching ignores case unless Aa is selected.
Changing representation or result resets navigation. Selecting/copying text does
not execute code.

The runtime limits each representation while walking the value: 64 KiB of UTF-8,
4,096 visited values, and depth 16. Cycle references are marked. Extremely large
BigInts use a size summary rather than expensive decimal conversion. Truncation
is explicit in both metadata and UI; search/copy covers only captured text, not
omitted values. Expanding changes layout, not this safety budget. The underlying
Sputnik value remains unchanged. The same bounded formatter protects local-value
inspection; prose interpolation retains raw string contents rather than escapes.

Snapshots include immutable pretty text and independent truncation flags for
Inspect and Pretty. They cross worker protocol v9 / presentation v8 and the
JSON bridge. Failed or cleared evaluations cannot retain an old pretty string
alongside a new error result. No runtime Value or lazy callback reaches the UI.

## Retaining the previous run result

By default, the macOS and web apps keep the last successful output of each code cell durably.
Editing source, starting another run, cancellation or a new error leaves that
snapshot available in the sheet and board Result Inspector. It is explicitly
labelled **PREVIOUS RUN RESULT**; a result rendered as a table has a **Result from
previous run** label. The same Inspect/Pretty, find, copy, wrapping and table
controls apply, using the original bounded result metadata. The latest error is
displayed separately. A new successful evaluation replaces the snapshot.

**Notebook Settings** (the gear beside Worker Settings) has **Keep results from
the previous run**. It is enabled by default; changing it saves the boolean
`retain_cell_results` in this book's `project.json`, independently from unsaved
cell/module sources. Disabling it immediately drops the retained snapshots and
hides stale results, while fresh results remain visible. It affects this book
only. The manifest contains the option, not output bodies.

Reopening, Restart Worker and worker-policy changes restore saved outputs as
previous-run data. Cells, boards and post-cell components share the same inert
presentation: text, tables, displayed locals, figures, images, audio, progress,
numeric chart samples and completed timings. Source is never executed on load;
VM bindings, exports, subscriptions, running timers and audio-control commands
are never restored. Current diagnostics remain separate from saved results.

Local books store atomic, versioned presentations in `.notebook-results`, with
source hashes and stable sheet/cell IDs. Limits are 128 MiB per sheet and 256 MiB
per book; corrupt, oversized or symlinked files do not prevent source opening.
Remote/web books retain per-cell pointers to immutable server run artifacts,
independently of reset runtime epochs. At most 20 artifact-bearing runs per book
are protected, also bounded by the configured run-count policy. Web clients keep
at most 32 MiB of saved cell presentations in memory. The remote registry exposes
`saved_artifacts`; the `run.artifacts` RPC reads one sheet's index. Existing server
artifacts are indexed by a one-time migration. Turning retention off clears these
pointers and local snapshots; turning it back on requires a new successful run.

Checks: `make test-notebook-saved-artifacts` covers local persistence and remote
index migration/reset/opt-out. The macOS model suite covers restored rich channels;
its `--remote-saved-results` mode is exercised against a real Remote Core through
`tests/run-remote-tests ... artifacts --vm --ui-test .../notebook_macos_model_tests`.
The web boards suite covers reload/reset, cells, boards, post-cell, error fallback,
opt-out and project ownership. Additional checks: `make test-notebook-results`, worker round-trip/end-to-end tests, isputnik,
native bridge and model regressions. For an isolated visual fixture, run
`build/notebook_macos_result_tests --interactive`; this does not touch any project.
