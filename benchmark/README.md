# Reactivity benchmark

`reactivity.jl` measures the cost of one project action. It prints latency,
allocations, and the `inspect(s).stats` counters for each action.

## Run it

```sh
julia --project=. benchmark/reactivity.jl
```

The script builds a throwaway package in a temporary directory. It does not
touch the repository or the example project.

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
julia --startup-file=no --project=. benchmark/reactivity.jl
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
