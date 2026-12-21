### A Sourcebooks.jl project ###
# v0.1.0

module ReactiveProject

using Markdown

using TOML

include("inputs.jl")
include("model/shares.jl")
include("calculations.jl")
include("notes/methodology.jl")
include("reports/summary.jl")

end

# ╔═╡ Solution folders:
# ╠═model
# ╠═notes
# ╠═reports
