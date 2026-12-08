# Sourcebooks.jl

Sourcebooks.jl is a reactive workbook environment for Julia. A project is a
normal Julia package: a `Project.toml`, one module file, and one `.jl` file for
each sheet tab. The saved files run in plain Julia, with or without Sourcebooks
installed.

`Sourcebooks.run()` starts a local server and opens a browser editor. When a
cell changes, the engine reruns that cell and the cells that depend on it.

The design follows Pluto.jl and adds two cell layers. Calculation sheets hold
inputs, functions, and derived values. Summary sheets hold tables, charts, and
reports. Summary code never feeds calculation.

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

## A project on disk

```text
MyProject/
├── Project.toml
└── src/
    ├── MyProject.jl
    ├── sheet1.jl
    └── report.jl
```

`MyProject.jl` includes the sheet files in dependency order. Each sheet file
stores its cells in display order, and comment markers record cell ids and
layer metadata. To load or save a project from Julia:

```julia
using Sourcebooks

s = open_project("path/to/MyProject")
save_project(s)
```

## Example

`examples/reactive_project/` is a three-sheet package with two calculation
sheets and one summary sheet. It runs as a standard Julia package:

```sh
julia --startup-file=no --project=examples/reactive_project -e 'using Pkg; Pkg.test()'
```

## Development

Run the package tests from the repository root:

```sh
julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'
```
