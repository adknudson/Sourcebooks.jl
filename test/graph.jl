using Test
using Sourcebooks

names_of(graph) = [decl.name for decl in graph.declarations]

function build_error(declarations)
    try
        Sourcebooks.build_graph(declarations)
    catch err
        return err
    end
    return nothing
end

@testset "graph" begin
    @testset "orders a calculation declared before its inputs" begin
        declarations = [
            calc(:sum, (:a, :b), +; at=("project.jl", 1)),
            input(:a, "a.toml", identity; at=("project.jl", 2)),
            input(:b, "b.toml", identity; at=("project.jl", 3)),
        ]

        graph = Sourcebooks.build_graph(declarations)

        @test names_of(graph) == [:a, :b, :sum]
        @test graph.positions[:a] == 1
        @test graph.positions[:b] == 2
        @test graph.positions[:sum] == 3
        @test graph.dependencies[graph.positions[:sum]] == [1, 2]
        @test graph.dependents[1] == [3]
        @test graph.dependents[2] == [3]
    end

    @testset "places the common dependent of a diamond last" begin
        declarations = [
            calc(:total, (:left, :right), +; at=("project.jl", 1)),
            calc(:left, (:base,), identity; at=("project.jl", 2)),
            calc(:right, (:base,), identity; at=("project.jl", 3)),
            input(:base, "base.toml", identity; at=("project.jl", 4)),
        ]

        graph = Sourcebooks.build_graph(declarations)

        @test names_of(graph) == [:base, :left, :right, :total]
        @test graph.positions[:total] == 4
    end

    @testset "keeps declaration order among ready nodes" begin
        declarations = [
            input(:a, "a.toml", identity; at=("project.jl", 1)),
            calc(:b, (:a,), identity; at=("project.jl", 2)),
            calc(:c, (:a,), identity; at=("project.jl", 3)),
        ]

        graph = Sourcebooks.build_graph(declarations)

        @test names_of(graph) == [:a, :b, :c]
    end

    @testset "accepts an empty project and a calculation with no inputs" begin
        @test names_of(Sourcebooks.build_graph(Sourcebooks.AbstractDeclaration[])) == []

        declarations = [calc(:answer, (), () -> 42; at=("project.jl", 1))]
        graph = Sourcebooks.build_graph(declarations)

        @test names_of(graph) == [:answer]
        @test isempty(graph.dependencies[1])
        @test isempty(graph.dependents[1])
    end

    @testset "does not call decoders or transforms" begin
        calls = Ref(0)
        decode = _ -> (calls[] += 1; 1)
        f = _ -> (calls[] += 1; 1)

        Sourcebooks.build_graph([
            input(:a, "a.toml", decode; at=("project.jl", 1)),
            calc(:b, (:a,), f; at=("project.jl", 2)),
        ])

        @test calls[] == 0
    end

    @testset "rejects duplicate names" begin
        err = build_error([
            input(:a, "a.toml", identity; at=("project.jl", 1)),
            calc(:a, (), identity; at=("project.jl", 2)),
        ])

        @test err isa Sourcebooks.GraphError
        message = sprint(showerror, err)
        @test occursin(":a", message)
        @test occursin("project.jl:1", message)
        @test occursin("project.jl:2", message)
    end

    @testset "rejects duplicate normalized input paths" begin
        err = build_error([
            input(:a, "data/x.toml", identity; at=("project.jl", 1)),
            input(:b, "./data/../data/x.toml", identity; at=("project.jl", 2)),
        ])

        @test err isa Sourcebooks.GraphError
        message = sprint(showerror, err)
        @test occursin(":a", message)
        @test occursin(":b", message)
        @test occursin("data/x.toml", message)
        @test occursin("project.jl:1", message)
        @test occursin("project.jl:2", message)
    end

    @testset "rejects an unknown dependency" begin
        err = build_error([
            calc(:total, (:missing,), identity; at=("project.jl", 1)),
        ])

        @test err isa Sourcebooks.GraphError
        message = sprint(showerror, err)
        @test occursin(":total", message)
        @test occursin(":missing", message)
        @test occursin("project.jl:1", message)
    end

    @testset "rejects a cycle" begin
        err = build_error([
            calc(:a, (:b,), identity; at=("project.jl", 1)),
            calc(:b, (:a,), identity; at=("project.jl", 2)),
        ])

        @test err isa Sourcebooks.GraphError
        message = sprint(showerror, err)
        @test occursin("cycle", message)
        @test occursin(":a", message)
        @test occursin(":b", message)
        @test occursin("project.jl:1", message)
        @test occursin("project.jl:2", message)
    end

    @testset "rejects a self-cycle" begin
        err = build_error([
            calc(:loop, (:loop,), identity; at=("project.jl", 7)),
        ])

        @test err isa Sourcebooks.GraphError
        message = sprint(showerror, err)
        @test occursin("cycle", message)
        @test occursin(":loop", message)
        @test occursin("project.jl:7", message)
    end
end
