### A Sourcebooks.jl project ###
# v0.1.0

module ReportProject

using Markdown

using Plots

using PrettyTables

include("inputs.jl")
include("calculations.jl")
include("report_helpers.jl")
include("reports/appendix.jl")
include("reports/overview.jl")

end

# ╔═╡ Solution folders:
# ╠═reports
