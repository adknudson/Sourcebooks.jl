# ReactiveProject

ReactiveProject is a Sourcebooks example workbook and a standard Julia package.
The saved files load with `using ReactiveProject` and need no Sourcebooks
installation.

The project shows how sheets, folders, Markdown notes, docstrings, and visual
editors fit together:

- `inputs.jl` reads `left` from `data/left.toml`. It also sets `weight`, the
  typed dictionary `branch_adjustments`, and the typed matrix `branch_weights`.
- `model/shares.jl` lives in a subfolder and defines the documented helper
  `branch_share`.
- `calculations.jl` defines the documented helper `weighted_sum` and computes
  `left_sum`, `right_sum`, and `total`.
- `notes/methodology.jl` is a summary sheet in `notes/` with Markdown and
  LaTeX notes.
- `reports/summary.jl` is a summary sheet in `reports/` with a table, a
  headline, and a reactive Markdown report.

The model runs as follows:

- `left_sum = weighted_sum(left, weight) + branch_adjustments["left"]`
- `right_sum = sum(right) + branch_adjustments["right"]`
- `total = only(branch_weights * [left_sum, right_sum])`

The visual editor accepts explicit typed literals. Edit `right`,
`branch_adjustments`, or `branch_weights` in the Variable Explorer. Sourcebooks
writes the new literal back to the sheet, reruns the dependent cells, and
updates the report.

`src/ReactiveProject.jl` includes the sheets in dependency order and records
the solution folders. Sourcebooks rewrites the include lines when it saves a
session.

## Run the package

```sh
julia --startup-file=no --project=. -e 'using ReactiveProject'
```

The package loads in plain Julia with the values from every sheet.
