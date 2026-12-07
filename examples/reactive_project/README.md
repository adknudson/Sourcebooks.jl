# ReactiveProject

ReactiveProject is a small Sourcebooks project that shows the three workbook
layers on three sheet tabs. It is also a standard Julia package, so the saved
files run without Sourcebooks installed.

The tabs work as follows:

- `inputs.jl` holds the Define layer: `left` comes from `data/left.toml`,
  `right = [5, 7]`, and `weight = 1`.
- `calculations.jl` holds the Transform layer: `weighted_sum`, `left_sum`,
  `right_sum`, and `total`.
- `summary.jl` holds the Summary layer: `summary_table` and `headline`.

`src/ReactiveProject.jl` includes the sheets in dependency order and lists
`summary.jl` first in the tab order. Sourcebooks rewrites the include lines and
the `# ╔═╡ Sheet order:` footer when it saves a session.

## Run the tests

```sh
julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'
```

The tests load the package as plain Julia and check the values on every layer.
