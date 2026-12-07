using Test
using UUIDs
using PlutoDependencyExplorer
using Sourcebooks

const EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")

const INPUT_LEFT_ID = UUID("10000000-0000-4000-8000-000000000001")
const CALC_HELPER_ID = UUID("20000000-0000-4000-8000-000000000001")
const CALC_TOTAL_ID = UUID("20000000-0000-4000-8000-000000000004")
const SUMMARY_HEADLINE_ID = UUID("30000000-0000-4000-8000-000000000002")

@testset "topology" begin
    @testset "example project analyzes clean" begin
        source = Sourcebooks.read_project_files(EXAMPLE_ROOT)
        topo = analyze(source)

        @test topo.statuses[INPUT_LEFT_ID] == :ok
        @test topo.statuses[CALC_HELPER_ID] == :ok
        @test topo.statuses[CALC_TOTAL_ID] == :ok
        @test topo.statuses[SUMMARY_HEADLINE_ID] == :ok
        @test length(topo.statuses) == 9
        @test all(==(:ok), values(topo.statuses))
        @test isempty(topo.diagnostics)

        @test topo.include_order == ["inputs.jl", "calculations.jl", "summary.jl"]
        @test topo.sheet_order == source.project.sheet_order

        positions = Dict{UUID,Int}(cell.id => i for (i, cell) in enumerate(topo.execution_order))
        @test length(positions) == 9
        @test positions[CALC_HELPER_ID] < positions[CALC_TOTAL_ID]
        @test positions[INPUT_LEFT_ID] < positions[CALC_TOTAL_ID]
        @test positions[CALC_TOTAL_ID] < positions[SUMMARY_HEADLINE_ID]

        @test topo.topology isa PlutoDependencyExplorer.NotebookTopology
        @test length(topo.topology.cell_order) == 9
    end

    @testset "out-of-order tabs and cells sort into valid orders" begin
        sheet_a = Sourcebooks.SheetFile("a.jl"; cells=[
            Cell("first_value = 1"; id=UUID("50000000-0000-4000-8000-000000000001"), sheet="a.jl"),
        ])
        sheet_b = Sourcebooks.SheetFile("b.jl"; cells=[
            Cell("second_value = helper_value + 1"; id=UUID("51000000-0000-4000-8000-000000000001"), sheet="b.jl"),
            Cell("helper_value = 1"; id=UUID("51000000-0000-4000-8000-000000000002"), sheet="b.jl"),
        ])
        sheet_c = Sourcebooks.SheetFile("c.jl"; cells=[
            Cell("third_value = second_value"; id=UUID("52000000-0000-4000-8000-000000000001"), sheet="c.jl"),
        ])

        source = Sourcebooks.ProjectSource(
            "synthetic",
            Sourcebooks.ProjectFile("Synthetic"; includes=["c.jl", "b.jl", "a.jl"]),
            [sheet_c, sheet_b, sheet_a],
        )
        topo = analyze(source)

        @test topo.include_order == ["b.jl", "c.jl", "a.jl"]
        @test topo.sheet_order == ["c.jl", "b.jl", "a.jl"]
        @test isempty(topo.diagnostics)

        executed = [cell.id for cell in topo.execution_order]
        @test executed == [
            UUID("51000000-0000-4000-8000-000000000002"),
            UUID("51000000-0000-4000-8000-000000000001"),
            UUID("52000000-0000-4000-8000-000000000001"),
            UUID("50000000-0000-4000-8000-000000000001"),
        ]
    end

    @testset "a define cell cannot read a present value" begin
        present = Cell("headline_value = total_value"; id=UUID("60000000-0000-4000-8000-000000000001"), sheet="layers.jl", layer=:present)
        shared = Cell("total_value = 41 + 1"; id=UUID("60000000-0000-4000-8000-000000000002"), sheet="layers.jl", layer=:transform)
        bad = Cell("flag_value = headline_value"; id=UUID("60000000-0000-4000-8000-000000000003"), sheet="layers.jl", layer=:define)
        dependent = Cell("count_value = flag_value + 1"; id=UUID("60000000-0000-4000-8000-000000000004"), sheet="layers.jl", layer=:transform)

        topo = analyze([bad, dependent, present, shared])

        @test topo.statuses[bad.id] == :error
        diagnosis = topo.diagnostics[bad.id]
        @test diagnosis isa LayerError
        @test diagnosis.cell == bad
        @test diagnosis.symbols == [:headline_value]

        @test topo.statuses[dependent.id] == :blocked
        @test topo.statuses[present.id] == :ok
        @test topo.statuses[shared.id] == :ok

        executed = [cell.id for cell in topo.execution_order]
        @test sort(executed; by=string) == sort([present.id, shared.id]; by=string)
    end

    @testset "variable cycles mark both cells as errors" begin
        left = Cell("cycle_left = cycle_right"; id=UUID("61000000-0000-4000-8000-000000000001"), sheet="cycle.jl")
        right = Cell("cycle_right = cycle_left"; id=UUID("61000000-0000-4000-8000-000000000002"), sheet="cycle.jl")
        outside = Cell("cycle_out = cycle_left + 1"; id=UUID("61000000-0000-4000-8000-000000000003"), sheet="cycle.jl")

        topo = analyze([left, right, outside])

        @test topo.statuses[left.id] == :error
        @test topo.statuses[right.id] == :error
        diagnosis = topo.diagnostics[left.id]
        @test diagnosis isa CyclicReferenceError
        @test diagnosis.symbols == [:cycle_left, :cycle_right]
        @test [cell.id for cell in diagnosis.cells] == sort([left.id, right.id]; by=string)

        @test topo.statuses[outside.id] == :blocked
        @test isempty(topo.execution_order)
    end

    @testset "two cells defining one name fail" begin
        first = Cell("shared_value = 1"; id=UUID("62000000-0000-4000-8000-000000000001"), sheet="one.jl")
        second = Cell("shared_value = 2"; id=UUID("62000000-0000-4000-8000-000000000002"), sheet="two.jl")
        reader = Cell("reader_value = shared_value"; id=UUID("62000000-0000-4000-8000-000000000003"), sheet="three.jl")

        topo = analyze([first, second, reader])

        @test topo.statuses[first.id] == :error
        @test topo.statuses[second.id] == :error
        diagnosis = topo.diagnostics[first.id]
        @test diagnosis isa MultipleDefinitionsError
        @test diagnosis.symbols == [:shared_value]
        @test [cell.id for cell in diagnosis.cells] == sort([first.id, second.id]; by=string)
        @test topo.statuses[reader.id] == :blocked
        @test !haskey(topo.diagnostics, reader.id)

        @test topo.include_order == ["one.jl", "two.jl", "three.jl"]
        @test isempty(topo.execution_order)
    end

    @testset "mutual top-level values across sheets fail as a sheet cycle" begin
        left_cell = Cell("left_value = right_value"; id=UUID("63000000-0000-4000-8000-000000000001"), sheet="left.jl")
        right_cell = Cell("right_value = left_value"; id=UUID("63000000-0000-4000-8000-000000000002"), sheet="right.jl")

        left_sheet = Sourcebooks.SheetFile("left.jl"; cells=[left_cell])
        right_sheet = Sourcebooks.SheetFile("right.jl"; cells=[right_cell])
        source = Sourcebooks.ProjectSource(
            "synthetic",
            Sourcebooks.ProjectFile("Cyclic"; includes=["left.jl", "right.jl"]),
            [left_sheet, right_sheet],
        )

        err = try
            analyze(source)
            error("analyze returned instead of failing")
        catch caught
            caught
        end

        @test err isa SheetCycleError
        @test err.sheets == ["left.jl", "right.jl"]
        @test err.symbols == [:left_value, :right_value]
        @test [cell.id for cell in err.cells] == sort([left_cell.id, right_cell.id]; by=string)
    end

    @testset "mutual function calls across sheets stay valid" begin
        left_cell = Cell("mutual_left(x) = mutual_right(x) + 1"; id=UUID("64000000-0000-4000-8000-000000000001"), sheet="left.jl")
        right_cell = Cell("mutual_right(x) = mutual_left(x)"; id=UUID("64000000-0000-4000-8000-000000000002"), sheet="right.jl")

        left_sheet = Sourcebooks.SheetFile("left.jl"; cells=[left_cell])
        right_sheet = Sourcebooks.SheetFile("right.jl"; cells=[right_cell])
        source = Sourcebooks.ProjectSource(
            "synthetic",
            Sourcebooks.ProjectFile("Mutual"; includes=["left.jl", "right.jl"]),
            [left_sheet, right_sheet],
        )

        topo = analyze(source)

        @test isempty(topo.diagnostics)
        @test topo.statuses[left_cell.id] == :ok
        @test topo.statuses[right_cell.id] == :ok
        @test topo.include_order == ["left.jl", "right.jl"]
        @test length(topo.execution_order) == 2
    end

    @testset "a broken cell reports its sheet and id" begin
        broken = Cell("broken_cell = "; id=UUID("65000000-0000-4000-8000-000000000001"), sheet="bad.jl")

        topo = analyze([broken])

        @test topo.statuses[broken.id] == :error
        diagnosis = topo.diagnostics[broken.id]
        @test diagnosis isa CellParseError
        @test diagnosis.cell == broken
        @test occursin("bad.jl", diagnosis.message)
        @test isempty(topo.execution_order)
    end

    @testset "disabled cells stay out of the topology" begin
        disabled = Cell("hidden_value = 1"; id=UUID("66000000-0000-4000-8000-000000000001"), sheet="off.jl", disabled=true)
        reader = Cell("reader_value = hidden_value"; id=UUID("66000000-0000-4000-8000-000000000002"), sheet="off.jl")

        topo = analyze([disabled, reader])

        @test topo.statuses[disabled.id] == :disabled
        @test topo.statuses[reader.id] == :ok
        @test isempty(topo.diagnostics)
        @test [cell.id for cell in topo.execution_order] == [reader.id]
        @test length(topo.topology.cell_order) == 1
    end

    @testset "analyze sorts shuffled example cells" begin
        source = Sourcebooks.read_project_files(EXAMPLE_ROOT)
        shuffled = reduce(vcat, (reverse(sheet.cells) for sheet in reverse(source.sheets)); init=Cell[])

        topo = analyze(shuffled)

        @test length(topo.execution_order) == 9
        @test topo.include_order == ["inputs.jl", "calculations.jl", "summary.jl"]
        @test isempty(topo.diagnostics)
    end
end
