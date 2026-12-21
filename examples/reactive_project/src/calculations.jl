### A Sourcebooks.jl sheet ###
# v0.1.0

# ╔═╡ 20000000-0000-4000-8000-000000000001
"""
    weighted_sum(xs, w)

Return the weighted sum `w * sum(xs)` of a collection `xs`.
"""
weighted_sum(xs, w) = w * sum(xs)

# ╔═╡ 20000000-0000-4000-8000-000000000002
left_sum = weighted_sum(left, weight) + branch_adjustments["left"]

# ╔═╡ 20000000-0000-4000-8000-000000000003
right_sum = sum(right) + branch_adjustments["right"]

# ╔═╡ 20000000-0000-4000-8000-000000000004
total = only(branch_weights * [left_sum, right_sum])

# ╔═╡ Cell order:
# ╠═20000000-0000-4000-8000-000000000004
# ╠═20000000-0000-4000-8000-000000000002
# ╠═20000000-0000-4000-8000-000000000003
# ╟─20000000-0000-4000-8000-000000000001
