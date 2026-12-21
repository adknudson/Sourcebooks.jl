### A Sourcebooks.jl sheet ###
# v0.1.0
# ╠═╡ kind = "summary"
# ╠═╡ title = "Acquisition report"
# ╠═╡ authors = ["Sourcebooks example"]
# ╠═╡ date = "2026-12-21"
# ╠═╡ contents = true
# ╠═╡ report_order = 1

# ╔═╡ 50000000-0000-4000-8000-000000000001
# ╠═╡ label = "sec-summary"
md"""
# Executive summary

The three channels produced **$(total_conversions)** conversions from
**$(total_visitors)** visits and **USD $(total_revenue)** in revenue.
**$(leading_channel)** is the leading channel.

Table @tbl-channels summarizes the channel mix, Figure @fig-revenue compares
revenue, and Equation @eq-blended-rate shows the blended conversion rate.

## Key method

The model applies each channel's conversion rate to its traffic and then
multiplies conversions by the ticket price of USD $(ticket_price). See
@sec-appendix for the input assumptions.
"""

# ╔═╡ 50000000-0000-4000-8000-000000000002
# ╠═╡ label = "tbl-channels"
# ╠═╡ caption = "Conversions and revenue by acquisition channel."
channel_table = ReportTable(
    hcat(
        segments.channel,
        string.(segments.visitors),
        string.(round.(100 .* segments.conversion_rate; digits = 1)) .* "%",
        string.(conversions),
        string.(revenue),
    ),
    ["Channel", "Visitors", "Conversion rate", "Conversions", "Revenue (USD)"],
)

# ╔═╡ 50000000-0000-4000-8000-000000000003
# ╠═╡ label = "fig-revenue"
# ╠═╡ caption = "Revenue by acquisition channel."
# ╠═╡ alt = "Bar chart of revenue for Organic, Paid, and Referral channels."
revenue_plot = bar(
    segments.channel,
    revenue;
    xlabel = "Channel",
    ylabel = "Revenue (USD)",
    title = "Revenue by channel",
    legend = false,
    color = [:steelblue, :orange, :seagreen],
    size = (640, 360),
)

# ╔═╡ 50000000-0000-4000-8000-000000000004
# ╠═╡ label = "eq-blended-rate"
Markdown.parse(raw"$$\text{blended rate} = \frac{\sum_i conversions_i}{\sum_i visitors_i}$$")

# ╔═╡ Cell order:
# ╠═50000000-0000-4000-8000-000000000001
# ╠═50000000-0000-4000-8000-000000000002
# ╠═50000000-0000-4000-8000-000000000003
# ╠═50000000-0000-4000-8000-000000000004
