using Test
using UUIDs
using TOML
using Sourcebooks

const REACTIVITY_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")

const REACTIVE_INPUT_LEFT_ID = UUID("10000000-0000-4000-8000-000000000001")
const REACTIVE_INPUT_RIGHT_ID = UUID("10000000-0000-4000-8000-000000000002")
const REACTIVE_INPUT_WEIGHT_ID = UUID("10000000-0000-4000-8000-000000000003")
const REACTIVE_HELPER_ID = UUID("20000000-0000-4000-8000-000000000001")
const REACTIVE_LEFT_SUM_ID = UUID("20000000-0000-4000-8000-000000000002")
const REACTIVE_RIGHT_SUM_ID = UUID("20000000-0000-4000-8000-000000000003")
const REACTIVE_TOTAL_ID = UUID("20000000-0000-4000-8000-000000000004")
const REACTIVE_TABLE_ID = UUID("30000000-0000-4000-8000-000000000001")
const REACTIVE_HEADLINE_ID = UUID("30000000-0000-4000-8000-000000000002")

"""
    write_reactivity_project(sheets; imports, name)

Write a throwaway project under a fresh temporary directory and return its root.
"""
function write_reactivity_project(sheets::Vector{Sourcebooks.SheetFile};
    imports=String[], name="ReactiveTemp")
    root = mktempdir()
    project = Sourcebooks.ProjectFile(name;
        imports=imports,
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

function example_role(s::Session, code::AbstractString)
    matches = Sourcebooks.Cell[cell for cell in values(s.cells) if cell.code == code]
    length(matches) == 1 || error("Expected one cell with code $(repr(code)).")
    return only(matches)
end

@testset "reactivity" begin
    @testset "example behavior table" begin
        s = open_project(REACTIVITY_EXAMPLE_ROOT)

        @test value(s, :left_sum) == 5
        @test value(s, :right_sum) == 12
        @test value(s, :total) == 17
        @test value(s, :headline) == "Total across branches: 17"

        # Sheet and cell moves keep every value and run nothing.
        move_sheet!(s, "inputs.jl", 1)
        @test inspect(s).sheets == ["inputs.jl", "summary.jl", "calculations.jl"]
        @test inspect(s).stats.cells_evaluated == 0
        @test (value(s, :left_sum), value(s, :right_sum), value(s, :total)) == (5, 12, 17)

        move_cell!(s, REACTIVE_HELPER_ID, 1)
        @test inspect(s).stats.cells_evaluated == 0
        @test Sourcebooks.same_sheet_cells(s.sheets, "calculations.jl").display_order[1] ==
              REACTIVE_HELPER_ID
        @test (value(s, :left_sum), value(s, :right_sum), value(s, :total)) == (5, 12, 17)

        untouched_runtime = inspect(s, REACTIVE_INPUT_RIGHT_ID).runtime
        update_cell!(s, REACTIVE_INPUT_WEIGHT_ID, "weight = 2")

        @test (value(s, :left_sum), value(s, :right_sum), value(s, :total)) == (10, 12, 22)
        @test value(s, :headline) == "Total across branches: 22"
        @test inspect(s).stats.cells_evaluated == 5
        @test inspect(s, REACTIVE_INPUT_RIGHT_ID).runtime == untouched_runtime

        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        update_cell!(s, REACTIVE_HELPER_ID, "weighted_sum(xs, w) = 3 * w * sum(xs)")

        @test (value(s, :left_sum), value(s, :right_sum), value(s, :total)) == (15, 12, 27)
        @test value(s, :headline) == "Total across branches: 27"
        @test inspect(s).stats.cells_evaluated == 5

        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        update_cell!(s, REACTIVE_LEFT_SUM_ID, "left_sum = headline")

        @test inspect(s, REACTIVE_LEFT_SUM_ID).error isa LayerError
        @test inspect(s, REACTIVE_LEFT_SUM_ID).status === :error
        @test inspect(s, REACTIVE_TOTAL_ID).status === :blocked
        @test inspect(s, REACTIVE_TABLE_ID).status === :blocked
        @test inspect(s, REACTIVE_HEADLINE_ID).status === :blocked
        @test inspect(s, REACTIVE_RIGHT_SUM_ID).status === :ok
        @test value(s, :right_sum) == 12
        @test inspect(s).stats.cells_evaluated == 0

        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        update_cell!(s, REACTIVE_TOTAL_ID, "total = left_sum + right_sum")

        @test inspect(s).stats.cells_evaluated == 0
        @test value(s, :total) == 17
    end

    @testset "deleting a cell clears its bindings" begin
        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        delete_cell!(s, REACTIVE_INPUT_RIGHT_ID)

        @test !isdefined(s.workspace, :right)
        @test inspect(s, REACTIVE_RIGHT_SUM_ID).status === :error
        @test inspect(s, REACTIVE_RIGHT_SUM_ID).error isa UndefVarError
        @test inspect(s, REACTIVE_TOTAL_ID).status === :blocked
        @test inspect(s, REACTIVE_TABLE_ID).status === :blocked
        @test inspect(s).stats.cells_evaluated == 1
        @test_throws ValueUnavailableError value(s, :right_sum)
        @test_throws KeyError inspect(s, REACTIVE_INPUT_RIGHT_ID)
    end

    @testset "deleting a sheet clears its bindings" begin
        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        delete_sheet!(s, "calculations.jl")

        @test inspect(s).sheets == ["summary.jl", "inputs.jl"]
        @test !isdefined(s.workspace, :weighted_sum)
        @test !isdefined(s.workspace, :total)
        @test inspect(s, REACTIVE_TABLE_ID).status === :error
        @test inspect(s, REACTIVE_TABLE_ID).error isa UndefVarError
        @test inspect(s, REACTIVE_HEADLINE_ID).status === :error
        @test inspect(s).stats.cells_evaluated == 2

        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        delete_sheet!(s, "inputs.jl")

        @test !isdefined(s.workspace, :left)
        @test !isdefined(s.workspace, :right)
        @test inspect(s, REACTIVE_LEFT_SUM_ID).status === :error
        @test inspect(s, REACTIVE_RIGHT_SUM_ID).status === :error
        @test inspect(s, REACTIVE_TOTAL_ID).status === :blocked
        @test inspect(s).stats.cells_evaluated == 2
    end

    @testset "redefining a struct updates downstream cells" begin
        point = Cell("struct Point; x::Int; end"; id=UUID("81000000-0000-4000-8000-000000000001"), sheet="main.jl")
        reader = Cell("point_value = Point(4).x"; id=UUID("81000000-0000-4000-8000-000000000002"), sheet="main.jl")
        label = Cell("point_label = \"value \" * string(point_value)"; id=UUID("81000000-0000-4000-8000-000000000003"), sheet="main.jl")
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[label, reader, point])
        s = open_project(write_reactivity_project([sheet]))

        @test value(s, :point_value) == 4
        @test value(s, :point_label) == "value 4"

        update_cell!(s, point.id,
            "struct Point; x::Int; Point(x::Int) = new(x + 10); end")

        @test value(s, :point_value) == 14
        @test value(s, :point_label) == "value 14"
        @test inspect(s).stats.cells_evaluated == 3
    end

    @testset "add and update cells rerun only their branch" begin
        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        new_id = UUID("82000000-0000-4000-8000-000000000001")
        dependent_id = UUID("82000000-0000-4000-8000-000000000002")
        untouched_runtime = inspect(s, REACTIVE_INPUT_LEFT_ID).runtime

        add_cell!(s, "calculations.jl", "double_total = total * 2"; id=new_id, index=1)

        @test value(s, :double_total) == 34
        @test Sourcebooks.same_sheet_cells(s.sheets, "calculations.jl").display_order[1] == new_id
        @test inspect(s).stats.cells_evaluated == 1
        @test inspect(s, REACTIVE_INPUT_LEFT_ID).runtime == untouched_runtime

        add_cell!(s, "calculations.jl", "extra_total = double_total + 1"; id=dependent_id)

        @test value(s, :extra_total) == 35
        @test inspect(s).stats.cells_evaluated == 1

        update_cell!(s, new_id, "triple_total = total * 3")

        @test !isdefined(s.workspace, :double_total)
        @test value(s, :triple_total) == 51
        @test inspect(s, dependent_id).status === :error
        @test inspect(s, dependent_id).error isa UndefVarError
        @test inspect(s).stats.cells_evaluated == 2

        delete_cell!(s, new_id)

        @test !isdefined(s.workspace, :triple_total)
        @test inspect(s, dependent_id).status === :error
        @test value(s, :total) == 17
    end

    @testset "disable, enable, and fold cells" begin
        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        set_folded!(s, REACTIVE_TOTAL_ID)

        @test Sourcebooks.get_cell(s, REACTIVE_TOTAL_ID).folded
        @test inspect(s).stats.cells_evaluated == 0
        @test value(s, :total) == 17

        set_disabled!(s, REACTIVE_INPUT_WEIGHT_ID)

        @test inspect(s, REACTIVE_INPUT_WEIGHT_ID).status === :disabled
        @test !isdefined(s.workspace, :weight)
        @test inspect(s, REACTIVE_LEFT_SUM_ID).status === :error
        @test inspect(s, REACTIVE_LEFT_SUM_ID).error isa UndefVarError
        @test inspect(s, REACTIVE_TOTAL_ID).status === :blocked
        @test inspect(s).stats.cells_evaluated == 1

        set_disabled!(s, REACTIVE_INPUT_WEIGHT_ID, false)

        @test inspect(s, REACTIVE_INPUT_WEIGHT_ID).status === :ok
        @test (value(s, :left_sum), value(s, :right_sum), value(s, :total)) == (5, 12, 17)
        @test inspect(s).stats.cells_evaluated == 5
    end

    @testset "add, move, and delete sheets" begin
        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        extra_id = UUID("83000000-0000-4000-8000-000000000001")

        add_sheet!(s, "extras.jl"; index=1)

        @test inspect(s).sheets == ["extras.jl", "summary.jl", "inputs.jl", "calculations.jl"]
        @test inspect(s).stats.cells_evaluated == 0

        add_cell!(s, "extras.jl", "extra_value = total + 1"; id=extra_id)

        @test value(s, :extra_value) == 18
        @test inspect(s).stats.cells_evaluated == 1

        move_sheet!(s, "extras.jl", 4)

        @test inspect(s).sheets == ["summary.jl", "inputs.jl", "calculations.jl", "extras.jl"]
        @test inspect(s).stats.cells_evaluated == 0
        @test value(s, :extra_value) == 18

        delete_sheet!(s, "extras.jl")

        @test inspect(s).sheets == ["summary.jl", "inputs.jl", "calculations.jl"]
        @test !isdefined(s.workspace, :extra_value)
        @test inspect(s).stats.cells_evaluated == 0
    end

    @testset "set_imports reruns cells and clears stale import bindings" begin
        cell = Cell("toml_value = nameof(TOML)";
            id=UUID("84000000-0000-4000-8000-000000000001"), sheet="main.jl")
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[cell])
        s = open_project(write_reactivity_project([sheet]))

        @test inspect(s).status === :invalid
        @test inspect(s).cells[1].error isa UndefVarError

        set_imports!(s, ["using TOML"])

        @test inspect(s).status === :ready
        @test value(s, :toml_value) === :TOML
        @test isdefined(s.workspace, :TOML)

        set_imports!(s, String[])

        @test inspect(s).status === :invalid
        @test inspect(s).cells[1].error isa UndefVarError
        @test !isdefined(s.workspace, :TOML)

        @test_throws ArgumentError set_imports!(s, ["x = 1"])
        @test isempty(s.project.imports)
    end

    @testset "mutation arguments are validated" begin
        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        unknown = UUID("85000000-0000-4000-8000-000000000001")

        @test_throws KeyError update_cell!(s, unknown, "value = 1")
        @test_throws KeyError delete_cell!(s, unknown)
        @test_throws KeyError move_cell!(s, unknown, 1)
        @test_throws ArgumentError add_cell!(s, "missing.jl", "value = 1")
        @test_throws ArgumentError add_cell!(s, "inputs.jl",
            "value = 1"; id=REACTIVE_INPUT_LEFT_ID)
        @test_throws ArgumentError add_sheet!(s, "inputs.jl")
        @test_throws ArgumentError delete_sheet!(s, "missing.jl")
        @test_throws ArgumentError move_sheet!(s, "missing.jl", 1)
        @test_throws ArgumentError move_sheet!(s, "inputs.jl", 99)
        @test_throws ArgumentError move_cell!(s, REACTIVE_TOTAL_ID, 99)
        @test_throws ArgumentError move_cell!(s, REACTIVE_TOTAL_ID, 1; sheet="missing.jl")
    end
end
