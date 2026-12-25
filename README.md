# Sourcebooks.jl

Sourcebooks.jl is a reactive workbook environment for Julia. It combines the
direct editing and live recalculation of a spreadsheet with the expressiveness
and reproducibility of code.

A project is an ordinary Julia package: a `Project.toml`, a module file, and one
`.jl` file for each sheet. Edit a cell and Sourcebooks reruns that cell and the
cells that depend on it. The saved files are the source of truth and run in plain
Julia, with or without Sourcebooks installed.

The workbook has two layers. Calculation sheets hold inputs, functions, and
derived values. Summary sheets hold tables, charts, and reports. Summary code
never feeds calculation, so presentation changes cannot move the numbers.

Sourcebooks.jl is unreleased and under active development. The API, file format,
and server protocol can change without notice.

## Quick start

Sourcebooks needs Julia 1.13.

```sh
git clone https://github.com/adknudson/Sourcebooks.jl.git
cd Sourcebooks.jl
julia --project=. -e 'using Pkg; Pkg.instantiate()'
julia --project=. -e 'using Sourcebooks; Sourcebooks.run()'
```

The launcher prints a local URL and opens it in your browser. From there you can
open an existing project folder or create a new one. Press `Ctrl+C` in Julia to
stop the server. `Sourcebooks.run(; host="127.0.0.1", port=1234,
launch_browser=false)` overrides the address and browser behavior.

Projects you open start paused and show stored results until you click **Run
code** in the editor. New projects start running immediately. Settings such as
the port, theme, and recent projects list live in
`~/.config/Sourcebooks/config.toml`, or in the file named by
`SOURCEBOOKS_CONFIG`.

To try the examples:

```sh
julia --startup-file=no --project=examples/reactive_project -e 'using ReactiveProject'
julia --startup-file=no --project=examples/report_project -e 'using ReportProject'
```

Both examples run as standard Julia packages without Sourcebooks installed.
`examples/reactive_project/` shows sheets in subfolders, Markdown notes,
documented functions, summary tables, and input editors.
`examples/report_project/` shows linear summary reports with tables, figures,
equations, and cross-sheet references.

## How it is put together

A project on disk looks like this:

```text
MyProject/
├── Project.toml
└── src/
    ├── MyProject.jl
    ├── sheet1.jl
    └── report.jl
```

`MyProject.jl` includes the sheet files in dependency order, and Sourcebooks
maintains that order as sheets change. The editor shows the solution tree and
the full file tree. A disabled sheet stays visible and read-only, and its include
is commented out so plain Julia skips it.

The server owns the notebook: cells, sheets, topology, statuses, outputs, and
diagnostics. Workers are separate Julia processes that execute cells in a
workspace module and answer queries such as completions, docs, and value reads.
A worker holds only runtime state; the notebook and its files stay with the
server. Results are not cached between sessions. Stored render snapshots are
display-only and never make a cell fresh.

Dependencies come from Julia syntax through `ExpressionExplorer.jl` and
`PlutoDependencyExplorer.jl`, not from a hand-maintained graph. Editing or
deleting a cell removes bindings it no longer defines before dependents rerun,
and top-level value dependencies across sheets form a DAG so the include order
stays valid. A failed cell blocks its dependents.

Inputs are named, typed values. The editor for a value comes from its type:
vectors, dictionaries, and matrices have built-in forms, and a domain package can
opt in with a trait method and descriptor from
`SourcebooksVisualEditorInterface`. A visual edit writes valid Julia source and
reruns the cell, so there is no editor-only shadow value.

The repository holds three packages: `Sourcebooks` (server, notebook model, and
editor routes), `SourcebooksRunner` (worker execution and the typed worker
protocol), and `SourcebooksVisualEditorInterface` (the visual editor contract).
The dependency direction is `Sourcebooks -> SourcebooksRunner ->
SourcebooksVisualEditorInterface`.

Run the package tests from the repository root:

```sh
julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'
```

Tests are `@testitem` blocks tagged by area and speed. `SOURCEBOOKS_TEST_TAGS`
selects an area tag or a speed tag such as `fast`.

## Why Sourcebooks.jl exists

Spreadsheets win for quick modeling because a value and its editor live in the
same place. They fail under review because formulas hide in cells, ranges drift
when rows move, named ranges accumulate, layout and logic share one surface, and
the finished workbook is hard to diff, test, or read as a program.

Notebooks bring real code, but hidden kernel state can diverge from what is on
disk, execution order is easy to lose, and a notebook is not naturally a package
that tests and runs on its own.

Sourcebooks keeps the direct editing and drops the grid as the computation
model.

- **The workbook is a Julia package.** It is not a custom file format. The whole
  calculation runs with `using <Name>` and `Pkg.test()` in plain Julia. Git
  diffs show real code, tests run without the editor, and a reviewer can clone
  the repository and reproduce the result without installing Sourcebooks.
- **Reactivity has no hidden state.** Editing a cell reruns that cell and its
  dependents. Dependencies come from Julia syntax, not a manual graph. Saved
  files are the state: there is no kernel dictionary that can diverge from disk,
  and results are not cached between sessions.
- **Calculation and presentation are separate layers.** Calculation sheets hold
  inputs, functions, and derived values. Summary sheets hold tables, charts, and
  report text. Summary code never feeds calculation, so presentation changes
  cannot move the numbers.
- **Values have editors, not formulas.** Every input is a named, typed value. A
  visual edit writes valid Julia source and reruns the cell, so the visual
  editor and a hand-written constructor produce the same artifact.
- **Reproducibility is a review property.** Two runs of the same commit should
  produce the same numbers: a committed `Manifest.toml`, plain source for every
  input, deterministic tests, and a clear path from a value in the UI to the
  line of source that defines it.
- **The core is domain agnostic.** Types, transforms, property checks, and
  optional visual editors live in ordinary packages that a workbook depends on.

What it is not:

- A general replacement for Excel in office work.
- A fixed domain tool; domain logic belongs in packages the workbook depends on.
- A hosted notebook service.

The same properties that make a workbook reproducible also make it reviewable.
