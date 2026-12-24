# Architecture

Sourcebooks splits notebook state from workbook execution across one local
server process and a pool of Malt project workers. The repository holds three
packages.

| Package | Owns |
| --- | --- |
| `Sourcebooks` | Notebook model, project files, topology, reactive plans, saved rendering, stored render snapshots, catalog state, payloads and diffs, HTTP and WebSocket routes, package jobs, worker lifecycle, and stored session frames. |
| `SourcebooksRunner` | One workspace module per worker, cell execution, log capture, method tracking, output formatting, table pages, completions, docs, value reads, and the typed worker protocol. |
| `SourcebooksVisualEditorInterface` | Public visual editor trait and descriptor types shared with plugin packages. |

The dependency direction is `Sourcebooks -> SourcebooksRunner ->
SourcebooksVisualEditorInterface`. `SourcebooksRunner` must not import
`Sourcebooks`, HTTP, Malt, Pkg, JSON, MIMEs, MsgPack, or RelocatableFolders.
A test in the fast suite enforces this boundary.

## What stays where

The server owns the authoritative notebook:

- `Session` holds cells, sheets, project metadata, topology, statuses, outputs,
  diagnostics, logs, runtimes, symbol links, value summaries, and the compiled
  reactive state.
- `plan_change` computes the stale cells, symbols, methods, and rerun order
  without touching a workspace.
- Payload building, catalog previews, revision fingerprints, and session
  frames run on the server. A client receives a server frame before a worker
  is required.
- Files on disk remain the source of truth. The server writes project files
  after successful edits and reads them when opening or restarting a project.

The runner owns only runtime state:

- `Workspace` holds a workspace module, method records, last source per cell,
  and last raw output per cell. It holds no notebook structure or cell
  metadata.
- The runner never keeps notebook state between requests. The server sends
  what to clear, reset, or execute and merges the returned results into its
  own model.
- Values stay in the workspace. The server stores formatted outputs and compact
  value summaries.

## Worker protocol

All requests and responses are concrete types in
`lib/SourcebooksRunner/src/protocol.jl`. Malt sends one request at a time and gets
one typed response. Expected failures return `ErrorResponse` with a
`RunnerError` code and message. Unexpected failures throw so the server can
treat the worker as lost.

Requests cover:

- `OpenWorkspace`: point the worker at a project, create the module, and run
  module imports.
- `RunCells`: evaluate a batch of `CellSpec` values. Each spec carries the cell
  ID, source, file path, method paths, defined symbols, and output suppression.
  The runner stops after the first failed cell and returns one compact
  `CellResult` per executed cell.
- `ClearWorkspace`: remove named bindings and clear methods, docstrings, and
  stored outputs for named cells.
- `CompleteRequest`, `DocsRequest`, `OutputPageRequest`, `ValueRequest`, and
  `FormatCellRequest`: answer workspace queries without changing the model.
- `Ping` and `CloseWorkspace`: check liveness and drop the workspace.

Responses return per-cell status, formatted output, structured error, logs,
runtime, and value summaries. They never return a full session snapshot.

## Request flows

### Opening a project

1. `open_session!` reads and analyzes the project on the server, loads the
   stored render snapshot when one matches, and builds an initial `Session`.
   Cells that match the snapshot show its output and every cell is marked
   stale. An opened session starts paused and starts no worker. A newly
   created project starts its worker immediately after opening.
2. Opening a project that is already live returns the existing session. It
   does not pause or restart the running workspace.
3. Clicking **Run code** sends `start_project`, which starts hydration. The
   server starts a worker, sends `OpenWorkspace`, and sends `RunCells` in small
   batches. Each batch updates the server model, removes finished cells from
   the stale set, keeps stored output for the cells that still wait, and
   broadcasts a partial frame.
4. The final batch installs a ready frame with no stale markers and writes a
   fresh snapshot.

Editor and package actions wait for hydration before they touch the runner. An
action on a paused session returns a `paused` error until the editor sends the
`start_project` action.

### Stored render snapshots

The server writes one JSON snapshot per project at
`<config directory>/projects/<project key>/snapshot.json`. The file sits
outside the project tree, so it needs no `.gitignore` entry and Git never
commits it. Each cell entry holds `source_hash`, `mime`, `body`, and optional
display flags. The file also stores the schema version, the output renderer
version, and the canonical project root.

The snapshot is display-only. The server applies an entry only when the cell
ID, the source hash, and the `ok` status match the current project. It never
marks stored output fresh. The stored root must also match the opened project,
so one project never shows another project's outputs. Missing, corrupt, stale,
foreign, and oversized files fall back to an empty frame.

The writer stores whole cells in cell-ID order until the file reaches
`MAX_SNAPSHOT_BYTES`. A rewritten snapshot replaces the previous file, so each
cell has at most one entry and removed or failed cells drop their old output.

### Editing a cell

1. The action mutates a candidate copy of the project or sheets.
2. `plan_change` computes the affected cells, stale symbols, methods to clear,
   and rerun order.
3. The server sends `ClearWorkspace` or `OpenWorkspace`, then `RunCells` batches.
   A failed cell blocks its dependents in the server model.
4. The server merges results, saves the project files, builds a new payload,
   computes a revision frame, and broadcasts it to subscribed clients.

### Worker loss and recovery

If a worker process stops, the server keeps the session model and its last
payload. `runner_status` becomes `:lost`, and cells in the stored frame are
marked stale. A fresh worker recovers by receiving `OpenWorkspace` and
rerunning the server model with `restart!`. The `start_project` action starts
the same recovery in the background for a lost or paused session.

## Error mapping

Expected runner failures use stable codes such as `invalid_argument`,
`not_found`, `import_error`, and `evaluation_error`. The server adapter maps
them into WebSocket error responses. Transport failures map to
`WorkerLostError` and mark the session stale instead of deleting the model.

## Adding code

- Put parsing, file output, topology, planning, payloads, diffs, and route
  behavior in `Sourcebooks`.
- Put workspace evaluation, formatting, and runtime-only queries in
  `SourcebooksRunner`.
- Add a new worker operation as a request and response pair in
  `lib/SourcebooksRunner/src/protocol.jl`, a handler in `host.jl`, and a server
  adapter call. Do not add dictionary envelopes or full snapshots.
- Keep saved package files independent of Sourcebooks. Loading a saved project
  in plain Julia must agree with Sourcebooks values and errors.
