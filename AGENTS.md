# AGENTS.md

## What this project is

Sourcebooks.jl is a headless Julia engine for projects that have multiple source
and data files. The engine loads a project once, builds a graph of inputs and
calculations, and reruns only the calculations that depend on a changed input.
A source edit rebuilds the graph in the same session. A clean run and a
refreshed session must agree on values and errors.

The long-term design is a domain-agnostic reactive workbook kernel. It has three
layers: Define (typed data), Transform (pure functions), and Present (layout
only). Presentation never feeds calculation. The first domain plugin will cover
casino and slot math, but the kernel stays general. See `ref/` for the design
history.

## Where to look

| Path | Holds |
| --- | --- |
| `PLAN.md` | Implementation scope, shared contract, and the T01 to T11 task queue. Read this before starting a task. |
| `ref/` | Original design documents and review. They explain intent but do not set scope. |
| `src/` | Engine code. The module entry point is `src/Sourcebooks.jl`. |
| `test/` | Tests, run through `test/runtests.jl`. |
| `examples/reactive_project/` | End-to-end example, added in T03. |
| `benchmark/` | Refresh benchmark, added in T10. |
| `Project.toml` | Package metadata and dependencies. |

## Current state

The repository is an early scaffold. `src/Sourcebooks.jl` is an empty module and
there is no test suite yet. The work queue in `PLAN.md` starts at T01. Use Julia
1.13.4 for the reference run, and use the Julia standard library for the MVP.

## Public API

`PLAN.md` defines the full contract. The short version:

| Function | Purpose |
| --- | --- |
| `input(name, path, decode; at)` | Declare one data file as a named input. |
| `calc(name, deps, f; at)` | Declare one calculation with ordered dependencies. |
| `open_project(root)` | Load and evaluate a project once. Return a session. |
| `refresh!(s; full=false)` | Read disk changes, publish results, and return the session. |
| `inspect(s)` and `inspect(s, name)` | Read project or node status, diagnostics, and stats. |
| `value(s, name)` | Return a value only for an `:ok` node in a usable project. |
| `start_watching!(s; interval=0.1)` and `stop_watching!(s)` | Manage one polling task per session. |

Project status is `:ready`, `:partial`, `:invalid`, or `:restart_required`.
Node status is `:ok`, `:error`, or `:blocked`.

## Commands

Run the package tests from the repository root:

```sh
julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'
```

Run the example after T04 exists:

```sh
julia --startup-file=no --project=examples/reactive_project examples/reactive_project/run.jl
```

Run the benchmark after T10 exists:

```sh
julia --project=. benchmark/refresh.jl
```

## Workflow

### Test-driven development

Write the failing test first for any change that carries logic: declarations,
graph validation, loading, refresh, watching, and statistics. Add tests to
`test/runtests.jl` or to the included test file for that task. Then write the
smallest implementation that passes. Run the full test command before you
commit.

Some changes do not need a new unit test: documentation, configuration, CI
wiring, formatting, and pure scaffolding. Skip the test for those, and say why
in the pull request.

### Branches and commits

- Start from an up-to-date `main`:
  `git switch main && git pull --ff-only`
- Create one branch per distinct feature or plan task:
  `git switch -c feat/T01-declarations`
- Commit each distinct group of edits as its own commit. Keep a test and the
  code it covers in the same commit when they form one change. Do not bundle
  unrelated edits.
- Write imperative commit messages that name the change, for example
  `Add declaration constructors for input and calc`.
- Push the branch when the work is ready for review.

### Pull requests

Open one pull request per branch, targeted at `main`:

```sh
gh pr create --fill
```

Then stop and wait. The user reviews and merges. Do not merge the pull request
yourself, and do not start the next task until the user merges this one. After
the merge, update `main`, delete the branch, and begin the next task on a new
branch.

### Scope

Take one task from the `PLAN.md` queue at a time. Do not add an editor, a report
generator, a domain plugin, or a parallel graph executor during the MVP queue.
Keep changes inside the files that the task lists, unless a small supporting
change is needed.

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
- Do not commit generated files. `Manifest*.toml` stays ignored, except the
  example manifest that T03 adds under a narrow `.gitignore` exception.
- Do not commit unrelated working-tree changes.

## Invariants

- Project files are authoritative. Cached results live in memory only.
- The engine never activates an environment or installs packages.
- The engine does not infer dependencies from function bodies.
- Transforms treat their arguments as read-only.
- Callers must not mutate values returned by the engine.
- Presentation code never feeds calculation.
- A clean run and a refreshed session must agree on values and errors.
