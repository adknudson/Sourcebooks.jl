# Pluto.jl model

Reference notes for Sourcebooks.jl. Pluto.jl is the model for the reactive
notebook, so this document explains how the original solves each problem and
which packages do the work in each area.

Source: `JuliaPluto/Pluto.jl`, branch `main`, commit `db2a5cd`, reviewed
2026-12-06. Package names come from `Project.toml` and the import lines in the
cited files.

## How to use these notes

Read the matching section before you change a Sourcebooks layer. Keep parity
with Pluto unless Sourcebooks has a concrete reason to differ. Two differences
are already deliberate:

- Sourcebooks saves a Julia package with a module. Pluto saves a plain script.
- Sourcebooks never activates an environment or installs packages. Pluto runs
  a package manager for each notebook.

The package section below is background for the second difference. It does not
change the Sourcebooks rule.

## 1. Notebook model and saved file

`Notebook` (`src/notebook/Notebook.jl`) is the in-memory notebook. It holds
`cells_dict::Dict{UUID,Cell}`, `cell_order::Vector{UUID}`, `path`,
`notebook_id`, `topology`, cached order and dependency data,
`pendingupdates::Channel`, `executetoken`, notebook metadata, and
package-manager state.

`Cell` (`src/notebook/Cell.jl`) holds `cell_id::UUID`, `code`, `code_folded`,
`output`, `queued`, `running`, `published_objects`, `logs`, `errored`,
`runtime`, dependencies, and `metadata`. The metadata keys are `disabled`,
`show_logs`, and `skip_as_script`. A cell goes inside a comment block when it
is disabled, skipped as a script, or depends on such a cell. The rule is
`must_be_commented_in_file`.

`src/notebook/saving and loading.jl` owns the file format:

- File header: `### A Pluto.jl notebook ###`.
- Notebook metadata lines start with `#> `.
- A cell starts with `# ╔═╡ <uuid>`.
- Cell metadata lines start with `# ╠═╡ ` and hold TOML.
- Disabled content sits between `#=╠═╡` and `╠═╡ =#`.
- The display order footer starts with `# ╔═╡ Cell order:`. `# ╠═` marks an
  expanded cell and `# ╟─` marks a folded cell.
- Package data uses two fixed cells, `UUID(1)` and `UUID(2)`, with the
  variables `PLUTO_PROJECT_TOML_CONTENTS` and
  `PLUTO_MANIFEST_TOML_CONTENTS`.

Cells save in topological order, not display order. This lets
`julia notebook.jl` run without Pluto. The footer restores display order and
folded state. A missing or duplicate UUID gets a fresh `uuid1()`. Pluto adds
`using Markdown` and `using InteractiveUtils` to the saved file, plus a mock
`@bind` when the notebook uses it.

Packages: `TOML` writes metadata, and `UUIDs` supplies cell and notebook IDs.

## 2. Reactivity and execution

`ExpressionExplorer` analyses one expression. It reports definitions,
references, functions with signatures, and functions without signatures.
`PlutoDependencyExplorer` builds the notebook graph. `NotebookTopology`
(`PlutoDependencyExplorer/src/Topology.jl`) holds nodes, code, unresolved
cells, order, and disabled cells. `TopologicalOrder` separates runnable cells
from errable cells.

`src/evaluation/Run.jl` drives a run. `update_save_run!` refreshes the topology,
refreshes the dependency cache, saves the notebook, and calls
`run_reactive_core!`. That function takes the union of the old and new runnable
sets, removes deactivated and errable cells, deletes the bindings and methods
that cells owned, and reruns the rest. Deleting the old bindings prevents a
stale value from satisfying a new reference.

Multiple definitions of one symbol mark the competing cells as errable with
`MultipleDefinitionsError`. A cycle marks its cells with
`CyclicReferenceError`. Cell code is parsed with a filename that contains the
cell UUID (`pluto_filename` in `src/analysis/Parse.jl`).

Packages: `ExpressionExplorer`, `PlutoDependencyExplorer`, `LRUCache` for
cached order data, and `REPL` for `ends_with_semicolon` output suppression.

## 3. Workspaces

`src/webserver/Session.jl` holds `ServerSession` and `ClientSession`. A
`ServerSession` owns `notebooks::Dict{UUID,Notebook}`, connected clients, the
access secret, and options.

`src/evaluation/WorkspaceManager.jl` gives each notebook one `Workspace`. By
default it runs in a separate Malt worker process
(`WORKSPACE_USE_DISTRIBUTED_DEFAULT = true` in `src/Configuration.jl`). The
in-process path exists for the offline renderer and for debugging. Each run
creates a fresh workspace module and copies unaffected values and imports into
it with `PlutoRunner.move_vars`. Cell code runs through
`PlutoRunner.run_expression`. The worker formats the result and returns a
`FormattedCellResult`, which the server stores with `set_output!`.

`PlutoRunner` is an internal package at
`src/runner/PlutoRunner/src/PlutoRunner.jl`. It has no non-stdlib dependencies
by design.

Packages: `Malt` for workers, `SHA` to hash the loader path and `Project.toml`
contents, the optional `Distributed` stdlib for
`workspace_use_distributed_stdlib`, and the internal `PlutoRunner` package.

## 4. Session actions and WebSocket protocol

`src/webserver/SessionActions.jl` defines the lifecycle actions `open`, `new`,
`add`, `shutdown`, `move`, and `save_upload`. `src/webserver/Router.jl`
exposes them as `GET` and `POST` routes under `/open`, `/new`, `/shutdown`,
and `/move`, plus `/notebooklist`, `/notebookfile`, `/statefile`,
`/notebookexport`, and `/notebookupload`.

WebSocket handlers live in `src/webserver/Dynamic.jl` in the
`responses::Dict{Symbol,Function}` table. `process_ws_message`
(`src/webserver/WebServer.jl`) reads `client_id`, `type`, `request_id`,
optional `notebook_id`, and `body`, then calls the matching handler. Each
request has an ID, so a client can wait for its reply.

Messages are binary MessagePack. The server packs through
`src/webserver/PutUpdates.jl`.

The editor does not call one action per cell edit. It sends `:update_notebook`
with a list of JSON patches, and the server replies with `:notebook_diff`
patches. `Firebasey` applies and creates the patches on the server. The other
handlers cover `:connect`, `:ping`, `:run_multiple_cells`, `:interrupt_all`,
`:shutdown_notebook`, `:restart_process`, `:reshow_cell`,
`:get_all_notebooks`, `:current_time`, `:reset_shared_state`, and the
`:nbpkg_*` package actions. There is no `:save` action and no `:update_cell`
action. A cell edit is a patch to `cell_inputs/<uuid>/code`, and saving is a
server reaction to that patch.

Packages: `HTTP` for the WebSocket, `MsgPack` for the wire format, and the
internal `Firebasey` module for patches. `Firebasey` is a Pluto notebook file
that Pluto includes as a module.

## 5. Server model

`src/webserver/WebServer.jl` uses HTTP.jl. `Pluto.run(options)` builds a
`ServerSession` and calls `run!`. One listener serves both HTTP and WebSocket
traffic (`http_listen!` and the upgrade path). The port starts at 1234 and
increments until one is free. `HTTP.Router` serves the editor, the API, sample
files, exports, uploads, and a static asset fallback from
`frontend_directory()`.

One server can hold many notebooks in `session.notebooks`. Opening a path that
is already open raises `NotebookIsRunningException`, and the router sends the
client to the running notebook. `shutdown` removes the notebook, closes its
streams, and stops its workspace.

The launch URL carries a random 8-character secret. `Authentication.jl`
accepts it as a query parameter or in a `secret` cookie. Both
`require_secret_for_access` and `require_secret_for_open_links` default to
`true`.

Packages: `HTTP`, `Sockets` for the listener, `Configurations` for typed
options, `MIMEs` for content types, `Markdown` for escaping HTML, and
`RelocatableFolders` for asset paths.

## 6. Frontend

The frontend is buildless in development and bundled for release. Files under
`frontend/imports/` wrap each third-party browser dependency in a small ES
module with a pinned CDN URL. `frontend-bundler/` uses Parcel 2 and a custom
resolver to inline those URLs into `frontend-dist/`.

`frontend/editor.js` boots the editor. `frontend/components/Editor.js` owns the
state and actions. `Notebook.js` renders cells, `CellInput.js` hosts
CodeMirror, and `CellOutput.js` picks a renderer by MIME type. The main
libraries are Preact with htm, immer, CodeMirror 6, msgpack-lite, DOMPurify,
lodash, highlight.js, and AnsiUp.

State moves in one direction. `notebook_to_js`
(`src/webserver/Dynamic.jl`) builds a snapshot with `cell_inputs`,
`cell_results`, `cell_order`, `bonds`, `metadata`, `nbpkg`, and dependency
data. The server diffs the snapshot with `Firebasey.diff` and sends
`:notebook_diff`. The client applies patches with `applyPatches`. A local edit
uses `produceWithPatches` and sends the patches in `:update_notebook`.

`CellOutput.js` handles images, `text/html` with sanitization or an iframe,
`text/plain`, and the Pluto MIME types for trees, tables, parse errors, stack
traces, React DOM elements, and Div elements.

Packages: `Preact` and `htm`, `immer`, `CodeMirror` 6, `msgpack-lite`,
`DOMPurify`, `lodash`, `highlight.js`, and `AnsiUp`. The release build uses
`Parcel` and `parcel-resolver-like-a-browser`.

## 7. Package environments

Pluto manages one environment per notebook. `src/packages/PkgCompat.jl` makes a
`PkgContext` from a temporary directory under Scratch.
`src/packages/Packages.jl` reads package use from the topology and runs
`Pkg.add`, `Pkg.rm`, `Pkg.instantiate`, and `Pkg.precompile`.

The manager turns itself off when notebook code references `Pkg.activate`,
`Pkg.add`, `Pkg.develop`, `TestEnv.activate`, or a DrWatson activation helper.
The check is `use_plutopkg`. Project and Manifest files embed in the notebook
file and restore into the temporary directory on load.

Pluto has no code sandbox. Access control and Safe Preview are the protections.
A notebook loaded from a URL or another risky source gets
`risky_file_source` metadata and starts in `waiting_for_permission`. HTML
output is sanitized in the frontend. Package installation runs arbitrary code
in the server process.

Packages: `Pkg`, `Scratch`, `GracefulPkg`, `RegistryInstances`, `Downloads`,
`TOML`, `Logging`, `LoggingExtras`, and `ExpressionExplorer` for package-name
detection.

## 8. Persistence and autosave

`update_save_run!` saves before it runs the notebook. The server also saves
after state patches that change file-only fields, such as the path, cell order,
or metadata. `disable_writing_notebook_files` turns saving off, and a
`FileSaveEvent` reports each save.

External reload is off by default (`AUTO_RELOAD_FROM_FILE_DEFAULT = false`).
When it is on, `FileWatching.watch_file` watches the path and
`update_from_file` refreshes the notebook. A 0.4 second cooldown prevents a
reload right after Pluto saves.

Cell order and folded state live in the footer. Notebook metadata lives in
`#>` lines. The open notebook list lives in `ServerSession.notebooks` and has
no saved order field. This last point is an inference from the file format.

Packages: `FileWatching`, `TOML`, and `UUIDs`.

## Parity candidates for Sourcebooks

1. Save plain Julia in dependency order and store display order in a footer.
2. Use UUID cell IDs and TOML metadata. Comment out disabled cells and their
   dependents.
3. Keep one topology snapshot per edit and reuse it for ordering and diffing.
4. Rerun the old and new dependents, and delete stale bindings before
   evaluation.
5. Replace the workspace module on each run and move unaffected values
   forward.
6. Use one shared state dictionary, JSON patches, one WebSocket, and binary
   MessagePack.
7. Serve the editor and the API from one HTTP server and one port.
8. Use a random secret in a URL parameter and an HttpOnly cookie.
9. Keep the frontend buildless with pinned import wrappers, and bundle for
   release.
10. Give each project a package environment only if Sourcebooks changes its
    no-environment rule.

## Where to read the source

| Topic | File |
| --- | --- |
| Notebook and cell structs | `src/notebook/Notebook.jl`, `src/notebook/Cell.jl` |
| Save and load format | `src/notebook/saving and loading.jl` |
| Parsing and stack trace names | `src/analysis/Parse.jl` |
| Reactive run | `src/evaluation/Run.jl` |
| Workspace and workers | `src/evaluation/WorkspaceManager.jl` |
| Session actions | `src/webserver/SessionActions.jl` |
| WebSocket handlers | `src/webserver/Dynamic.jl` |
| HTTP server and upgrade | `src/webserver/WebServer.jl` |
| Routes | `src/webserver/Router.jl` |
| Authentication | `src/webserver/Authentication.jl` |
| Package manager | `src/packages/PkgCompat.jl`, `src/packages/Packages.jl` |
| Configuration defaults | `src/Configuration.jl` |
| Frontend entry points | `frontend/editor.js`, `frontend/components/Editor.js` |
| Frontend dependencies | `frontend/imports/`, `frontend-bundler/` |
