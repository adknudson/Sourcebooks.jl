# Sourcebooks.jl: browser UI plan (draft)

Build a Pluto-inspired browser interface on top of the Sourcebooks reactive backend. A user starts Julia, runs `using Sourcebooks; Sourcebooks.run()`, and works in a local browser window with recent projects, sheet tabs, mixed-layer cells, and a live variable explorer.

This document is a first draft for review. Open decisions are listed at the end.

## Layer and sheet semantics

### Current backend rules

`src/cells.jl` defines three cell layers: `:define`, `:transform` (default), and `:summary`. `src/topology.jl` currently enforces one layer rule: a `:define` or `:transform` cell cannot read a global defined in a `:summary` cell (`LayerError`).

The engine does not currently restrict references between `:define` and `:transform`. Their intended split comes from `ref/Sourcebooks - Plan.md`:

- `:define` holds authoritative inputs (scalars, vectors, dicts, tables, and domain structs) that can attach opt-in visual editors through `has_visual_editor(T)`.
- `:transform` holds pure functions and derived calculations.
- `:summary` holds read-only views, summaries, tables, and charts that never feed calculation.

### Mixed layers on one sheet

The backend stores `layer` on each `Cell`, not on `SheetFile`. One sheet already supports any mix of `:define`, `:transform`, and `:summary` cells.

`examples/reactive_project/` splits layers across `inputs.jl`, `calculations.jl`, and `summary.jl` as a project convention. Smaller workbooks and feature-grouped tabs benefit from placing inputs, calculations, and summaries on one sheet. Keeping layers per cell in the UI matches the backend and supports both styles.

### How `:summary` works in the UI

`:summary` serves two roles:

1. Calculation boundary (already enforced). Values defined in `:summary` are terminal leaves that cannot feed `:define` or `:transform`.
2. Output-first display. `:summary` cells fold their code by default, hide editor chrome when folded, and render read-only rich output (tables, Markdown, KPI cards, SVG/PNG plots, and HTML via Julia `Base.show` MIME types). Clicking a value in `:summary` can jump to its source cell, and it never mutates inputs in place.

`Cell.metadata` already persists arbitrary TOML keys on disk. Version 1 can use a clean vertical document flow with optional width or column hints in `Cell.metadata`, plus a Summary View toggle that hides code and shows a clean report view. A 2D dashboard grid can build on the same `Cell.metadata` later without changing the file format.

## Launch and home screen

Calling `Sourcebooks.run(; host="127.0.0.1", port=1234, launch_browser=true)` starts a local HTTP/WebSocket server with a random session token in the URL and opens the default browser.

The home screen shows four areas:

- Recent projects list stored in a local config file, displaying project name, directory path, and last opened time.
- Running sessions list showing projects already loaded in this Julia process, with actions to reopen or shut down each session.
- Open project input accepting a local directory path with path autocomplete.
- New project form asking for project name, target directory, initial sheet tabs, and an optional starter layout (`summary.jl`, `inputs.jl`, `calculations.jl`).

## Editor workspace layout

```text
+----------------------------------------------------------------------------------+
| Home | ReactiveProject  [:ready]  | Imports | Save* | Edit / Summary View | 12ms |
+----------------------------------------------------------------------------------+
| [summary.jl] [inputs.jl] [calculations.jl] [+]                                   |
+----------------------------------------------------------+-----------------------+
|                                                          | Variable Explorer     |
|  Sheet canvas (cells in display order)                   | [Search symbols...]   |
|                                                          | [All|Sheet] [Layers]  |
|  +-----------------------------------------------+       |                       |
|  | [Summary] headline              [:ok] [0.4ms] |       | DEFINE                |
|  |   "Total across branches: 17"                 |       |  left      Vector     |
|  |   (code folded by default, click eye to view) |       |  right     Vector     |
|  +-----------------------------------------------+       |  weight    Int64  [E] |
|                                                          |                       |
|  +-----------------------------------------------+       | TRANSFORM             |
|  | [Transform] total               [:ok] [0.2ms] |       |  weighted_sum  Fn     |
|  |   17                                          |       |  left_sum  Int64      |
|  |   +-----------------------------------------+ |       |  right_sum Int64      |
|  |   | total = left_sum + right_sum            | |       |  total     Int64      |
|  |   +-----------------------------------------+ |       |                       |
|  +-----------------------------------------------+       | SUMMARY               |
|                                                          |  headline  String     |
|  [+ Add cell: Define | Transform | Summary]              |  summary_table  NT    |
+----------------------------------------------------------+-----------------------+
```

The top bar displays:

- Navigation back to the home screen and the project name.
- Project status badge from `inspect(s).status` (`:ready`, `:partial`, or `:invalid`).
- Last run timing and evaluated cell count from `inspect(s).stats`.
- Imports button opening a drawer backed by `set_imports!`.
- Save control backed by `save_project` with an unsaved-changes indicator.
- View mode toggle switching between Edit view and Summary View.

## Sheet tabs and cells

The tab bar follows `s.project.sheet_order`.

- Dragging a tab calls `move_sheet!` without running user code.
- The `+` button calls `add_sheet!`.
- A tab menu renames or deletes a sheet (`delete_sheet!`).
- Each tab displays a status dot when any cell on that sheet is `:error` or `:blocked`.

Inside the active sheet, cells appear in `sheet.display_order` with styling and controls driven by `cell.layer`:

| Layer | Default state | Visual cue | Special controls |
| --- | --- | --- | --- |
| `:define` | Code unfolded, output above | Input accent stripe | Visual editor button when `has_visual_editor(T)` is `true` |
| `:transform` | Code unfolded, output above | Neutral code stripe | Hover or focus highlights upstream references and downstream dependents |
| `:summary` | Code folded, output first | Clean card, minimal chrome | Read-only badge, optional column-width metadata, included in Summary View |

Every cell card supports:

- Switching layer (`update_cell!(s, id; layer=...)`), folding (`set_folded!`), disabling (`set_disabled!`), deleting (`delete_cell!`), dragging to reorder (`move_cell!`), and moving to another sheet.
- Editing Julia source with syntax highlighting, autocomplete for workspace bindings from `catalog(s)`, and `Shift+Enter` to run.
- Inline diagnostics for `:error` and `:blocked` cells. Error cards link directly to the offending or blocking cells across sheets (`LayerError`, `CyclicReferenceError`, `MultipleDefinitionsError`, `CellParseError`, and runtime exceptions). When an edit throws `SheetCycleError`, the server rejects the change, keeps the last valid session state, and displays the cycle path in a banner.

## Variable explorer

The collapsible right sidebar reads from `catalog(s)` and `inspect(s)`:

- Filters symbols by layer (`:define`, `:transform`, `:summary`), scope (current sheet or whole project), status (all or failing/blocked), and search text.
- Lists each symbol's name, runtime type (`value_type`), compact single-line value preview, sheet name, and status dot.
- Clicking a symbol switches to its sheet and scrolls to its defining cell.
- A trace action highlights upstream inputs and downstream dependents using `CellInspection.definitions` and `CellInspection.references`.
- Symbols where `has_visual_editor` is `true` show an Edit button that opens the visual editor for that cell.

## Technical architecture

- Julia server: `HTTP.jl` and `JSON3.jl` serve static frontend assets and one WebSocket connection per open `Session`. Saved user projects never depend on `Sourcebooks.jl`, so keeping the local web server in `Sourcebooks.jl` allows `using Sourcebooks; Sourcebooks.run()` out of the box without adding dependencies to user packages.
- Output serializer: a Julia renderer converts cell outputs using `Base.invokelatest` and standard `showable`/`show` priority (`text/html`, `image/svg+xml`, `image/png`, `text/markdown`, `text/plain`). Large collections truncate on the server so big arrays or tables do not stall the browser.
- Frontend: a prebuilt static web app (TypeScript + CodeMirror 6, using Preact or Svelte) bundled with the package so Julia users do not need Node.js installed at runtime.
- Visual editors: built-in editors for scalars, vectors, dicts, and Tables.jl tables persist edits as valid Julia source through `update_cell!`. Domain packages (such as `CasinoSlots.jl`) opt in through `has_visual_editor(T)` and an editor payload protocol.

## Phased implementation roadmap

1. U01. Local HTTP/WebSocket server, token auth, recent projects store, and `Sourcebooks.run()` launcher screen.
2. U02. Editor shell, sheet tabs (`add_sheet!`, `move_sheet!`, `delete_sheet!`), CodeMirror 6 cells, `Shift+Enter` execution, save, and module imports drawer.
3. U03. Rich MIME output renderer, truncated previews, and cross-sheet error and cycle diagnostics.
4. U04. Variable explorer sidebar backed by `catalog(s)` with search, filters, jump-to-cell, and dependency highlighting.
5. U05. Layer styling, `:summary` output-first cards, optional layout metadata, and Edit/Summary View toggle.
6. U06. Built-in visual editors for core data types and the extension hook for `has_visual_editor(T)`.

## Open decisions for review

1. Layer rules: keep `:define` free to call helpers from `:transform`, or forbid `:define` from depending on `:transform`?
2. Sheet layers: keep layers per cell (mixed sheets allowed), optionally with a per-sheet default layer for new cells?
3. Summary View layout for v1: start with document flow plus optional side-by-side card widths and a Summary View toggle, or build a 2D drag-and-drop dashboard grid first?
4. Save behavior: use an explicit Save button with a dirty indicator, or Pluto-style auto-save on every cell run?
5. Packaging: put the local server (`HTTP.jl`, `JSON3.jl`) directly in `Sourcebooks.jl`, or split the UI into a separate package such as `SourcebooksUI.jl`?
6. Frontend stack: pick Preact/React, Svelte, or plain JS with CodeMirror 6?
