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
    @test ReactiveProject.left_sum == 5
    @test ReactiveProject.right_sum == 12
    @test ReactiveProject.total == 17
    @test ReactiveProject.weighted_sum([1, 2, 3], 2) == 12
    @test ReactiveProject.headline == "Total across branches: 17"
end

# ╔═╡ Cell order:
# ╠═20000000-0000-4000-8000-000000000004
# ╠═20000000-0000-4000-8000-000000000002
# ╠═20000000-0000-4000-8000-000000000003
# ╟─20000000-0000-4000-8000-000000000001
# ╠═20000000-0000-4000-8000-000000000005
