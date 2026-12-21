# Benchmarks

`reactivity.jl` measures the cost of one project action. `payload.jl` measures
building and encoding a full session payload for the example project.
`startup.jl` measures the server and worker path for the first project open,
warm project opens, worker startup, and the first editor actions.
`protocol.jl` measures encoded runner request and response sizes against the
full session snapshot.

## Run them

```sh
julia --project=Sourcebooks benchmark/reactivity.jl
julia --project=Sourcebooks benchmark/payload.jl
julia --project=Sourcebooks benchmark/startup.jl
julia --project=Sourcebooks benchmark/protocol.jl
```

The reactivity script builds a throwaway package in a temporary directory. It
does not touch the repository or the example project. The payload script opens
`examples/reactive_project` read-only. The startup script copies the example
project, adds one 25-row table cell to the copy, and starts a local server and
Malt worker.

## Synthetic project

The benchmark project has 997 cells across 10 sheets:

- `base.jl` holds 8 seed values plus the `scale` and `offset` helpers.
- `batch_1.jl` to `batch_8.jl` hold 984 value cells. Every value cell reads
  `scale` and `offset`.
- `branch.jl` holds a three-cell chain: `branch_input`, `branch_mid`, and
  `branch_leaf`.

The wide helper edit changes `scale` and reruns 985 cells. The narrow branch
edit changes `branch_input` and reruns 3 cells.

## Baseline

Recorded on 2026-12-06 with Julia 1.13.4.

| Item | Value |
| --- | --- |
| Machine | x86_64-linux-gnu / x86_64 / Linux |
| CPU | znver2 (24 threads) |
| Memory | 30.3 GiB |
| Julia threads | 1 |
| Word size | 64 bits |

Command:

```sh
julia --startup-file=no --project=Sourcebooks benchmark/reactivity.jl
```

| Action | Samples | p50 | p95 | Allocations | Topology | Evaluate | Analyzed | Evaluated |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Cold open | 5 | 621.3 ms | 659.4 ms | 172.4 MiB | 441.1 ms | 175.9 ms | 997 | 997 |
| `move_cell!` | 20 | 0.9 us | 5.1 us | 5.5 KiB | 0.0 us | 0.0 us | 0 | 0 |
| `move_sheet!` | 20 | 0.5 us | 1.9 us | 0.8 KiB | 0.0 us | 0.0 us | 0 | 0 |
| No-op code update | 20 | 20.6 ms | 27.6 ms | 24.1 MiB | 19.4 ms | 11.4 us | 997 | 0 |
| Warm branch edit | 120 | 23.3 ms | 26.0 ms | 25.1 MiB | 19.9 ms | 915.4 us | 997 | 3 |
| Wide helper edit | 10 | 573.7 ms | 603.3 ms | 169.5 MiB | 19.6 ms | 171.8 ms | 997 | 985 |

The warm branch edit meets the initial target of 50 ms p95. The topology pass
is the main fixed cost of an edit. The engine can reuse the cell execution
order when the cell graph stays the same. It recalculates the sheet include
order because an edit can change which references run at load time.

### After per-cell analysis cache

Recorded on 2026-12-15 with Julia 1.13.4 on the same machine. The analysis now
reuses the parse and dependency result for every cell whose source did not
change. The topology column drops from about 20 ms to about 5 ms per edit.

| Action | Samples | p50 | p95 | Allocations | Topology | Evaluate | Analyzed | Evaluated |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Cold open | 5 | 795.8 ms | 826.5 ms | 410.1 MiB | 513.5 ms | 259.5 ms | 997 | 997 |
| No-op code update | 20 | 6.0 ms | 7.1 ms | 7.5 MiB | 5.0 ms | 12.0 us | 997 | 0 |
| Warm branch edit | 120 | 8.8 ms | 10.5 ms | 9.2 MiB | 5.0 ms | 1.1 ms | 997 | 3 |
| Wide helper edit | 10 | 673.4 ms | 732.6 ms | 386.9 MiB | 5.8 ms | 245.3 ms | 997 | 985 |

Cold open does not have a previous analysis, so it keeps parsing every cell.

## Payload benchmark

`payload.jl` builds a full session payload for `examples/reactive_project` and
encodes it with MsgPack. It reports the uncached path and the path with one
per-session `PayloadCache` reused across warmup and samples.

Before the cache, on `main`, the payload path took about 2.6 ms p50 with
632.4 KiB allocated per sample. The table records the run from 2026-12-15 with
Julia 1.13.4 on the same machine.

| Action | Samples | p50 | p95 | Allocations | Encoded |
| --- | ---: | ---: | ---: | ---: | ---: |
| Uncached snapshot | 30 | 2.5 ms | 3.6 ms | 649.4 KiB | 5485 B |
| Cached snapshot | 30 | 185.5 us | 265.6 us | 122.1 KiB | 5485 B |
| Cached after edit | 30 | 189.0 us | 284.8 us | 122.1 KiB | 5489 B |
| Uncached after edit | 30 | 2.5 ms | 3.8 ms | 649.4 KiB | 5489 B |

The cached update after a cell edit reuses rendered outputs and catalog
previews for the unchanged cells. It keeps edge times below 300 us p95, and
the uncached rows match the baseline. Render cache keys include the renderer
version, table row limit, output limits, and locale. A cell edit changes the
run counter, so the edited cell renders again.

## Startup benchmark

`startup.jl` records the browser-facing startup and action path for issue #123.
It opens the example copy, waits for background hydration, measures the first
edit, completion, and output page fetch over one editor WebSocket, then
measures warm opens and hydrations. Runner startup measures
`start_project_worker` with `stop_project_worker` after each sample.

Recorded on 2026-12-20 with Julia 1.13.5 on the same machine as the tables
above.

Command:

```sh
julia --startup-file=no --project=Sourcebooks benchmark/startup.jl
```

### Before server-owned state

The original baseline used worker-owned sessions. An open started a worker and
returned only after every cell ran.

| Action | Samples | p50 | p95 | First |
| --- | ---: | ---: | ---: | ---: |
| First open | 1 | 4502.8 ms | 4502.8 ms | 4502.8 ms |
| Warm open | 3 | 3120.9 ms | 3163.8 ms | 2940.7 ms |
| Runner startup | 3 | 2008.6 ms | 2028.3 ms | 2008.6 ms |
| First edit | 1 | 3027.6 ms | 3027.6 ms | 3027.6 ms |
| First completion | 1 | 956.6 ms | 956.6 ms | 956.6 ms |
| Output page fetch | 1 | 4.2 ms | 4.2 ms | 4.2 ms |

### After server-owned state and async hydration

Open now returns a server frame before the worker starts. Hydration time is
measured separately from the open return. First edit and completion now run in
the server model with typed runner calls.

| Action | Samples | p50 | p95 | First |
| --- | ---: | ---: | ---: | ---: |
| First open | 1 | 568.0 ms | 568.0 ms | 568.0 ms |
| First hydration | 1 | 4278.7 ms | 4278.7 ms | 4278.7 ms |
| Warm open | 3 | 1.3 ms | 1.4 ms | 1.3 ms |
| Warm hydration | 3 | 2616.4 ms | 2704.3 ms | 2491.6 ms |
| Runner startup | 3 | 1923.5 ms | 1970.7 ms | 1970.7 ms |
| First edit | 1 | 597.1 ms | 597.1 ms | 597.1 ms |
| First completion | 1 | 132.3 ms | 132.3 ms | 132.3 ms |
| Output page fetch | 1 | 59.1 ms | 59.1 ms | 59.1 ms |

The runner precompile workload warms workspace evaluation, output formatting,
queries, cleanup, and protocol handling. The server workload warms project
reading, topology analysis, session payload creation, MessagePack encoding,
revision frames, planning, and saving to a temporary directory. Project workers
load only `SourcebooksRunner`.

## Protocol payload benchmark

`protocol.jl` measures the serialized request and response sizes for running the
example project cells and one weight edit. The full snapshot row uses
MessagePack encoding of `session_state_payload`.

Recorded on 2026-12-20 with Julia 1.13.5.

| Item | Cells | Bytes |
| --- | ---: | ---: |
| All cells run request | 9 | 1242 |
| All cells run response | 9 | 1978 |
| Weight edit request | 5 | 886 |
| Weight edit response | 5 | 1181 |
| Full session snapshot | 9 | 7071 |

## Reading the numbers

`analyzed` counts the cells that the topology pass inspected. A session still
parses every active cell on each code edit. `evaluated` counts the cells that the
action ran, including any that failed. The benchmark checks the project status
and evaluation count before reporting a result for each action.

`topology` and `evaluate` are the two timing fields in `inspect(s).stats`.
`topology` covers analysis and scheduling. `evaluate` covers imports and cell
execution.

Latency and allocation figures vary between machines, Julia builds, and
background load. Compare runs on the same machine, and treat the table above as
a reference point rather than a fixed budget.
