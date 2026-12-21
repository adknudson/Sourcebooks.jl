### A Sourcebooks.jl sheet ###
# v0.1.0

# ╔═╡ 40000000-0000-4000-8000-000000000001
"""
    branch_share(subtotal, total)

Return the fraction of `total` held by one branch. A zero total has share zero.
"""
branch_share(subtotal, total) = iszero(total) ? 0.0 : subtotal / total

# ╔═╡ Cell order:
# ╠═40000000-0000-4000-8000-000000000001
