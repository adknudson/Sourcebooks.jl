# Pluto.jl dependencies review

Source: https://github.com/JuliaPluto/Pluto.jl/blob/main/Project.toml (Pluto `v1.1.0`, reviewed 2026-12-06)

Pluto.jl lists 32 packages in `[deps]`. Sourcebooks.jl already depends on 8 of them (`Dates`, `ExpressionExplorer`, `HTTP`, `MsgPack`, `PlutoDependencyExplorer`, `Random`, `TOML`, and `UUIDs`). Of the remaining 24, these 15 packages add the most value to Sourcebooks' backend and browser UI (`UI_PLAN.md`).

## Recommended packages

| Package | How Pluto uses it | How Sourcebooks can use it |
| --- | --- | --- |
| `Tables` | Powers a lazy, paginated table viewer in `PlutoRunner` via `Tables.rows` and `Tables.schema` without forcing dependency conflicts on user code. | Drive paginated table previews in the MIME renderer (U03) and the built-in table editor for eligible assignments on calculation sheets (U06). |
| `Malt` | Runs each notebook workspace in an isolated worker process (`Malt.Worker` or `Malt.InProcessWorker`) so crashes and interrupts stay isolated. | Run each open project in its own worker process so users can interrupt long calculations and recover from crashes without stopping the launcher. |
| `REPL` (stdlib) | Provides code and file path completions (`REPL.REPLCompletions`), docstring lookups, and trailing-semicolon output suppression (`ends_with_semicolon`). | Expand CodeMirror 6 autocomplete (U02) beyond `catalog(s)` names to full Julia expressions and paths, add docstring lookups, and hide outputs ending in `;`. |
| `PrecompileTools` | Runs `@compile_workload` on cell parsing, topology sorting, MsgPack packing, and server setup during precompilation. | Cut startup and first-edit latency for `Sourcebooks.run()`, `open_project`, `analyze`, and `MsgPack` encoding. |
| `PrecompileSignatures` | Calls `@precompile_signatures(Pluto)` to precompile method signatures across the module. | Precompile common `Sourcebooks` API signatures alongside `PrecompileTools` to lower time-to-first-action. |
| `RelocatableFolders` | Wraps `frontend/`, `frontend-dist/`, `sample/`, and runner paths with `@path` so assets work in sysimages and relocated depots. | Replace `default_frontend_dir()` in `src/server/state.jl` so `frontend/` and future offline bundles work in sysimages and standalone desktop apps. |
| `MIMEs` | Maps file paths to HTTP `Content-Type` headers in `Static.jl` and `Export.jl`. | Replace the hardcoded `ASSET_TYPES` dictionary in `src/server/routes.jl` and detect MIME types for project assets and cell outputs (U03). |
| `FileWatching` (stdlib) | Watches notebook `.jl` files with `watch_file` to auto-reload external edits into a live session. | Watch sheet `.jl` files and `Project.toml` so external IDE edits or git branch switches stay in sync with the live session. |
| `Markdown` (stdlib) | Loads `Markdown` into workspaces for `md"..."` cells, renders Markdown and LaTeX to HTML, and escapes HTML with `htmlesc`. | Support `md"..."` notes and formatted Summary Sheet prose (U03, U05), render docstrings, and escape HTML safely. |
| `HypertextLiteral` | Builds escaped HTML for static notebook exports and frontmatter headers. | Generate escaped HTML for custom output renderers (U03), standalone HTML exports of Summary Sheets (U05), and visual editor markup. |
| `Base64` (stdlib) | Encodes binary files and images into `data:` URLs for exports and frontend delivery. | Encode binary outputs such as `image/png` for browser display (U03) and self-contained Summary Sheet exports (U05). |
| `Configurations` | Defines typed `@option` structs for `Pluto.run` settings with keyword-argument and TOML support. | Replace the growing keyword list in `Sourcebooks.run` and `start_server` with typed options that load from `config.toml`. |
| `LoggingExtras` and `Logging` (stdlib) | Wraps loggers with `TeeLogger` and `ActiveFilteredLogger` to capture and filter logs for the UI. | Capture `@info` and `@warn` logs per cell for display on cell cards while keeping server logs in the terminal. |
| `LRUCache` | Caches recent `TopologicalOrder` results by topology hash to skip repeated sorting. | Cache `ProjectTopology` results or rendered MIME payloads so unchanged cells do not re-analyze or re-serialize on UI refreshes. |

## Skipped packages

- `Pkg`, `GracefulPkg`, `RegistryInstances`, and `Downloads` power Pluto's built-in package manager. They conflict with Sourcebooks' rule that the engine never activates environments or installs packages.
- `URIs` is already available through `HTTP.URI`.
- `Scratch`, `Sockets`, `SHA`, and `InteractiveUtils` cover narrow internal helpers that Sourcebooks does not currently need.
