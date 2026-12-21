# ReportProject

A Sourcebooks example project focused on linear summary reports. It combines
calculation sheets with two ordered summary sheets, a styled HTML table, a
Plots figure, a numbered equation, and cross-sheet references.

## Report features

- `reports/overview.jl` sets the report title, authors, date, `contents = true`,
  and `report_order = 1`.
- `reports/appendix.jl` sets `report_order = 2`.
- `appendix.jl` is included before `overview.jl` in the Julia package, so the
  printed report order comes from `report_order` instead of include order.
- Markdown headings create numbered sections and a contents list.
- Cells set `label`, `caption`, and `alt` metadata for `fig-`, `tbl-`, and
  `eq-` targets.
- Prose resolves cross-references such as `@tbl-channels`, `@fig-revenue`,
  `@eq-blended-rate`, and `@sec-appendix`.

`report_helpers.jl` defines `ReportTable`, a small presentation type whose
`show(io, MIME"text/html", table)` method calls PrettyTables. The workbook
depends on PrettyTables and Plots only in this example project. Sourcebooks and
SourcebooksRunner do not depend on either package.

## Layout

```text
examples/report_project/
├── Project.toml
├── Manifest.toml
├── README.md
└── src/
    ├── ReportProject.jl
    ├── inputs.jl
    ├── calculations.jl
    ├── report_helpers.jl
    └── reports/
        ├── appendix.jl
        └── overview.jl
```

## Run in plain Julia

The saved project runs as a normal Julia package without Sourcebooks installed:

```sh
julia --startup-file=no --project=examples/report_project -e 'using ReportProject; @show ReportProject.total_revenue'
```

## Print in Sourcebooks

Start Sourcebooks from the repository root, open `examples/report_project`, click
**Run code**, and click **Print** on `reports/overview.jl`. The print page shows
the report header and contents, the table and figure with captions, the numbered
equation, and resolved references across both summary sheets.
