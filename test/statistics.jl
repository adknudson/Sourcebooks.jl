using Test
using UUIDs
using TOML
using Sourcebooks

const STATISTICS_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")

"""
    statistics_cell(s, code)

Return the one cell in a session whose source is exactly `code`.
"""
function statistics_cell(s::Session, code::AbstractString)
    matches = Sourcebooks.Cell[cell for cell in values(s.cells) if cell.code == code]
    length(matches) == 1 || error("Expected one cell with code $(repr(code)).")
    return only(matches)
end

"""
    write_statistics_project(sheets; name)

Write a throwaway project under a fresh temporary directory and return its root.
"""
function write_statistics_project(sheets::Vector{Sourcebooks.SheetFile}; name="StatisticsTemp")
    root = mktempdir()
    project = Sourcebooks.ProjectFile(name;
        includes=[sheet.name for sheet in sheets],
        sheet_order=[sheet.name for sheet in sheets],
    )
    Sourcebooks.write_project_files(Sourcebooks.ProjectSource(root, project, sheets))
    write(joinpath(root, "Project.toml"), sprint(io -> TOML.print(io, Dict(
        "name" => name,
        "uuid" => string(uuid4()),
        "version" => "0.1.0",
    ))))
    return root
end

@testset "statistics" begin
    @testset "open reports every analyzed and evaluated cell" begin
        s = open_project(STATISTICS_EXAMPLE_ROOT)
        stats = inspect(s).stats

        @test stats isa SessionStats
        @test stats.cells_analyzed == 9
        @test stats.cells_evaluated == 9
        @test stats.topology_time >= 0
        @test stats.evaluation_time >= 0
        @test inspect(s).status === :ready
    end

    @testset "layout actions report no work" begin
        s = open_project(STATISTICS_EXAMPLE_ROOT)
        weight = statistics_cell(s, "weight = 1")

        move_sheet!(s, "inputs.jl", 1)
        @test inspect(s).stats.cells_analyzed == 0
        @test inspect(s).stats.cells_evaluated == 0

        move_cell!(s, weight.id, 1)
        @test inspect(s).stats.cells_analyzed == 0
        @test inspect(s).stats.cells_evaluated == 0

        set_folded!(s, weight.id)
        @test inspect(s).stats.cells_analyzed == 0
        @test inspect(s).stats.cells_evaluated == 0

        @test value(s, :total) == 17
    end

    @testset "a no-op update reports no evaluated cells" begin
        s = open_project(STATISTICS_EXAMPLE_ROOT)
        weight = statistics_cell(s, "weight = 1")

        update_cell!(s, weight.id, "weight = 1")

        stats = inspect(s).stats
        @test stats.cells_analyzed == 9
        @test stats.cells_evaluated == 0
        @test value(s, :total) == 17
    end

    @testset "edits report only the cells they rerun" begin
        s = open_project(STATISTICS_EXAMPLE_ROOT)
        weight = statistics_cell(s, "weight = 1")
        helper = statistics_cell(s, "weighted_sum(xs, w) = w * sum(xs)")

        update_cell!(s, weight.id, "weight = 2")
        @test inspect(s).stats.cells_analyzed == 9
        @test inspect(s).stats.cells_evaluated == 5
        @test value(s, :total) == 22

        update_cell!(s, helper.id, "weighted_sum(xs, w) = 3 * w * sum(xs)")
        @test inspect(s).stats.cells_analyzed == 9
        @test inspect(s).stats.cells_evaluated == 5
        @test value(s, :total) == 42
    end

    @testset "a wide helper edit reruns every consumer" begin
        inputs = Sourcebooks.SheetFile("inputs.jl"; cells=[
            Cell("seed = 1"; layer=:define),
            Cell("helper(x) = x + 1"; layer=:transform),
        ])
        values = Sourcebooks.SheetFile("values.jl"; cells=[
            Cell("value_$(index) = helper(seed + $index)"; layer=:transform)
            for index in 1:20
        ])
        s = open_project(write_statistics_project([inputs, values]))

        @test inspect(s).stats.cells_analyzed == 22
        @test inspect(s).stats.cells_evaluated == 22
        @test value(s, :value_20) == 22

        helper = statistics_cell(s, "helper(x) = x + 1")
        update_cell!(s, helper.id, "helper(x) = x + 2")

        @test inspect(s).stats.cells_analyzed == 22
        @test inspect(s).stats.cells_evaluated == 21
        @test value(s, :value_20) == 23
    end

    @testset "disabled and deleted cells report the right work" begin
        s = open_project(STATISTICS_EXAMPLE_ROOT)
        weight = statistics_cell(s, "weight = 1")

        set_disabled!(s, weight.id)
        @test inspect(s).stats.cells_analyzed == 9
        @test inspect(s).stats.cells_evaluated == 1
        @test inspect(s, weight.id).status === :disabled

        update_cell!(s, weight.id, "weight = 3")
        @test inspect(s).stats.cells_analyzed == 9
        @test inspect(s).stats.cells_evaluated == 0
        @test inspect(s, weight.id).status === :disabled

        delete_cell!(s, weight.id)
        @test inspect(s).stats.cells_analyzed == 8
        @test inspect(s).stats.cells_evaluated == 0
    end
end
