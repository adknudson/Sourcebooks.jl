# AGENTS.md

Sourcebooks.jl is a reactive Julia workbook backend for projects that are
standard Julia packages: `Project.toml`, `src/<Name>.jl`, and one included
`.jl` file per sheet. Cells are `:calculation` or `:summary`. Summary code
never feeds calculation. Saved files must run in plain Julia without
Sourcebooks installed.

The project is unreleased and under active development. APIs, file formats,
and protocols are unstable. Breaking changes are expected. Do not add
deprecation paths, compatibility shims, or migrations unless the task asks.

## Where to look

| Path | Holds |
| --- | --- |
| `README.md` | Project design and basic usage. |
| `ARCHITECTURE.md` | Server and runner ownership, worker protocol, and request flows. |
| `Sourcebooks/src/` | Public package and server code. Entry point: `Sourcebooks/src/Sourcebooks.jl`. |
| `Sourcebooks/src/server/` | Local HTTP and WebSocket launcher. |
| `Sourcebooks/src/model/` | Notebook model, files, topology, reactive plan, payload, and catalog. |
| `SourcebooksRunner/src/` | Worker execution, output formatting, and workspace queries. Entry point: `SourcebooksRunner/src/SourcebooksRunner.jl`. |
| `Sourcebooks/frontend/` | Buildless browser assets. |
| `Sourcebooks/test/` | Test items and `runtests.jl`. |
| `examples/reactive_project/` | Reference multi-sheet package. |
| `benchmark/` | Reactivity benchmark. |

## Implementing features

- Keep server, frontend, WebSocket protocol, and saved file format changes
  aligned with the package layout and invariants below.
- Always implement features or fixes in a new branch, and open a pull request
  when the work is finished.
- Work on one issue or feature at a time. Keep changes focused and do not
  bundle unrelated edits.
- Add a dependency only when the current change needs it. Do not commit
  generated files.
- Use the `ste80-humanizer` skill for doc strings and the `asd-ste100` skill for
  internal comments.

## Core invariants

- Saved package files are authoritative and run as standard Julia without
  Sourcebooks. Cached results live in memory only.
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
- The server owns notebook state. Project workers own only a runner workspace
  and must not import Sourcebooks or server dependencies.
- Runner request and response types live in `SourcebooksRunner`; do not add
  dictionary envelopes or full session snapshots.
- Loading a saved project in plain Julia and evaluating it in a Sourcebooks
  session must agree on values and errors.

## Running tests

Run from the repository root:

```sh
julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'
```

`SOURCEBOOKS_TEST_TAGS` selects test items by area tag (`format`, `topology`,
`reactivity`, `planning`, `session_open`, `catalog`, `logs`, `restart`,
`runner`, `package_parity`, `diagnostics`, `formatting`, `server`) or speed
tag (`fast`, `slow`). An item
runs when it matches any one tag. While working, run the affected area or the
fast suite:

```sh
SOURCEBOOKS_TEST_TAGS=format julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'
SOURCEBOOKS_TEST_TAGS=fast julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'
SOURCEBOOKS_TEST_TAGS=slow julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'
```

`server` items are the slow integration tests. Run them when the change reaches
the server, workers, or process-level behavior.

## When to write a unit test

Add or extend a test when the change touches risky or easy-to-regress behavior:
parsing and serialization, topology and layer checks, reactivity and bindings,
save/load parity, or status and error semantics. TDD is useful when a failing
example helps design a tricky change. It is not required for every edit.

Skip tests for documentation, styling, visual polish, copy, simple wiring,
refactors, and exploratory changes. Delete or merge tests that become redundant
or slow. This project is in active development, so exhaustive coverage is not a
goal.

## Keeping tests targeted and fast

- Test one behavior per `@testitem` with the smallest fixture that proves it.
  Prefer extending an existing item when the behavior belongs there.
- Assert outcomes that matter to users or callers. Avoid snapshot-style checks
  of UI layout, exact display order, or internal implementation details.
- Treat fast-suite time as a budget. It should stay in tens of seconds. Do not
  add child Julia processes, worker startup, package operations, sleeps, or
  long waits to `:fast` items. Put indispensable integration tests in `:slow`
  and add them sparingly.
- A test must earn its runtime by catching a failure that matters. If a test
  adds noticeable time, cover the behavior with a faster unit-level check or
  skip the test.
