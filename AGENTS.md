# AGENTS.md

## What this project is

Sourcebooks.jl is a Pluto-style reactive Julia backend for workbook projects
structured as standard Julia packages. A project has `Project.toml`, a module
entry file (`src/<Name>.jl`), and one included `.jl` file per sheet tab.
Comment markers store cell UUIDs, layer metadata, cell display order, and UI
tab order. Code saves in dependency order so `using <Name>` and `Pkg.test()`
run in plain Julia without Sourcebooks installed. When a cell changes in a live
session, the engine reruns only that cell and its dependents.

The design is a domain-agnostic reactive workbook kernel with two layers.
Calculation holds inputs, functions, and derived values. Summary holds layout
and reporting code. Summary code never feeds calculation. A browser UI
and a local server sit on top of this backend. A standalone desktop app is a
later option, and the first domain plugin will cover casino and slot math. Read
`README.md` for the design rationale.

## Status

Sourcebooks.jl is unreleased and under active development. Every API, file
format, and protocol is unstable. Breaking changes are allowed and expected.
Do not add deprecation paths, compatibility shims, or migration code unless the
task asks for them.

## Pluto parity

Pluto.jl is the reference implementation for the reactive notebook model. When
a design question has a Pluto equivalent, read the Pluto source and keep parity
unless Sourcebooks has a concrete reason to differ. Parity matters most for the
server model, the frontend architecture, session actions, the notebook file
format, reactivity, and package environment handling.

`.agents/PLUTO_MODEL.md` maps Pluto's model and names the files that implement
each part. Read it before you change the server, the frontend, the WebSocket
protocol, or the saved file format.

## Where to look

| Path | Holds |
| --- | --- |
| `README.md` | What the project is, the design rationale, and how to run it. |
| `.agents/PLUTO_MODEL.md` | Overview of Pluto.jl internals: reactivity, workspaces, server, frontend, and file format. Read before a parity decision. |
| `Sourcebooks/src/` | Engine code. The module entry point is `Sourcebooks/src/Sourcebooks.jl`. |
| `Sourcebooks/src/server/` | Local HTTP and WebSocket launcher, token auth, and recent projects store. |
| `Sourcebooks/frontend/` | Buildless browser assets served by the launcher. |
| `Sourcebooks/test/` | Test items, run through `Sourcebooks/test/runtests.jl` with TestItemRunner. |
| `examples/reactive_project/` | Reference multi-sheet Sourcebooks package (`ReactiveProject`) with its own `test/runtests.jl`. |
| `benchmark/` | Reactivity benchmark and recorded baseline. |
| `Sourcebooks/Project.toml` | Package metadata and dependencies. |
| `SourcebooksVisualEditorInterface/` | Visual editor contract, descriptor types, and trait function. |

## Current state

The reactive backend queue is complete. The engine, local server, editor shell,
and dependency prep are in place. Work follows the open issues on GitHub.
`examples/reactive_project/` remains the reference package. Use Julia 1.13.4 for
the reference run.

## Public API

The backend contract is implemented. The short version:

| Function | Purpose |
| --- | --- |
| `Cell(code; id, sheet, layer, folded, disabled, metadata)` | Construct one reactive cell (`:calculation` or `:summary`). |
| `open_project(root)` and `new_project(root; name, imports)` | Load or create a package and evaluate runnable cells once. A new project starts with one calculation sheet, `sheet1.jl`. `normalize_module_name(name)` builds a Julia module name from a project folder name. |
| `save_project(s, root=s.root)` | Save `src/<Name>.jl` and sheet `.jl` files in topological execution order with display-order footers. |
| `restart!(s)` | Replace the workspace and rerun every runnable cell. |
| `add_sheet!`, `delete_sheet!`, `move_sheet!`, `set_imports!` | Manage sheet tabs and module-level `using`/`import` statements. |
| `add_cell!`, `update_cell!`, `delete_cell!`, `move_cell!`, `set_disabled!`, `set_folded!` | Edit or reorder cells and recompute only affected dependents. |
| `inspect(s)` and `inspect(s, target)` | Read project, sheet, cell, or symbol status, diagnostics, and stats. |
| `value(s, target)` | Return a cell output (`UUID`) or bound value (`Symbol`) only when `:ok`. |
| `catalog(s)` and `has_visual_editor(T)` | Inspect active bindings and opt-in visual-editor traits for UI extensions. |
| `run(; host, port, launch_browser)` | Start the local launcher in the default browser. |

Project status is `:ready`, `:partial`, or `:invalid`.
Cell status is `:ok`, `:error`, `:blocked`, or `:disabled`.

## UI model

- The editor auto-saves through `save_project(s)` after every cell, sheet, import, or layout change.
- Tabs are Calculation Sheets or Summary Sheets. A summary sheet holds only summary cells and can print as a report.
- The frontend is buildless ES modules with Preact, `htm`, and CodeMirror 6, served by the local server.
- The variable explorer reads `catalog(s)` and jumps to the cell that defines a symbol.

## Commands

Run the package tests from the repository root:

```sh
julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'
```

`SOURCEBOOKS_TEST_TAGS` selects test items by tag and is empty by default,
which runs everything. Each item carries one area tag (`format`, `topology`,
`reactivity`, `session_open`, `catalog`, `completions`, `docs`, `statistics`,
`logs`, `restart`, `package_parity`, `fresh_process`, `server`) and one speed tag
(`fast` or `slow`). Pass a comma-separated list; an item runs when it matches any
one tag. `server` items are the only `slow` ones. Use one area while you work on
a feature:

```sh
SOURCEBOOKS_TEST_TAGS=format julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'
SOURCEBOOKS_TEST_TAGS=catalog,statistics julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'
SOURCEBOOKS_TEST_TAGS=slow julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'
```

The Julia VS Code extension discovers every test item and can run one item, a
file, or a tag. If TestItemApp is installed (`pkg> app add TestItemApp`), run the
same items in parallel with `juliati --filter ':format in tags'`.

Run the example package tests in plain Julia:

```sh
julia --startup-file=no --project=examples/reactive_project -e 'using Pkg; Pkg.test()'
```

Run the reactivity benchmark:

```sh
julia --project=Sourcebooks benchmark/reactivity.jl
```

## Workflow

### Test-driven development

Write the failing test first for any change that carries logic: file parsing
and serialization, topology and layer checks, evaluation, incremental edits,
catalog inspection, and statistics. Add `@testitem` blocks to the test file for
that area, with the area tag and the `:fast` tag. They are self-contained: put
shared imports, constants, and helpers in a `@testsnippet` and list it in the
item's `setup`. Then write the smallest implementation that passes. Run the tag
for the changed area while you iterate. Run the full suite (no
`SOURCEBOOKS_TEST_TAGS`) as the final check before you open the pull request.

Some changes do not need a new unit test: documentation, configuration, CI
wiring, formatting, and pure scaffolding. Skip the test for those, and say why
in the pull request.

### Branches and commits

- Start from an up-to-date `main`:
  `git switch main && git pull --ff-only`
- Create one branch per distinct feature or issue:
  `git switch -c feat/output-renderer`
- Commit each distinct group of edits as its own commit. Keep a test and the
  code it covers in the same commit when they form one change. Do not bundle
  unrelated edits.
- Write imperative commit messages that name the change, for example
  `Add Sourcebooks sheet and cell serializer`.
- Push the branch when the work is ready for review.

### Pull requests

Open one pull request per branch, targeted at `main`:

```sh
gh pr create --fill
```

Then stop and wait. The user reviews and merges. Do not merge the pull request
yourself, and do not start the next phase until the user merges this one. After
the merge, update `main`, delete the branch, and begin the next phase on a new
branch.

### Scope

Take one open issue at a time. Keep changes inside the files the issue lists,
unless a small supporting change is needed. Do not add a domain plugin or a
parallel graph executor.

## Code and documentation style

### Doc strings

Write doc strings for a human reader and apply the `ste80-humanizer` skill. Use
plain words, short sentences, and active voice. Put one idea in each sentence.
Keep the writer's natural voice and do not make the text robotic.

### Internal comments

Write comments inside functions, tests, and CI for a developer or an agent that
must parse them without asking. Apply the `asd-ste100` skill. Name the actor,
use simple tenses, avoid semicolons, and keep noun stacks to three words or
fewer. Comment the reason for surprising logic, not each line. Skip comments
that only restate the code.

### General

- Keep code, commands, paths, identifiers, numbers, and units exact.
- Prefer one term for one thing across a file.
- Add a package only when the change that needs it lands. Do not add a dependency for a future feature.
- Do not commit generated files. `Manifest*.toml` stays ignored, except
  `examples/reactive_project/Manifest.toml` under its narrow `.gitignore`
  exception.
- Do not commit unrelated working-tree changes.

## Invariants

- Saved package files are authoritative and run as standard Julia without
  Sourcebooks installed. Cached results live in memory only.
- The engine never activates an environment or installs packages.
- Static dependencies come from Julia syntax through `ExpressionExplorer.jl`
  and `PlutoDependencyExplorer.jl`.
- Top-level value dependencies across sheets form a directed acyclic graph so
  `src/<Name>.jl` can order `include` statements validly.
- Editing or deleting a cell removes bindings it no longer defines before
  dependents rerun.
- Transforms treat their arguments as read-only, and callers must not mutate
  values returned by the engine.
- Summary code never feeds calculation.
- Loading a saved project in plain Julia and evaluating it in a Sourcebooks
  session must agree on values and errors.
