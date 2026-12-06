using Test
using ReactiveProject

@testset "ReactiveProject" begin
    @test ReactiveProject.left_sum == 5
    @test ReactiveProject.right_sum == 12
    @test ReactiveProject.total == 17
    @test ReactiveProject.weighted_sum([1, 2, 3], 2) == 12
    @test ReactiveProject.headline == "Total across branches: 17"
end
