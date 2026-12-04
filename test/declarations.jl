using Test
using Sourcebooks

@testset "declarations" begin
    @testset "input stores its arguments" begin
        calls = Ref(0)
        decode = bytes -> (calls[] += 1; String(bytes))
        decl = input(:left, "data/left.toml", decode; at=("project.jl", 7))

        @test decl isa Sourcebooks.AbstractDeclaration
        @test decl isa Sourcebooks.InputDeclaration
        @test decl.name === :left
        @test decl.path == "data/left.toml"
        @test decl.decode === decode
        @test decl.at == ("project.jl", 7)
        @test calls[] == 0
    end

    @testset "calc stores its arguments" begin
        calls = Ref(0)
        f = (a, b) -> (calls[] += 1; a + b)
        decl = calc(:total, (:left_sum, :right_sum), f; at=("project.jl", 9))

        @test decl isa Sourcebooks.AbstractDeclaration
        @test decl isa Sourcebooks.CalcDeclaration
        @test decl.name === :total
        @test decl.deps == (:left_sum, :right_sum)
        @test decl.f === f
        @test decl.at == ("project.jl", 9)
        @test calls[] == 0
    end

    @testset "the default location names this file" begin
        input_decl = input(:data, "data.toml", identity)
        calc_decl = calc(:result, (:data,), identity)

        @test basename(input_decl.at[1]) == "declarations.jl"
        @test basename(calc_decl.at[1]) == "declarations.jl"
        @test input_decl.at[2] isa Int
        @test calc_decl.at[2] isa Int
    end
end
