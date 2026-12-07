# Sourcebooks.jl: reactive workbook backend plan

Build a Pluto-style reactive Julia backend for Sourcebooks projects. A Sourcebooks project is a standard Julia package on disk (`Project.toml`, `src/<Package>.jl`, and one `.jl` file per sheet tab included into the module). Sheet comments store cell UUIDs, optional layer metadata, and display order, while code saves in dependency order so `using <Package>` and `Pkg.test()` work in standard Julia without Sourcebooks installed. When a cell changes in a live session, the engine reruns only that cell and its dependents.

## Scope and UI roadmap

This plan covers the reactive backend only. A browser UI or standalone desktop app comes next as a separate layer on top of this package.

The backend exposes every operation that the future interface needs:

- Open, create, and save multi-sheet Sourcebooks package projects.
- Manage UI tabs as sheet `.jl` files (`add_sheet!`, `move_sheet!`, `delete_sheet!`) and manage cells by UUID (`add_cell!`, `update_cell!`, `move_cell!`, `set_folded!`, `set_disabled!`, `delete_cell!`).
- Enforce the three Sourcebooks layers from `ref/`: Define, Transform, and Summary.
- Expose a live symbol catalog and opt-in visual-editor traits so UI packages can attach type editors through Julia package extensions without putting UI code on the calculation path.

Cells can read external data with any Julia package (`TOML`, `CSV`, `JSON3`, `Arrow`, and other JuliaIO readers). A separate file-watching input layer is out of scope for this MVP.

## How to assign the work

Assign one task from the queue below at a time. T01 replaces the earlier declaration and loader scaffold on `main`. Each later task requires all preceding acceptance checks to pass.

1. Read the shared contract, the example in `examples/reactive_project/`, and the assigned task. Inspect the listed files before editing them.
2. Implement only that task. Add its tests to `test/runtests.jl` or the task's test file. Tasks may add includes and exports to `src/Sourcebooks.jl` and dependencies to `Project.toml`.
3. From the repository root, run `julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'`. Use Julia 1.13.4 for the reference run.
4. Open one pull request per branch against `main` and wait for review before starting the next task.

## Shared contract

### Project layout and file format

A Sourcebooks project is an ordinary Julia package directory with `Project.toml` (and `Manifest.toml` when instantiated), `src/<Name>.jl`, included sheet `.jl` files under `src/`, optional `data/`, and optional `test/runtests.jl`. The caller starts Julia in an environment that has the project's dependencies available, and the engine never activates environments or installs packages.

| File or section | Format on disk |
| --- | --- |
| `src/<Name>.jl` | Starts with `### A Sourcebooks.jl project ###` and a version comment, wraps shared `using`/`import` statements and `include("<sheet>.jl")` calls inside `module <Name> ... end`, and ends with `# ╔═╡ Sheet order:` listing `# ╠═<sheet>.jl` in UI tab order. |
| Sheet `include` order | `src/<Name>.jl` writes `include("<sheet>.jl")` in sheet dependency order so `using <Name>` loads cleanly in standard Julia even when a summary tab appears first in `# ╔═╡ Sheet order:`. |
| Sheet `.jl` header | Starts with `### A Sourcebooks.jl sheet ###` and the Sourcebooks version comment line. |
| Cell header | `# ╔═╡ <uuid>` marks the start of each cell inside a sheet file. |
| Cell metadata | Optional `# ╠═╡ <toml>` lines below the cell header store non-default metadata such as `layer = "define" \| "transform" \| "summary"` and `disabled = true`. Omitted `layer` defaults to `"transform"`. |
| Commented cells | Disabled cells and static-error cells wrap their code in `#=╠═╡ ... ╠═╡ =#` so plain Julia skips them. |
| Sheet body order | Runnable cells in each sheet save in topological order. |
| Cell display order | `# ╔═╡ Cell order:` at the bottom of each sheet lists `# ╠═<uuid>` (unfolded) or `# ╟─<uuid>` (folded) in display order. |

### Dependencies and reactive semantics

Use `ExpressionExplorer.jl` for per-cell scope and symbol analysis and `PlutoDependencyExplorer.jl` for topological scheduling, cycle detection, and duplicate-definition checks across all sheets in the module. Parse each cell with `Meta.parseall(code; filename=sheet_path)` so `@__FILE__` and `@__DIR__` match standard `include` behavior.

| Interface | Required behavior |
| --- | --- |
| `Cell(code; id, sheet, layer, folded, disabled, metadata)` | Represent one reactive cell (`Cell <: PlutoDependencyExplorer.AbstractCell`). `layer` is `:define`, `:transform`, or `:summary`. |
| `open_project(root)` and `new_project(root; name, imports, sheets)` | Load or initialize a Sourcebooks package, analyze topology across all sheets, evaluate module imports and runnable cells once in a fresh workspace `Module`, and return a `Session`. |
| `save_project(s, root=s.root)` | Write `src/<Name>.jl` with topological `include` lines and `# ╔═╡ Sheet order:`, and write each sheet file with topological cell code and `# ╔═╡ Cell order:`. |
| `add_sheet!`, `delete_sheet!`, `move_sheet!`, `set_imports!` | Add, delete, or reorder UI sheet tabs, or update module-level `using`/`import` lines. `move_sheet!` reorders tabs without rerunning any cell. |
| `add_cell!`, `update_cell!`, `delete_cell!`, `set_disabled!`, `set_folded!` | Mutate cells, update topology, clear removed bindings with `Base.delete_binding`, rerun only affected cells in topological order, and return `s`. |
| `move_cell!(s, cell_id, index; sheet)` | Reorder a cell within its sheet without rerunning cells, or move it to another sheet after validating sheet dependency order. |
| `inspect(s)` and `inspect(s, target)` | Return project status (`:ready`, `:partial`, or `:invalid`), sheets, cell states (`:ok`, `:error`, `:blocked`, or `:disabled`), symbol links, diagnostics, and stats. `target` accepts a cell `UUID` or a defined `Symbol`. |
| `value(s, target)` | Return the cell result (for a `UUID`) or bound value (for a `Symbol`) only when `:ok`. Raise an informative error otherwise. |
| `catalog(s)` and `has_visual_editor(T)` | List active bindings with symbol name, cell UUID, sheet, layer, runtime type, status, and `has_visual_editor(T)`. Defaults to `false` and never runs on the calculation path. |

Enforce these invariants across every run:

- Summary cells never feed calculation. Any `:define` or `:transform` cell that references a global defined in a `:summary` cell fails static validation with a `LayerError` and does not run.
- Top-level value dependencies across sheets must form a directed acyclic graph. If two sheets depend on each other's top-level values, validation fails with `SheetCycleError` because plain Julia cannot load each sheet with one `include` call. Mutual function calls across sheets remain valid.
- Two active cells cannot define the same global variable or conflicting method signatures (`MultipleDefinitionsError`).
- Cyclic variable dependencies fail with `CyclicReferenceError`.
- Removing or editing a cell deletes bindings it no longer defines before dependents rerun, so stale globals never linger in the workspace module.
- A runtime error in one cell marks that cell `:error` and its downstream dependents `:blocked` while independent branches still run.
- Loading a saved project with `using <Name>` in a fresh Julia process and opening or updating it in a `Sourcebooks` session must agree on all `:ok` bindings.

### Example project and expected behavior

`examples/reactive_project/` is the reference multi-sheet package (`ReactiveProject`):

- `src/ReactiveProject.jl` imports `TOML`, includes `inputs.jl`, `calculations.jl`, and `summary.jl` in dependency order, and lists `summary.jl` first in `# ╔═╡ Sheet order:`.
- `src/inputs.jl` (`:define` cells): `left` (from `data/left.toml`), `right = [5, 7]`, and `weight = 1`.
- `src/calculations.jl` (`:transform` cells): `weighted_sum(xs, w) = w * sum(xs)`, `left_sum = weighted_sum(left, weight)`, `right_sum = sum(right)`, and `total = left_sum + right_sum` (placed first in `# ╔═╡ Cell order:`).
- `src/summary.jl` (`:summary` cells): `summary_table` and `headline = "Total across branches: $(total)"`.
- `test/runtests.jl`: ordinary `Test` assertions against `ReactiveProject` without importing `Sourcebooks`.

| Action starting from a copy of `examples/reactive_project` | Expected `(left_sum, right_sum, total)` | Cells evaluated by that action |
| --- | --- | --- |
| `open_project(root)` | `(5, 12, 17)` | All 9 cells in topological order |
| `move_sheet!` or `move_cell!` within a sheet | `(5, 12, 17)` | None |
| Update `weight` cell to `weight = 2` | `(10, 12, 22)` | `weight`, `left_sum`, `total`, `summary_table`, `headline` |
| Update `weighted_sum(xs, w) = 3 * w * sum(xs)` | `(15, 12, 27)` | `weighted_sum`, `left_sum`, `total`, `summary_table`, `headline` |
| Edit `left_sum` to reference `headline` (`:summary`) | `:left_sum` errors (`LayerError`), `:total` and `:summary` dependents blocked, `:right_sum` stays `12` | None of the invalid branch |

## Implementation queue

### T01. Replace declaration scaffolding with multi-sheet and Pluto-cell file I/O

**Files:** `Project.toml`, `src/Sourcebooks.jl`, `src/cells.jl`, `src/format.jl`, `test/runtests.jl`, `test/format.jl` (remove `src/declarations.jl`, `src/graph.jl`, `src/loader.jl`, and their old test files).

Add `UUIDs`, `TOML`, `ExpressionExplorer`, and `PlutoDependencyExplorer` to `Project.toml`. Define `Cell <: PlutoDependencyExplorer.AbstractCell` and sheet/project file representations. Implement parsers and writers for `src/<Name>.jl` (`module` imports, `include` lines, `# ╔═╡ Sheet order:`) and Sourcebooks sheet files (`# ╔═╡`, `# ╠═╡`, `#=╠═╡ ... ╠═╡ =#`, `# ╔═╡ Cell order:`).

**Pass when:** Loading and saving `examples/reactive_project/` round-trips module imports, sheet order, cell UUIDs, code, layer metadata, folded state, disabled blocks, and display order without executing user code.

### T02. Analyze cross-sheet topology and enforce layer and sheet-DAG rules

**Files:** `src/topology.jl`, `test/topology.jl`.

Build `ProjectTopology` around `PlutoDependencyExplorer.NotebookTopology` across all sheets. Parse cells with `Meta.parseall` and compute cell execution order and topological sheet `include` order. Detect syntax errors, `CyclicReferenceError`, `MultipleDefinitionsError`, `LayerError` (`:summary` feeding `:define` or `:transform`), and `SheetCycleError` (mutual top-level value dependencies between sheets, while allowing mutual function calls across sheets).

**Pass when:** Out-of-order cells and tabs sort into valid execution and `include` order without running user code. Every static error names the offending sheets, cells, and symbols.

### T03. Evaluate a full project session

**Files:** `src/session.jl`, `test/session_open.jl`.

Implement `open_project`, `new_project`, `inspect`, and `value`. Create a fresh workspace `Module` and evaluate module-level `using`/`import` lines first. Then evaluate runnable cells in topological order with `Base.invokelatest` and per-sheet `filename` line numbers so `@__DIR__` resolves to `src/`. Record per-cell output, defined symbols, runtime, and status (`:ok`, `:error`, `:blocked`, `:disabled`).

**Pass when:** `open_project("examples/reactive_project")` yields `:ready` with `value(s, :total) == 17` and `value(s, :headline) == "Total across branches: 17"`. A throwing cell marks itself `:error` and its descendants `:blocked` while independent branches stay `:ok`.

### T04. Recompute incrementally on cell and sheet edits

**Files:** `src/session.jl`, `test/reactivity.jl`.

Implement `add_cell!`, `update_cell!`, `delete_cell!`, `move_cell!`, `set_disabled!`, `set_folded!`, `add_sheet!`, `delete_sheet!`, `move_sheet!`, and `set_imports!`. Diff old and new definitions before running affected cells, and clear removed bindings from the workspace module with `Base.delete_binding`. Re-evaluate only edited roots and their transitive dependents (plus cells affected by removed bindings).

**Pass when:** Every row in the example behavior table matches both values and evaluated cell lists. Reordering tabs or cells within a sheet runs zero cells. Deleting a cell or sheet clears its bindings so former dependents fail cleanly with `UndefVarError`. Redefining a `struct` or helper function updates downstream cells in the same session.

### T05. Save topological package files and verify plain-Julia parity

**Files:** `src/format.jl`, `src/session.jl`, `test/package_parity.jl`.

Implement `save_project(s, root=s.root)`. Write `src/<Name>.jl` with `include` statements in topological sheet order and `# ╔═╡ Sheet order:` in UI tab order. Write each sheet file with runnable cells in topological order, disabled or static-error cells wrapped in `#=╠═╡ ... ╠═╡ =#`, and `# ╔═╡ Cell order:` in display order.

**Pass when:** A project saved after reordering tabs and cells loads cleanly as a plain Julia module (`Base.include` on `src/<Name>.jl`) and agrees with `open_project` on every `:ok` binding. Re-opening the saved project preserves both sheet tab order and cell display order.

### T06. Expose the symbol catalog and visual-editor traits

**Files:** `src/catalog.jl`, `test/catalog.jl`.

Implement `catalog(s)` to return ordered entries for all active bindings: symbol name, cell UUID, sheet filename, layer, value type, status, and `has_visual_editor(T)`. Define `has_visual_editor(::Type) = false` as the opt-in dispatch point for future UI and domain plugins (`CasinoSlots.jl`).

**Pass when:** `catalog(s)` reports accurate metadata across sheets and layers, updates after cell and sheet edits, and lets a test type opt in through `Sourcebooks.has_visual_editor(::Type{MyType}) = true` with zero UI dependencies.

### T07. Measure incremental reactivity performance

**Files:** `benchmark/reactivity.jl`, `benchmark/README.md`, `src/session.jl`, `test/statistics.jl`.

Record per-action counts and timings in `inspect(s).stats`: cells analyzed, cells evaluated, topology time, and evaluation time. Benchmark cold project open, `move_cell!`, `move_sheet!`, no-op code update, narrow branch update, and wide helper update on a synthetic ~1,000-cell multi-sheet project.

**Pass when:** `julia --project=. benchmark/reactivity.jl` reports Julia version, machine info, allocations, and 95th-percentile latency across at least 100 warm branch edits (initial target under 50 ms for a small branch update). Record the baseline in `benchmark/README.md`. Tests assert exact cell evaluation counts, not wall-clock time.

### T08. Verify CI and clean-checkout package parity

**Files:** `.github/workflows/ci.yml`, `examples/reactive_project/README.md`, `test/fresh_process.jl`.

Add GitHub Actions CI on the latest Julia 1.x release on Linux, for pull requests and pushes to `main`, to run `Pkg.test()` on both the root package and `examples/reactive_project`. In `test/fresh_process.jl`, mutate a copy of `examples/reactive_project` through `Sourcebooks`, call `save_project`, and check in a separate Julia process that `using ReactiveProject` and `Pkg.test()` agree with the live session.

**Pass when:** Both commands below pass from a clean checkout, and live sessions agree with fresh Julia processes on values and error states.

```sh
julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'
julia --startup-file=no --project=examples/reactive_project -e 'using Pkg; Pkg.test()'
```

## Design references

- [Original Sourcebooks plan](ref/Sourcebooks%20-%20Plan.md)
- [Original plan review](ref/Sourcebooks%20-%20Analysis%20of%20Plan.md)
