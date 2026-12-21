### A Sourcebooks.jl sheet ###
# v0.1.0
# ╠═╡ kind = "summary"

# ╔═╡ 50000000-0000-4000-8000-000000000001
Markdown.parse("""
# Methodology

The calculation layer combines two branches. The left branch is scaled by
`weight` and shifted by `branch_adjustments`, while the right branch is summed
directly:

\$\$left_sum = w \\sum_i x_i + a_{left}\$\$

The branch subtotals are then combined with the row of weights stored in
`branch_weights`:

\$\$total = \\sum_j b_j \\cdot subtotal_j\$\$
""")

# ╔═╡ 50000000-0000-4000-8000-000000000002
md"""
## Workbook tour

- Calculation sheets live at the top level and in `model/`.
- This note sheet lives in `notes/` and uses Markdown cells.
- The report sheet lives in `reports/`.
- Documented cells such as `weighted_sum` and `branch_share` open in the Docs
  panel, and show their documentation card as the cell output.
- `right`, `branch_adjustments`, and `branch_weights` use explicit typed
  literals, so the Variable Explorer can edit them visually.
"""

# ╔═╡ Cell order:
# ╠═50000000-0000-4000-8000-000000000001
# ╠═50000000-0000-4000-8000-000000000002
