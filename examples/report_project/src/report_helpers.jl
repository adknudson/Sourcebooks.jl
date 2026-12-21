### A Sourcebooks.jl sheet ###
# v0.1.0

# ╔═╡ 30000000-0000-4000-8000-000000000001
struct ReportTable
    data
    header
end

# ╔═╡ 30000000-0000-4000-8000-000000000002
function Base.show(io::IO, ::MIME"text/html", table::ReportTable)
    return pretty_table(io, table.data; backend = :html, column_labels = table.header)
end

# ╔═╡ Cell order:
# ╠═30000000-0000-4000-8000-000000000001
# ╠═30000000-0000-4000-8000-000000000002
