# Test items for the reactivity area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=reactivity julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet ReactivitySetup begin
    using UUIDs
    using TOML
    using Sourcebooks

    const REACTIVITY_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")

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

end

@testitem "reactivity: example behavior table" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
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

@testitem "reactivity: deleting a cell clears its bindings" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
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

@testitem "reactivity: edits clear bindings from a compiled caller" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    function delete_input()
        s = open_project(REACTIVITY_EXAMPLE_ROOT)
        delete_cell!(s, REACTIVE_INPUT_RIGHT_ID)
        return s
    end

    s = delete_input()
    @test !isdefined(s.workspace, :right)
    @test inspect(s, REACTIVE_RIGHT_SUM_ID).error isa UndefVarError
    @test !isdefined(s.workspace, :right_sum)
    @test !isdefined(s.workspace, :total)
    @test value(s, :left_sum) == 5
end

@testitem "reactivity: an interrupted edit leaves consistent cell state" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    @test_throws InterruptException update_cell!(s, REACTIVE_INPUT_WEIGHT_ID,
        "weight = throw(InterruptException())")
    @test inspect(s, REACTIVE_INPUT_WEIGHT_ID).error isa InterruptException
    @test inspect(s, REACTIVE_LEFT_SUM_ID).status === :blocked
    @test !isdefined(s.workspace, :weight)
    @test !isdefined(s.workspace, :left_sum)
    @test value(s, :right_sum) == 12

    update_cell!(s, REACTIVE_INPUT_WEIGHT_ID, "weight = 2")
    @test value(s, :total) == 22

    s = new_project(mktempdir(); name="InterruptedSheet")
    interrupted = Cell("input = throw(InterruptException())")
    pending = Cell("independent = 2")
    @test_throws InterruptException add_sheet!(s, "extra.jl"; cells=[interrupted, pending])
    @test inspect(s, pending.id).status === :blocked
    update_cell!(s, interrupted.id, "input = 1")
    @test value(s, :independent) == 2
end

@testitem "reactivity: deleting a sheet clears its bindings" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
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

@testitem "reactivity: redefining a struct updates downstream cells" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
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

@testitem "reactivity: qualified method edits remove the old method" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = new_project(mktempdir(); name="MethodEdit")
    point = Cell("struct Point; x::Int; end")
    extension = Cell("Base.length(p::Point) = p.x")
    result = Cell("point_length = Base.length(Point(4))")
    add_cell!(s, point)
    add_cell!(s, extension)
    add_cell!(s, result)
    @test value(s, :point_length) == 4

    update_cell!(s, extension.id, "Base.length(p::Point) = 2 * p.x")
    @test value(s, :point_length) == 8

    delete_cell!(s, extension.id)
    @test inspect(s, result.id).error isa MethodError
    @test inspect(s).stats.cells_evaluated == 1
end

@testitem "reactivity: keyword method cleanup preserves other overloads" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = new_project(mktempdir(); name="KeywordEdit")
    fallback = Cell("label(x; prefix=\"\") = prefix * \"anything\"")
    specific = Cell("label(x::Int; prefix=\"\") = prefix * string(x)")
    result = Cell("caption = label(3; prefix=\"#\")")
    foreach(cell -> add_cell!(s, cell), [fallback, specific, result])
    @test value(s, :caption) == "#3"

    delete_cell!(s, specific.id)
    @test value(s, :caption) == "#anything"
    @test inspect(s).stats.cells_evaluated == 1
end

@testitem "reactivity: new consumers respect existing runtime failures" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    toolbox = Cell("module Toolbox; f(x) = :fallback; end"; sheet="main.jl")
    extension = Cell("error(\"failed\"); Toolbox.f(x::String) = :specific"; sheet="main.jl")
    reader = Cell("observed = Toolbox.f(\"x\")")
    sheet = Sourcebooks.SheetFile("main.jl"; cells=[toolbox, extension])
    s = open_project(write_reactivity_project([sheet]))
    @test inspect(s, extension.id).status === :error

    add_cell!(s, reader)
    @test inspect(s, reader.id).status === :blocked
    @test inspect(s).stats.cells_evaluated == 0
end

@testitem "reactivity: duplicate method diagnostics follow edits" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    toolbox = Cell("module Toolbox; function f end; end"; sheet="main.jl")
    extensions = [Cell("Toolbox.f(x::Int) = $number"; sheet="main.jl") for number in 1:3]
    sheet = Sourcebooks.SheetFile("main.jl"; cells=[toolbox; extensions])
    s = open_project(write_reactivity_project([sheet]))
    delete_cell!(s, extensions[3].id)

    for cell in extensions[1:2]
        diagnostic = inspect(s, cell.id).error
        @test diagnostic isa MultipleDefinitionsError
        @test Set(other.id for other in diagnostic.cells) == Set(cell.id for cell in extensions[1:2])
    end
end

@testitem "reactivity: add and update cells rerun only their branch" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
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

@testitem "reactivity: new cells fold by sheet kind" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    summary_id = UUID("84000000-0000-4000-8000-000000000001")
    calc_id = UUID("84000000-0000-4000-8000-000000000002")
    open_summary_id = UUID("84000000-0000-4000-8000-000000000003")

    add_cell!(s, "summary.jl", "summary_note = \"new\""; id=summary_id)
    @test Sourcebooks.get_cell(s, summary_id).layer === :summary
    @test Sourcebooks.get_cell(s, summary_id).folded

    add_cell!(s, "calculations.jl", "calculation_note = 1"; id=calc_id)
    @test Sourcebooks.get_cell(s, calc_id).layer === :calculation
    @test !Sourcebooks.get_cell(s, calc_id).folded

    # An explicit value still wins on a summary sheet.
    add_cell!(s, "summary.jl", "open_note = 2"; id=open_summary_id, folded=false)
    @test !Sourcebooks.get_cell(s, open_summary_id).folded
end

@testitem "reactivity: disable, enable, and fold cells" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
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

@testitem "reactivity: add, move, and delete sheets" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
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

@testitem "reactivity: cross-sheet moves update locations and values" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    root = write_reactivity_project([
        Sourcebooks.SheetFile("a.jl"),
        Sourcebooks.SheetFile("nested/b.jl"),
    ]; name="CellMove")
    s = open_project(root)
    location = Cell("location = @__FILE__"; sheet="a.jl")
    file = Cell("filename = basename(location)"; sheet="a.jl")
    add_cell!(s, location)
    add_cell!(s, file)

    move_cell!(s, location.id, 1; sheet="nested/b.jl")
    @test value(s, :location) == joinpath(root, "src", "nested", "b.jl")
    @test value(s, :filename) == "b.jl"
    @test inspect(s).stats.cells_evaluated == 2

    update_cell!(s, location.id; sheet="a.jl", code="location = @__DIR__")
    @test value(s, :location) == joinpath(root, "src")
    @test value(s, :filename) == "src"
    @test Sourcebooks.same_sheet_cells(s.sheets, "a.jl").display_order == [file.id, location.id]
    @test isempty(Sourcebooks.same_sheet_cells(s.sheets, "nested/b.jl").display_order)
    move_cell!(s, location.id, 1)
    @test inspect(s).stats.cells_evaluated == 0
end

@testitem "reactivity: cross-sheet moves reject cycles through top-level calls" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(write_reactivity_project([
        Sourcebooks.SheetFile("a.jl"),
        Sourcebooks.SheetFile("b.jl"),
    ]; name="MoveCycle"))
    input = Cell("input = 1"; sheet="a.jl")
    add_cell!(s, input)
    add_cell!(s, Cell("leaf() = input"; sheet="a.jl"))
    add_cell!(s, Cell("helper() = leaf()"; sheet="a.jl"))
    add_cell!(s, Cell("result = helper()"; sheet="a.jl"))
    add_cell!(s, Cell("observed = result"; sheet="b.jl"))

    @test_throws SheetCycleError move_cell!(s, input.id, 1; sheet="b.jl")
    @test inspect(s, input.id).sheet == "a.jl"
    @test value(s, :observed) == 1
end

@testitem "reactivity: edits that move a function read to load time reject sheet cycles" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    seed = Cell("seed = 7")
    helper = Cell("read_input() = input; snapshot = 0")
    sheets = [
        Sourcebooks.SheetFile("calculations.jl"; cells=[seed, helper]),
        Sourcebooks.SheetFile("inputs.jl"; cells=[Cell("input = seed")]),
    ]
    s = open_project(write_reactivity_project(sheets; name="EditSheetCycle"))

    @test_throws SheetCycleError update_cell!(s, helper.id, "read_input() = 0; snapshot = input")
    @test inspect(s, helper.id).code == helper.code
    @test value(s, :snapshot) == 0
end

@testitem "reactivity: set_imports reruns cells and clears stale import bindings" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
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

@testitem "reactivity: replacing imports removes old names and opens a clean workspace" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = new_project(mktempdir(); name="ImportEdit",
        imports=["using TOML: parsefile", "import TOML as Parser"])
    selective = Cell("parser = parsefile")
    alias = Cell("parser_name = nameof(Parser)")
    exported = Cell("uuid_generator = uuid4")
    add_cell!(s, selective)
    add_cell!(s, alias)
    add_cell!(s, exported)
    @test value(s, :parser) === TOML.parsefile
    @test value(s, :parser_name) === :TOML

    set_imports!(s, ["import UUIDs as Parser"])
    @test inspect(s, selective.id).error isa UndefVarError
    @test value(s, :parser_name) === :UUIDs

    set_imports!(s, ["using UUIDs"])
    @test value(s, :uuid_generator) === uuid4
    set_imports!(s, ["import UUIDs"])
    @test inspect(s, exported.id).error isa UndefVarError
    @test !isdefined(s.workspace, :uuid_generator)
end

@testitem "reactivity: cell-level imports affect the whole workspace" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = new_project(mktempdir(); name="CellImport")
    reader = Cell("uuid_generator = uuid4")
    import_cell = Cell("using UUIDs")
    add_cell!(s, reader)
    @test inspect(s, reader.id).error isa UndefVarError

    add_cell!(s, import_cell)
    @test value(s, :uuid_generator) === uuid4
    update_cell!(s, import_cell.id, "import UUIDs: uuid4")
    @test value(s, :uuid_generator) === uuid4
    delete_cell!(s, import_cell.id)

    @test inspect(s, reader.id).error isa UndefVarError
    @test !isdefined(s.workspace, :uuid4)
end

@testitem "reactivity: mutation arguments are validated" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    unknown = UUID("85000000-0000-4000-8000-000000000001")

    @test_throws KeyError update_cell!(s, unknown, "value = 1")
    @test_throws KeyError delete_cell!(s, unknown)
    @test_throws KeyError move_cell!(s, unknown, 1)
    @test_throws ArgumentError add_cell!(s, "missing.jl", "value = 1")
    @test_throws ArgumentError add_cell!(s, "inputs.jl",
        "value = 1"; id=REACTIVE_INPUT_LEFT_ID)
    @test_throws ArgumentError add_sheet!(s, "inputs.jl")
    @test_throws ArgumentError add_sheet!(s, "ReactiveProject")
    @test_throws ArgumentError add_sheet!(s, "inputs.jl/nested")
    @test_throws ArgumentError add_sheet!(s, "ReactiveProject.jl/nested")
    @test_throws ArgumentError delete_sheet!(s, "missing.jl")
    @test_throws ArgumentError move_sheet!(s, "missing.jl", 1)
    @test_throws ArgumentError move_sheet!(s, "inputs.jl", 99)
    @test_throws ArgumentError move_cell!(s, REACTIVE_TOTAL_ID, 99)
    @test_throws ArgumentError move_cell!(s, REACTIVE_TOTAL_ID, 1; sheet="missing.jl")
end

@testitem "reactivity: dedicated calculation and summary sheets enforce allowed cell layers" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    @test inspect(s).sheet_kinds == Dict(
        "summary.jl" => :summary,
        "inputs.jl" => :calculation,
        "calculations.jl" => :calculation,
    )

    add_sheet!(s, "report.jl"; kind=:summary)
    @test inspect(s).sheet_kinds["report.jl"] === :summary

    # Adding code without a layer keyword defaults to :summary on a summary sheet.
    summary_id = UUID("86000000-0000-4000-8000-000000000001")
    add_cell!(s, "report.jl", "report_total = total * 10"; id=summary_id)
    @test inspect(s, summary_id).layer === :summary
    @test value(s, :report_total) == 170

    @test_throws ArgumentError add_cell!(s, "calculations.jl", "bad_summary = 1"; layer=:summary)
    @test_throws ArgumentError add_cell!(s, "report.jl", "bad_calculation = 1"; layer=:calculation)
    @test_throws ArgumentError add_sheet!(s, "bad_summary.jl"; kind=:summary, cells=[Cell("x = 1")])
    @test_throws ArgumentError add_sheet!(s, "bad_calc.jl"; kind=:calculation, cells=[Cell("x = 1"; layer=:summary)])
    @test_throws ArgumentError update_cell!(s, REACTIVE_TOTAL_ID; layer=:summary)
    @test_throws ArgumentError update_cell!(s, summary_id; layer=:calculation)
    @test_throws ArgumentError move_cell!(s, REACTIVE_TOTAL_ID, 1; sheet="report.jl")
    @test_throws ArgumentError move_cell!(s, summary_id, 1; sheet="calculations.jl")

    # Valid same-kind moves and explicit cross-kind layer conversions still succeed.
    move_cell!(s, summary_id, 1; sheet="summary.jl")
    @test inspect(s, summary_id).sheet == "summary.jl"
    @test value(s, :report_total) == 170

    update_cell!(s, summary_id; sheet="calculations.jl", layer=:calculation)
    @test inspect(s, summary_id).sheet == "calculations.jl"
    @test inspect(s, summary_id).layer === :calculation
    @test value(s, :report_total) == 170
end
