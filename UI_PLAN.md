# Sourcebooks.jl: browser UI plan

Build a Pluto-inspired browser interface on top of the Sourcebooks reactive backend. A user starts Julia, runs `using Sourcebooks; Sourcebooks.run()`, and works in a local browser window with recent projects, dedicated calculation and summary sheet tabs, and a live variable explorer.

This document is the UI implementation plan. All initial design decisions are settled below.

## Settled decisions

1. Layer rules: `:define` cells remain free to call helper functions from `:transform`. Only `:summary` is blocked from feeding `:define` or `:transform` (`LayerError`).
2. Dedicated sheet types: projects have two sheet types. Calculation sheets hold `:define` and `:transform` cells in a vertical Pluto-style layout. Summary sheets hold only `:summary` cells. Adding a new tab offers `Add Calculation Sheet` or `Add Summary Sheet`.
3. Summary sheet layout: summary sheets render cells in vertical order first, with optional card widths (`"full"`, `"half"`, `"third"`) in `Cell.metadata`. A 2D drag-and-drop dashboard grid layout is tracked for the `v1` release in issue #18.
4. Save behavior: Pluto-style auto-save calls `save_project(s)` after every cell, sheet, layout, or import mutation so disk and memory stay in sync.
5. Packaging: follow Pluto.jl and ship the local server and `frontend/` assets inside `Sourcebooks.jl` so `using Sourcebooks; Sourcebooks.run()` works from one package. Saved user projects never depend on `Sourcebooks.jl`.
6. Frontend stack: follow Pluto.jl with buildless ES modules in `frontend/` using Preact, `htm`, CodeMirror 6, and vanilla CSS, served by `HTTP.jl` over HTTP and WebSockets (with an optional offline release bundle).
7. Dependencies: follow the review in `ref/Pluto - Dependencies.md` and add a package only when a named task uses it. The engine never installs packages, so `Pkg`, `GracefulPkg`, and `RegistryInstances` stay out.

## Layer and sheet semantics

### Three cell layers

`src/cells.jl` defines three cell layers: `:define`, `:transform` (default), and `:summary`. `src/topology.jl` blocks any `:define` or `:transform` cell from reading a global defined in a `:summary` cell (`LayerError`).

- `:define` holds authoritative inputs (scalars, vectors, dicts, tables, and domain structs) that can attach opt-in visual editors through `has_visual_editor(T)`.
- `:transform` holds pure functions and derived calculations.
- `:summary` holds read-only views, summaries, tables, and charts that never feed calculation.

### Two sheet types

Sheets split into two explicit types:

1. Calculation sheet (`:calculation`, default): holds `:define` and `:transform` cells in a vertical Pluto-style list. Diagnostic plots, tables, and Markdown notes (`md"..."`) render inline above their cell code as ordinary `:transform` cells.
2. Summary sheet (`:summary`): holds only `:summary` cells. Cards render output first with code folded by default and read-only display. Clicking a value can jump to its defining cell, and it never mutates inputs in place. Because `:summary` cells cannot feed calculation, every summary sheet is guaranteed to be a sink in the sheet include graph and can sit first in UI tab order (matching `summary.jl` in `examples/reactive_project/`).

To persist empty summary sheets on disk and enforce this split statically, the backend adds a `kind::Symbol` field (`:calculation` or `:summary`) to `SheetFile` in `src/format.jl`, persists it in the sheet header, updates `add_sheet!` to accept `kind`, and validates cell layers against sheet kind in `src/topology.jl`. Existing sheet files without a header marker default to `:calculation` (or `:summary` if every cell is `:summary` during migration).

## Launch and home screen

Calling `Sourcebooks.run(; host="127.0.0.1", port=1234, launch_browser=true)` starts a local HTTP/WebSocket server with a random session token in the URL and opens the default browser.

The home screen shows four areas:

- Recent projects list stored in a local config file, displaying project name, directory path, and last opened time.
- Running sessions list showing projects already loaded in this Julia process, with actions to reopen or shut down each session.
- Open project input accepting a local directory path with path autocomplete.
- New project form asking for a project folder name, a module name that starts from the normalized folder name, a parent directory, initial sheet tabs, and an optional starter layout (`summary.jl` as a summary sheet, plus `inputs.jl` and `calculations.jl` as calculation sheets). The form previews the folder the project will be created in. See https://github.com/adknudson/Sourcebooks.jl/issues/24

## Editor workspace layout

```text
+------------------------------------------------------------------------------+
| Home | ReactiveProject  [:ready]          | Imports | Saved | 12ms           |
+------------------------------------------------------------------------------+
| [summary.jl *] [inputs.jl] [calculations.jl] [+]                             |
|                                              +-> Add Calculation Sheet       |
|                                              +-> Add Summary Sheet           |
+------------------------------------------------------+-----------------------+
|                                                      | Variable Explorer     |
|  Active sheet canvas (cells in display order)        | [Search symbols...]   |
|                                                      | [All|Sheet] [Layers]  |
|  Calculation sheet example (vertical Pluto flow):    |                       |
|  +-----------------------------------------------+   | DEFINE                |
|  | [Define] weight                 [:ok] [0.1ms] |   |  left      Vector     |
|  |   1                              [Edit Value] |   |  right     Vector     |
|  |   +-----------------------------------------+ |   |  weight    Int64  [E] |
|  |   | weight = 1                              | |   |                       |
|  |   +-----------------------------------------+ |   | TRANSFORM             |
|  +-----------------------------------------------+   |  weighted_sum  Fn     |
|                                                      |  left_sum  Int64      |
|  +-----------------------------------------------+   |  right_sum Int64      |
|  | [Transform] total               [:ok] [0.2ms] |   |  total     Int64      |
|  |   17                                          |   |                       |
|  |   +-----------------------------------------+ |   | SUMMARY               |
|  |   | total = left_sum + right_sum            | |   |  headline  String     |
|  |   +-----------------------------------------+ |   |  summary_table  NT    |
|  +-----------------------------------------------+   |                       |
|                                                      |                       |
|  [+ Add cell: Define | Transform]                    |                       |
+------------------------------------------------------+-----------------------+
```

The top bar displays:

- Navigation back to the home screen and the project name.
- Project status badge from `inspect(s).status` (`:ready`, `:partial`, or `:invalid`).
- Last run timing and evaluated cell count from `inspect(s).stats`.
- Imports button opening a drawer backed by `set_imports!`.
- Auto-save status indicator (`Saved` / `Saving...`) backed by `save_project`.

## Sheet tabs and cells

The tab bar follows `s.project.sheet_order` and visually distinguishes Summary Sheets from Calculation Sheets (for example with a small report icon on summary tabs).

- Dragging a tab calls `move_sheet!` without running user code.
- Clicking `+` opens a menu with two choices: `Add Calculation Sheet` (`add_sheet!(s, name; kind=:calculation)`) and `Add Summary Sheet` (`add_sheet!(s, name; kind=:summary)`).
- A tab menu renames or deletes a sheet (`delete_sheet!`).
- Each tab displays a status dot when any cell on that sheet is `:error` or `:blocked`.

Cells appear in `sheet.display_order` with layout and controls matching their sheet type:

| Sheet type | Allowed layers | Layout | Default cell state and controls |
| --- | --- | --- | --- |
| Calculation Sheet | `:define`, `:transform` | Vertical list (Pluto-style) | Code unfolded, output above. `:define` cards show a visual editor button when `has_visual_editor(T)` is `true`. `:transform` cards highlight upstream references and downstream dependents on focus. |
| Summary Sheet | `:summary` | Vertical order initially (optional card widths in `Cell.metadata`, 2D grid in `v1`) | Code folded, output first, minimal chrome, read-only badge, print-friendly report view. |

Every cell card supports:

- Switching between `:define` and `:transform` on a Calculation Sheet (`update_cell!(s, id; layer=...)`), folding (`set_folded!`), disabling (`set_disabled!`), deleting (`delete_cell!`), dragging to reorder (`move_cell!`), and moving to another sheet of the same type.
- Editing Julia source with syntax highlighting, autocomplete for workspace bindings from `catalog(s)`, and `Shift+Enter` to run.
- Inline diagnostics for `:error` and `:blocked` cells. Error cards link directly to the offending or blocking cells across sheets (`LayerError`, `CyclicReferenceError`, `MultipleDefinitionsError`, `CellParseError`, and runtime exceptions). When an edit throws `SheetCycleError`, the server rejects the change, keeps the last valid session state, and displays the cycle path in a banner.

## Variable explorer

The collapsible right sidebar reads from `catalog(s)` and `inspect(s)`:

- Filters symbols by layer (`:define`, `:transform`, `:summary`), scope (current sheet or whole project), status (all or failing/blocked), and search text.
- Lists each symbol's name, runtime type (`value_type`), compact single-line value preview, sheet name, and status dot.
- Clicking a symbol switches to its sheet and scrolls to its defining cell.
- A trace action highlights upstream inputs and downstream dependents using `CellInspection.definitions` and `CellInspection.references`.
- Symbols where `has_visual_editor` is `true` show an Edit button that opens the visual editor for that cell.

## Package dependencies

`ref/Pluto - Dependencies.md` reviews Pluto's `[deps]` and names the packages that fit Sourcebooks. Add each package in the commit of the task that uses it. The tables below record the use and the files it touches.

### Add before U03 (task U02.1)

| Package | Use | Files |
| --- | --- | --- |
| `REPL` (stdlib) | Suppress the output of code that ends in `;`. `Meta.parseall` drops the semicolon, so the renderer cannot detect it today. `REPL.ends_with_semicolon` reads the raw source. The same stdlib provides `REPLCompletions` when autocomplete grows past `catalog(s)` names. | `src/server/editor.jl`, `test/server.jl` |
| `RelocatableFolders` | Wrap `frontend/` with `@path` in `default_frontend_dir()` so assets resolve after a sysimage build or a depot move. | `src/server/state.jl`, `test/server.jl` |
| `PrecompileTools` | Run `@compile_workload` over `analyze`, `read_project_files` on `examples/reactive_project`, and `pack_msgpack` to cut time to first cell. Keep it only if the measured time to first action drops. | `src/Sourcebooks.jl` |

`REPL` is a standard library and needs no compat entry. The `PrecompileTools` workload must not start a server during precompilation. Measured on Julia 1.13.4, the first `analyze` call drops from about 6.2 s to under 1 ms, the first `read_project_files` call from about 58 ms to about 14 ms, and the first `pack_msgpack` call from about 250 ms to about 68 ms. Package load grows by about 40 ms.

### Add with U03

U03 needs these packages. Add them in the U03 commit, not before.

| Package | Use |
| --- | --- |
| `Tables` | Paginated table previews through `Tables.rows` and `Tables.schema`, without a hard dependency on a user table type. The U06 table editor uses the same path. |
| `Base64` (stdlib) | Encode `image/png` output as `data:` URLs. Cap the encoded size with the same limit as the text preview. |
| `Markdown` (stdlib) | Render `md"..."` notes and docstrings, and escape HTML with `Markdown.htmlesc`. |
| `HypertextLiteral` | Build escaped HTML for custom output renderers and, in U05, standalone Summary Sheet exports. |
| `MIMEs` | Optional. Use it only when the server serves project assets or file outputs. `frontend/` holds `.js`, `.css`, and `.html` files, so `ASSET_TYPES` in `src/server/routes.jl` is enough until then. |

### Deferred

| Package | Why it waits |
| --- | --- |
| `Malt` | Worker isolation reverses the single-process design, where `ServerState` owns the live sessions and WebSocket clients. It needs its own design task. |
| `FileWatching` | Auto-save writes a sheet on every edit, so a watcher must ignore the engine's own writes and debounce external ones. |
| `Configurations` | `run` takes four keywords and `recent.jl` already reads TOML. Revisit when the option list grows. |
| `LoggingExtras` | Per-cell `@info` capture needs a log buffer in `Session` and a new payload field. It can join U03 if cell logs are in scope. |
| `LRUCache` | No measured bottleneck yet. Measure with `benchmark/reactivity.jl` before caching topology or rendered payloads. |
| `PrecompileSignatures` | It precompiles every method signature and adds a lot of precompile time. Most of the load cost sits in `HTTP` and `MsgPack`, which it does not touch. |

## Technical architecture

- Single-package layout (matching Pluto.jl): `Sourcebooks.jl` contains both the reactive backend and the local web server (`src/server/` plus `frontend/`). Running `using Sourcebooks; Sourcebooks.run()` needs no extra UI package, and saved user packages still run in plain Julia with zero Sourcebooks dependencies.
- Julia server: `HTTP.jl` serves static frontend assets and manages one WebSocket connection per open `Session`. State updates flow over WebSockets using structured messages (`MsgPack.jl`), secured with a random session token in the URL. Every mutating action auto-saves through `save_project(s)`.
- Output serializer: a Julia renderer converts cell outputs using `Base.invokelatest` and standard `showable`/`show` priority (`text/html`, `image/svg+xml`, `image/png`, `text/markdown`, `text/plain`). Large collections truncate on the server so big arrays or tables do not stall the browser. Code that ends in `;` produces no output. The renderer uses `Tables` for paginated tables, `Base64` for images, `Markdown` for `md"..."` cells, and `HypertextLiteral` for escaped HTML.
- Frontend (matching Pluto.jl): buildless JavaScript ES modules in `frontend/` (with JSDoc types), built with Preact, `htm` (no JSX transpiler needed in development), CodeMirror 6 for cell editors, and vanilla CSS with JuliaMono. Editing `frontend/` files and refreshing the browser works without a build step, while releases can ship a prebundled `frontend-dist/` directory for offline use without CDNs.
- Visual editors: built-in editors for scalars, vectors, dicts, and Tables.jl tables persist edits as valid Julia source through `update_cell!`. Domain packages (such as `CasinoSlots.jl`) opt in through `has_visual_editor(T)` and an editor payload protocol.

## Phased implementation roadmap

1. U00. Backend sheet types: add `kind::Symbol` (`:calculation` or `:summary`) to `SheetFile` in `src/format.jl`, accept `kind` in `add_sheet!`, persist sheet kind in sheet headers, and enforce allowed cell layers per sheet type in `src/topology.jl` and `src/session.jl`.
2. U01. Local HTTP/WebSocket server, token auth, recent projects store, and `Sourcebooks.run()` launcher screen.
3. U02. Editor shell, sheet tabs with `Add Calculation Sheet` and `Add Summary Sheet`, CodeMirror 6 cells, `Shift+Enter` execution, auto-save, and module imports drawer.
4. U02.1. Dependency prep: add `REPL` output suppression for code that ends in `;`, wrap `frontend/` with `RelocatableFolders`, and add the `PrecompileTools` workload.
5. U03. Rich MIME output renderer built on `Tables`, `Base64`, `Markdown`, and `HypertextLiteral`, truncated previews, and cross-sheet error and cycle diagnostics.
6. U04. Variable explorer sidebar backed by `catalog(s)` with search, filters, jump-to-cell, and dependency highlighting.
7. U05. Distinct Calculation Sheet and Summary Sheet styling, output-first vertical summary cards with optional width metadata, and print-friendly summary sheet output.
8. U06. Built-in visual editors for core data types on `:define` cells and the extension hook for `has_visual_editor(T)`.

## Future milestones

- 2D drag-and-drop dashboard grid layout for Summary Sheets (milestone `v1`): https://github.com/adknudson/Sourcebooks.jl/issues/18
