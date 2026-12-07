### A Sourcebooks.jl sheet ###
# v0.1.0
# ╠═╡ kind = "summary"

# ╔═╡ 30000000-0000-4000-8000-000000000001
# ╠═╡ layer = "summary"
summary_table = (
    rows = [
        (branch = :left, subtotal = left_sum),
        (branch = :right, subtotal = right_sum),
    ],
    total = total,
)

# ╔═╡ 30000000-0000-4000-8000-000000000002
# ╠═╡ layer = "summary"
headline = "Total across branches: $(total)"

# ╔═╡ Cell order:
# ╠═30000000-0000-4000-8000-000000000002
# ╠═30000000-0000-4000-8000-000000000001
