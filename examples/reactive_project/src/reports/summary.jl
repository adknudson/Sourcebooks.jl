### A Sourcebooks.jl sheet ###
# v0.1.0
# ╠═╡ kind = "summary"

# ╔═╡ 30000000-0000-4000-8000-000000000001
summary_table = (
    branch = ["left", "right"],
    subtotal = [left_sum, right_sum],
    share = round.([branch_share(left_sum, total), branch_share(right_sum, total)]; digits=3),
)

# ╔═╡ 30000000-0000-4000-8000-000000000002
headline = "Total across branches: $(total)"

# ╔═╡ 30000000-0000-4000-8000-000000000003
report = Markdown.parse("""
# Branch report

The combined total is **$(total)**.

| Branch | Subtotal | Share |
| --- | ---: | ---: |
| Left | $(left_sum) | $(round(100 * branch_share(left_sum, total); digits=1))% |
| Right | $(right_sum) | $(round(100 * branch_share(right_sum, total); digits=1))% |

The left branch uses `weight = $(weight)` and the total uses
`branch_weights = $(branch_weights)`.
""")

# ╔═╡ Cell order:
# ╠═30000000-0000-4000-8000-000000000003
# ╠═30000000-0000-4000-8000-000000000002
# ╠═30000000-0000-4000-8000-000000000001
