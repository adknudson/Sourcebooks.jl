using Test
using Sourcebooks

function with_legacy_fixture(f)
    mktempdir() do root
        mkpath(joinpath(root, "src"))
        write(joinpath(root, "src", "left.jl"), "calc(:left_sum, (:left,), sum; at=(@__FILE__, @__LINE__))\n")
        write(joinpath(root, "src", "right.jl"), "calc(:right_sum, (:right,), sum; at=(@__FILE__, @__LINE__))\n")
        write(joinpath(root, "src", "project.jl"), """
        using Sourcebooks

        [
            input(:left, "data/left.toml", identity; at=(@__FILE__, @__LINE__)),
            input(:right, "data/right.toml", identity; at=(@__FILE__, @__LINE__)),
            include("left.jl"),
            include("right.jl"),
            calc(:total, (:left_sum, :right_sum), +; at=(@__FILE__, @__LINE__)),
        ]
        """)
        f(root)
    end
end

@testset "loader" begin
    @testset "loads every example declaration" begin
        with_legacy_fixture() do root
            mod, graph = Sourcebooks.load_project(root)

            @test mod isa Module
            @test [decl.name for decl in graph.declarations] ==
                  [:left, :right, :left_sum, :right_sum, :total]
            @test graph.positions[:total] == 5
            @test graph.dependencies[graph.positions[:total]] ==
                  [graph.positions[:left_sum], graph.positions[:right_sum]]
            @test basename(graph.declarations[graph.positions[:left_sum]].at[1]) == "left.jl"
            @test basename(graph.declarations[graph.positions[:right_sum]].at[1]) == "right.jl"
        end
    end

    @testset "does not call decoders or transforms" begin
        mktempdir() do root
            mkpath(joinpath(root, "src"))
            write(joinpath(root, "src", "project.jl"), """
            using Sourcebooks

            [
                input(:a, "data/a.txt", _ -> error("decoder called"); at=(@__FILE__, @__LINE__)),
                calc(:b, (:a,), _ -> error("transform called"); at=(@__FILE__, @__LINE__)),
            ]
            """)

            _, graph = Sourcebooks.load_project(root)

            @test [decl.name for decl in graph.declarations] == [:a, :b]
        end
    end

    @testset "resolves nested includes from another directory" begin
        mktempdir() do root
            mkpath(joinpath(root, "src", "sub"))
            write(joinpath(root, "src", "project.jl"), """
            using Sourcebooks

            [
                include("sub/helper.jl"),
            ]
            """)
            write(joinpath(root, "src", "sub", "helper.jl"), """
            include("nested.jl")
            """)
            write(joinpath(root, "src", "sub", "nested.jl"), """
            calc(:answer, (), () -> 42; at=(@__FILE__, @__LINE__))
            """)

            mktempdir() do elsewhere
                cd(elsewhere) do
                    _, graph = Sourcebooks.load_project(root)

                    @test [decl.name for decl in graph.declarations] == [:answer]
                    @test basename(graph.declarations[1].at[1]) == "nested.jl"
                end
            end
        end
    end

    @testset "uses a fresh module for each load" begin
        with_legacy_fixture() do root
            first_mod, _ = Sourcebooks.load_project(root)
            second_mod, _ = Sourcebooks.load_project(root)

            @test first_mod !== second_mod
            @test nameof(first_mod) != nameof(second_mod)
        end
    end

    @testset "identifies a syntax error in an included file" begin
        mktempdir() do root
            mkpath(joinpath(root, "src"))
            write(joinpath(root, "src", "project.jl"), "include(\"broken.jl\")\n")
            write(joinpath(root, "src", "broken.jl"), "function broken(\n")

            err = try
                Sourcebooks.load_project(root)
                nothing
            catch error
                error
            end

            @test err !== nothing
            @test occursin("broken.jl", sprint(showerror, err))
        end
    end
end
