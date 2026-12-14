### A Sourcebooks.jl project ###
# v0.1.0

module ReactiveProject

using TOML
using TestItems

export headline, left, left_sum, right, right_sum, summary_table, total, weight, weighted_sum

include("inputs.jl")
include("calculations.jl")
include("summary.jl")

end

# ╔═╡ Sheet order:
# ╠═summary.jl
# ╠═inputs.jl
# ╠═calculations.jl
