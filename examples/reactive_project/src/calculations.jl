### A Sourcebooks.jl sheet ###
# v0.1.0

# ╔═╡ 20000000-0000-4000-8000-000000000001
weighted_sum(xs, w) = w * sum(xs)

# ╔═╡ 20000000-0000-4000-8000-000000000002
left_sum = weighted_sum(left, weight)

# ╔═╡ 20000000-0000-4000-8000-000000000003
right_sum = sum(right)

# ╔═╡ 20000000-0000-4000-8000-000000000004
total = left_sum + right_sum

# ╔═╡ 20000000-0000-4000-8000-000000000005
@testitem "workbook values" begin
    @test left_sum == 5
    @test right_sum == 12
    @test total == 17
    @test weighted_sum([1, 2, 3], 2) == 12
    @test headline == "Total across branches: 17"
end

# ╔═╡ 79b3ba9d-6aa3-44f4-8f25-53d51bbda5a1
@testitem "some other test" begin
    @test (true || false) == true
end

# ╔═╡ Cell order:
# ╠═20000000-0000-4000-8000-000000000004
# ╠═20000000-0000-4000-8000-000000000002
# ╠═20000000-0000-4000-8000-000000000003
# ╟─20000000-0000-4000-8000-000000000001
# ╠═20000000-0000-4000-8000-000000000005
# ╠═79b3ba9d-6aa3-44f4-8f25-53d51bbda5a1
