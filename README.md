# Sourcebooks.jl

Sourcebooks.jl is a reactive workbook environment for Julia. A project is a
normal Julia package: a `Project.toml`, one module file, and one `.jl` file for
each sheet tab. The saved files run in plain Julia, with or without Sourcebooks
installed.

`Sourcebooks.run()` starts a local server and opens a browser editor. When a
cell changes, the engine reruns that cell and the cells that depend on it.

The design has two cell layers. Calculation sheets hold inputs, functions, and
derived values. Summary sheets hold tables, charts, and reports. Summary code
never feeds calculation.

## Status

Unreleased and under active development. The API, file format, and server
protocol can change without notice.

## Quick start

Sourcebooks needs Julia 1.13.

```sh
git clone https://github.com/adknudson/Sourcebooks.jl.git
cd Sourcebooks.jl
julia --project=. -e 'using Pkg; Pkg.instantiate()'
julia --project=. -e 'using Sourcebooks; Sourcebooks.run()'
```

The launcher prints a local URL and opens it in your browser. From there you can
open an existing project folder or create a new one. To set the address
yourself, call `Sourcebooks.run(; host="127.0.0.1", port=1234,
launch_browser=false)`. Press `Ctrl+C` in Julia to stop the server.

Sourcebooks saves compact render snapshots under
`~/.config/Sourcebooks/projects/`. Opened projects start paused and show the
stored results until you click **Run code** in the editor. That starts a Julia
worker and runs the cells. New projects start running right away. Opening a
project that is already live reuses the running session without pausing it.

### Configuration

`Sourcebooks.run()` reads `~/.config/Sourcebooks/config.toml`. Set
`SOURCEBOOKS_CONFIG` to use another file. A missing file uses the defaults. The
same file holds the recent projects list.

```toml
host = "127.0.0.1"
# port = 1234
port_hint = 1234
launch_browser = true
recent_limit = 20
theme = "system"
```

`port` binds an exact port. `port_hint` is the first port to try when `port` is
absent. When both are set, `port` wins. Without `port`, the server scans upward
from `port_hint` when a port is busy. `recent_limit` caps the recent list. The
launcher has a Clear button for the whole list, and each recent row has a Forget
button that appears on hover.

A `run` keyword overrides the config file, and the config file overrides the
defaults:

```julia
Sourcebooks.run(; port=9000, launch_browser=false)
```

An invalid value falls back to its default and logs a warning that names the
file and the key. A malformed file also uses the defaults, so the server still
starts.

#### Themes

`theme` sets the color theme. The default `"system"` follows the OS light or
dark setting. `"light"` and `"dark"` select the built-in Visual Studio themes.
Any other value names a `.json` theme file in the themes directory next to the
config file, normally `~/.config/Sourcebooks/themes/`. If `SOURCEBOOKS_CONFIG`
points elsewhere, the themes directory moves with it.

Use the `Theme` button in the launcher or the editor to switch themes and to
import a VS Code color theme JSON file. The browser reads the file, so the
server never needs its path. The choice is saved to `config.toml` and applies
without a reload. A broken or missing theme file falls back to the built-in
theme for the current OS and reports an error.

Imported themes use the VS Code `colors` and `tokenColors` format. A theme may
use `include` to inherit from another theme file in the same directory. A theme
that leaves out token colors inherits them from the built-in theme of the same
light or dark type.

## A project on disk

```text
MyProject/
├── Project.toml
└── src/
    ├── MyProject.jl
    ├── sheet1.jl
    └── report.jl
```

`MyProject.jl` includes the sheet files in dependency order. Sheet files can
also live in folders under `src/`, such as `src/inputs/weights.jl`. The editor
shows that folder tree in the **Solution** view and the full disk tree in the
**Files** view. Sourcebooks maintains the include order; users organize sheets
by moving them into folders. Empty folders persist in the entry file and are
created on disk when the project saves.

Each sheet file stores its cells in display order, and comment markers record
cell ids and layer metadata. A disabled sheet stays visible and read-only in
Sourcebooks. Its entry-file line is written as a commented include, such as
`#= disabled include("scratch.jl") =#`, so plain Julia skips the sheet. To load
or save a project from Julia:

```julia
using Sourcebooks

s = open_project("path/to/MyProject")
save_project(s)
```

## Example

`examples/reactive_project/` is a package with sheets in subfolders, Markdown
notes, documented functions, a summary report table, and inputs with built-in
visual editors for vectors, dictionaries, and matrices. It runs as a standard
Julia package:

```sh
julia --startup-file=no --project=examples/reactive_project -e 'using ReactiveProject'
```

`examples/report_project/` focuses on linear summary reports. It shows ordered
summary sheets, report front matter, a styled PrettyTables table, a Plots
figure, a numbered equation, contents, captions, and cross-sheet references.
It also runs without Sourcebooks installed:

```sh
julia --startup-file=no --project=examples/report_project -e 'using ReportProject'
```

## Development

The repository holds three packages in one monorepo:

```text
Project.toml              # Sourcebooks
src/
test/
frontend/
lib/
  SourcebooksRunner/
  SourcebooksVisualEditorInterface/
```

`Sourcebooks` is the public package and server process. It owns the notebook
model, project files, topology, reactive plan, payloads, and editor routes.
`SourcebooksRunner` holds worker execution, output formatting, workspace
queries, and the typed request and response protocol. It does not depend on the
server or its HTTP, worker, and package-management dependencies. Project
workers load only `SourcebooksRunner`. See [ARCHITECTURE.md](ARCHITECTURE.md)
for ownership rules, protocol types, and request flows.

Run the package tests from the repository root:

```sh
julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'
```

The tests are `@testitem` blocks. Each block has an area tag such as `format`
or `server`, and a speed tag, `fast` or `slow`. Run one area while you work:

```sh
SOURCEBOOKS_TEST_TAGS=format julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'
```

The Julia VS Code extension lists every item, and `juliati` from TestItemApp runs
them in parallel.

Run the runner package tests on their own:

```sh
julia --startup-file=no --project=lib/SourcebooksRunner -e 'using Pkg; Pkg.test()'
```

The visual editor contract is a separate package in `lib/SourcebooksVisualEditorInterface/`.
Run its tests on their own:

```sh
julia --startup-file=no --project=lib/SourcebooksVisualEditorInterface -e 'using Pkg; Pkg.test()'
```

## Plugin visual editors

A domain package can declare a visual editor without depending on Sourcebooks.
Add `SourcebooksVisualEditorInterface` to the plugin project and define a
`visual_editor` method for each type:

```toml
[deps]
SourcebooksVisualEditorInterface = "ae15d604-d33b-4934-8a5a-9758843f1d41"
```

```julia
module CasinoSlots

import SourcebooksVisualEditorInterface: visual_editor, VectorEditor

struct Reel end

visual_editor(::Type{Reel}) = VectorEditor()

end
```

The interface package lives under `lib/SourcebooksVisualEditorInterface/` in
this repository. The root `Project.toml` points to it with a path source until
it moves to its own repository. It has no dependency on Sourcebooks, HTTP, or the frontend. A
workbook must list the plugin in its imports, because a trait method in a module
that is not loaded is invisible to dispatch.

## Design

### Why not a spreadsheet

Spreadsheets put a value and an editor in the same place. That is why they win
for quick modeling, and it is also why they fail under review. Formulas hide in
cells, ranges drift when rows move, named ranges accumulate, layout and logic
share one surface, and the finished workbook is hard to diff, test, or read as
a program.

Sourcebooks keeps the direct editing and drops the grid as the computation
model.

### The workbook is a Julia package

A workbook is a normal package, not a custom file format. `src/<Name>.jl`
includes the sheet files, so the whole calculation runs with `using <Name>` and
`Pkg.test()` in plain Julia. Git diffs show real code. Tests run without the
editor. A reviewer can clone the repository and reproduce the result without
installing Sourcebooks.

### Two layers

Calculation sheets hold inputs, functions, and derived values. Summary sheets
hold tables, charts, report text, and layout. Summary code never feeds
calculation. The engine enforces that rule, which keeps presentation changes
from moving the numbers and guarantees that summary sheets are sinks in the
include order.

The split also matches how the work is reviewed. One part defines the model.
The other explains it.

### Reactivity with no hidden state

Editing a cell reruns that cell and the cells that depend on it. Dependencies
come from the Julia syntax through `ExpressionExplorer.jl`, not from a manual
graph. The saved files are the state. There is no kernel dict that can diverge
from what is on disk, and no results are cached between sessions.

The notebook is a Julia package, not a script.

A cell holds one top-level expression. Two statements on separate lines
report a `MultipleExpressionsError`. Join them with semicolons on one
line, or wrap them in `begin ... end`. A cell is the unit of re-evaluation, so
one expression per cell keeps a change from rerunning a long block of code.

### Values with editors, not cells with formulas

Every input is a named, typed value. The editor for a value comes from its type.
Vectors, dictionaries, and matrices get built-in forms, and table editing follows. A
domain package can opt in with one trait method and a descriptor. Until then,
the value is written in code like any other Julia binding.

A visual edit writes valid Julia source and reruns the cell. There is no
editor-only shadow value, so the visual editor and a hand-written constructor
produce the same artifact.

### Domain plugins

The core is domain agnostic. Types, transforms, property checks, and optional
editors live in ordinary packages that the workbook depends on. The first
domain package covers casino and slot math, where a small change to a weight
table must be auditable and where a closed-form result and a simulation must
agree.

### Reproducibility as a review property

Two runs of the same commit should produce the same numbers. That means a
committed `Manifest.toml`, plain source for every input, deterministic test
runs, and a clear path from a value in the UI to the line of source that defines
it. The same properties that make a workbook reproducible also make it
reviewable.

### Prior art

- Functional reactive programming and Salsa, for incremental computation over a
  dependency graph.
- Workflow tools such as Make, Snakemake, and dbt, for treating a pipeline as
  source.
- Model risk management guidance such as FRB SR 11-7, and gaming device
  standards such as GLI-11, for the review vocabulary this work has to satisfy.

### What it is not

- A general replacement for Excel in office work.
- A game client or a slot machine implementation.
- A regulatory submission tool.
