# Test items for the reactivity area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=reactivity julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'

@testsnippet ReactivitySetup begin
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
        )
        Sourcebooks.write_project_files(Sourcebooks.ProjectSource(root, project, sheets))
        write(joinpath(root, "Project.toml"), sprint(io -> TOML.print(io, Dict(
            "name" => name,
            "uuid" => string(uuid4()),
            "version" => "0.1.0",
        ))))
        return root
    end
end

@testitem "reactivity: example behavior table" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)

    @test value(s, :left_sum) == 5
    @test value(s, :right_sum) == 12
    @test value(s, :total) == 17
    @test value(s, :headline) == "Total across branches: 17"

    # Cell moves keep every value and run nothing.
    move_cell!(s, REACTIVE_HELPER_ID, 1)
    @test inspect(s).stats.cells_evaluated == 0
    @test Sourcebooks.same_sheet_cells(s.sheets, "calculations.jl").display_order[1] ==
          REACTIVE_HELPER_ID
    @test (value(s, :left_sum), value(s, :right_sum), value(s, :total)) == (5, 12, 17)

    untouched_runtime = inspect(s, REACTIVE_INPUT_RIGHT_ID).runtime
    update_cell!(s, REACTIVE_INPUT_WEIGHT_ID, "weight = 2")

    @test (value(s, :left_sum), value(s, :right_sum), value(s, :total)) == (10, 12, 22)
    @test value(s, :headline) == "Total across branches: 22"
    @test inspect(s).stats.cells_evaluated == 6
    @test inspect(s, REACTIVE_INPUT_RIGHT_ID).runtime == untouched_runtime

    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    update_cell!(s, REACTIVE_HELPER_ID, "weighted_sum(xs, w) = 3 * w * sum(xs)")

    @test (value(s, :left_sum), value(s, :right_sum), value(s, :total)) == (15, 12, 27)
    @test value(s, :headline) == "Total across branches: 27"
    @test inspect(s).stats.cells_evaluated == 6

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
    update_cell!(s, REACTIVE_TOTAL_ID,
        "total = only(branch_weights * [left_sum, right_sum])")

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

@testitem "reactivity: deleting a sheet clears its bindings" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    delete_sheet!(s, "calculations.jl")

    @test inspect(s).sheets == [
        "inputs.jl",
        "model/shares.jl",
        "notes/methodology.jl",
        "reports/summary.jl",
    ]
    @test !isdefined(s.workspace, :weighted_sum)
    @test !isdefined(s.workspace, :total)
    @test inspect(s, REACTIVE_TABLE_ID).status === :error
    @test inspect(s, REACTIVE_TABLE_ID).error isa UndefVarError
    @test inspect(s, REACTIVE_HEADLINE_ID).status === :error
    @test inspect(s).stats.cells_evaluated == 3

    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    delete_sheet!(s, "inputs.jl")

    @test !isdefined(s.workspace, :left)
    @test !isdefined(s.workspace, :right)
    @test inspect(s, REACTIVE_LEFT_SUM_ID).status === :error
    @test inspect(s, REACTIVE_RIGHT_SUM_ID).status === :error
    @test inspect(s, REACTIVE_TOTAL_ID).status === :blocked
    @test inspect(s).stats.cells_evaluated == 2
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
    @test inspect(s).stats.cells_evaluated == 6
end

@testitem "reactivity: disabled sheets lock cells and restore flags on enable" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    set_disabled!(s, REACTIVE_INPUT_WEIGHT_ID)
    @test inspect(s, REACTIVE_INPUT_WEIGHT_ID).status === :disabled

    set_sheet_disabled!(s, "inputs.jl")
    @test "inputs.jl" in s.project.disabled_sheets
    @test Sourcebooks.sheet_disabled(s, "inputs.jl")
    for id in (REACTIVE_INPUT_LEFT_ID, REACTIVE_INPUT_RIGHT_ID, REACTIVE_INPUT_WEIGHT_ID)
        @test inspect(s, id).status === :disabled
    end
    @test !isdefined(s.workspace, :left)
    @test !isdefined(s.workspace, :right)
    @test !isdefined(s.workspace, :weight)
    @test inspect(s, REACTIVE_LEFT_SUM_ID).status === :error
    @test inspect(s, REACTIVE_TOTAL_ID).status === :blocked
    @test Sourcebooks.sheet_status(s, Sourcebooks.same_sheet_cells(s.sheets, "inputs.jl")) == "disabled"
    runs_before_guards = s.stats.cells_evaluated

    @test_throws ArgumentError update_cell!(s, REACTIVE_INPUT_WEIGHT_ID, "weight = 2")
    @test_throws ArgumentError update_cell!(s, REACTIVE_INPUT_WEIGHT_ID, "weight = 1"; force_run=true)
    @test_throws ArgumentError format_cell!(s, REACTIVE_INPUT_WEIGHT_ID)
    @test_throws ArgumentError add_cell!(s, "inputs.jl", "extra = 1")
    @test_throws ArgumentError delete_cell!(s, REACTIVE_INPUT_WEIGHT_ID)
    @test_throws ArgumentError move_cell!(s, REACTIVE_INPUT_WEIGHT_ID, 1)
    @test_throws ArgumentError move_cell!(s, REACTIVE_HELPER_ID, 1; sheet="inputs.jl")
    @test_throws ArgumentError set_folded!(s, REACTIVE_INPUT_WEIGHT_ID)
    @test_throws ArgumentError set_disabled!(s, REACTIVE_INPUT_WEIGHT_ID, false)
    @test_throws ArgumentError Sourcebooks.update_multiple_cells!(s,
        [Dict("cell_id" => string(REACTIVE_INPUT_WEIGHT_ID), "code" => "weight = 2")])
    @test_throws ArgumentError Sourcebooks.session_action!(s, "add_cell",
        Dict("sheet" => "inputs.jl", "code" => "extra = 1"))
    @test Sourcebooks.get_cell(s, REACTIVE_INPUT_WEIGHT_ID).code == "weight = 1"
    @test s.stats.cells_evaluated == runs_before_guards

    restart!(s)
    @test !isdefined(s.workspace, :left)
    @test inspect(s, REACTIVE_INPUT_WEIGHT_ID).status === :disabled

    rename_sheet!(s, "inputs.jl", "inputs_renamed.jl")
    @test s.project.disabled_sheets == Set(["inputs_renamed.jl"])
    @test all(cell -> cell.sheet == "inputs_renamed.jl",
        Sourcebooks.same_sheet_cells(s.sheets, "inputs_renamed.jl").cells)
    @test inspect(s, REACTIVE_INPUT_LEFT_ID).status === :disabled

    Sourcebooks.session_action!(s, "set_sheet_disabled",
        Dict("name" => "inputs_renamed.jl", "disabled" => false))
    @test isempty(s.project.disabled_sheets)
    @test inspect(s, REACTIVE_INPUT_WEIGHT_ID).status === :disabled
    @test inspect(s, REACTIVE_INPUT_LEFT_ID).status === :ok
    @test inspect(s, REACTIVE_INPUT_RIGHT_ID).status === :ok
    @test inspect(s, REACTIVE_LEFT_SUM_ID).status === :error

    set_disabled!(s, REACTIVE_INPUT_WEIGHT_ID, false)
    @test inspect(s, REACTIVE_INPUT_WEIGHT_ID).status === :ok
    @test value(s, :total) == 17
end

@testitem "reactivity: duplicate sheet creates disabled cells with new ids" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = new_project(mktempdir(); name="DuplicateSheet")
    base = Cell("base = 1")
    source = Cell("source_value = 2"; folded=true, metadata=Dict("title" => "Source"))
    add_cell!(s, "sheet1.jl", base)
    add_cell!(s, "sheet1.jl", source)
    add_sheet!(s, "report.jl"; kind=:summary)
    add_cell!(s, "report.jl", "summary_value = source_value + 1"; layer=:summary)

    duplicate_sheet!(s, "sheet1.jl", "copies/sheet1_copy")
    copied_name = "copies/sheet1_copy.jl"
    @test copied_name in s.project.includes
    @test !(copied_name in s.project.disabled_sheets)
    @test !Sourcebooks.sheet_disabled(s, copied_name)
    @test inspect(s).stats.cells_evaluated == 0
    @test value(s, :base) == 1
    @test value(s, :summary_value) == 3

    original = Sourcebooks.same_sheet_cells(s.sheets, "sheet1.jl")
    copied = Sourcebooks.same_sheet_cells(s.sheets, copied_name)
    @test copied.version == original.version
    @test copied.kind === original.kind
    @test [cell.code for cell in copied.cells] == [cell.code for cell in original.cells]
    @test all(cell -> cell.disabled, copied.cells)
    @test all(cell -> cell.sheet == copied_name, copied.cells)
    @test isdisjoint(Set(cell.id for cell in copied.cells), Set(cell.id for cell in original.cells))
    @test Set(copied.display_order) == Set(cell.id for cell in copied.cells)
    copied_source = only(filter(cell -> cell.code == "source_value = 2", copied.cells))
    @test copied_source.folded
    @test copied_source.metadata == Dict("title" => "Source")
    @test inspect(s, copied_source.id).status === :disabled

    set_disabled!(s, copied_source.id, false)
    @test inspect(s, copied_source.id).status === :error
    @test inspect(s, copied_source.id).error isa Sourcebooks.MultipleDefinitionsError
    set_disabled!(s, copied_source.id, true)
    update_cell!(s, copied_source.id, "copied_value = source_value + 10")
    @test inspect(s, copied_source.id).status === :disabled
    set_disabled!(s, copied_source.id, false)
    @test value(s, :copied_value) == 12

    reply = Sourcebooks.session_action!(s, "duplicate_sheet",
        Dict("name" => "report.jl", "new_name" => "report_copy"))
    @test reply["sheet"] == "report_copy.jl"
    copied_report = Sourcebooks.same_sheet_cells(s.sheets, "report_copy.jl")
    @test copied_report.kind === :summary
    @test all(cell -> cell.disabled && cell.layer === :summary, copied_report.cells)
    @test inspect(s).stats.cells_evaluated == 0

    @test_throws ArgumentError duplicate_sheet!(s, "sheet1.jl", "sheet1.jl")
    @test_throws ArgumentError duplicate_sheet!(s, "sheet1.jl", "report.jl")
    @test_throws ArgumentError duplicate_sheet!(s, "sheet1.jl", "DuplicateSheet.jl")
    @test_throws ArgumentError duplicate_sheet!(s, "sheet1.jl", "../outside.jl")
    @test_throws ArgumentError duplicate_sheet!(s, "missing.jl", "other.jl")
end

@testitem "reactivity: duplicate keeps terminal and isolated expression cells enabled" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = new_project(mktempdir(); name="DuplicateExpressions")
    add_sheet!(s, "terminal.jl")
    add_cell!(s, "terminal.jl", "a = 1")
    add_cell!(s, "terminal.jl", "b = 2")
    add_cell!(s, "terminal.jl", "a + b")
    add_sheet!(s, "isolated.jl")
    add_cell!(s, "isolated.jl", "1 + 1")
    add_sheet!(s, "partial.jl")
    add_cell!(s, "partial.jl", "c = 3")
    add_cell!(s, "partial.jl", "d = 4")
    add_cell!(s, "partial.jl", "c + 1")
    add_cell!(s, "partial.jl", "total = c + d")

    duplicate_sheet!(s, "terminal.jl", "terminal_copy.jl")
    terminal = Sourcebooks.same_sheet_cells(s.sheets, "terminal_copy.jl")
    terminal_disabled = Dict(cell.code => cell.disabled for cell in terminal.cells)
    @test terminal_disabled["a = 1"]
    @test terminal_disabled["b = 2"]
    @test !terminal_disabled["a + b"]
    @test inspect(s, only(filter(cell -> cell.code == "a + b", terminal.cells)).id).status === :ok
    @test inspect(s, only(filter(cell -> cell.code == "a + b", terminal.cells)).id).output == 3
    @test s.stats.cells_evaluated == 1

    duplicate_sheet!(s, "isolated.jl", "isolated_copy.jl")
    isolated = only(Sourcebooks.same_sheet_cells(s.sheets, "isolated_copy.jl").cells)
    @test !isolated.disabled
    @test inspect(s, isolated.id).status === :ok
    @test inspect(s, isolated.id).output == 2
    @test s.stats.cells_evaluated == 1

    duplicate_sheet!(s, "partial.jl", "partial_copy.jl")
    partial = Sourcebooks.same_sheet_cells(s.sheets, "partial_copy.jl")
    partial_disabled = Dict(cell.code => cell.disabled for cell in partial.cells)
    @test partial_disabled["c = 3"]
    @test partial_disabled["d = 4"]
    @test partial_disabled["c + 1"]
    @test partial_disabled["total = c + d"]
    @test s.stats.cells_evaluated == 0
end

@testitem "reactivity: duplicate selected solution items next to their sources" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = new_project(mktempdir(); name="DuplicateItems")
    add_cell!(s, "sheet1.jl", "one = 1")
    add_sheet!(s, "models/a.jl")
    add_cell!(s, "models/a.jl", "two = 2")
    add_sheet!(s, "models/b.jl")
    add_cell!(s, "models/b.jl", "three = 3")

    reply = Sourcebooks.session_action!(s, "duplicate_solution_items", Dict(
        "sheets" => ["sheet1.jl", "models/b.jl"],
        "folders" => ["models"],
    ))
    @test reply["duplicated"] == Dict(
        "sheet1.jl" => "sheet1_copy.jl",
        "models/a.jl" => "models_copy/a.jl",
        "models/b.jl" => "models_copy/b.jl",
    )
    @test "sheet1_copy.jl" in s.project.includes
    @test "models_copy/a.jl" in s.project.includes
    @test "models_copy/b.jl" in s.project.includes
    @test "models_copy" in s.project.folders
    @test inspect(s).stats.cells_evaluated == 0
    for name in ("sheet1_copy.jl", "models_copy/a.jl", "models_copy/b.jl")
        copied = Sourcebooks.same_sheet_cells(s.sheets, name)
        @test all(cell -> cell.disabled, copied.cells)
        @test all(cell -> cell.sheet == name, copied.cells)
    end

    again = Sourcebooks.session_action!(s, "duplicate_solution_items", Dict(
        "sheets" => ["models_copy/b.jl"],
    ))
    @test again["duplicated"] == Dict("models_copy/b.jl" => "models_copy/b_copy.jl")
    @test_throws ArgumentError Sourcebooks.session_action!(s, "duplicate_solution_items",
        Dict("folders" => ["missing"]))
end

@testitem "reactivity: add and delete sheets" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    extra_id = UUID("83000000-0000-4000-8000-000000000001")

    add_sheet!(s, "extras.jl")

    @test inspect(s).sheets == [
        "inputs.jl",
        "model/shares.jl",
        "calculations.jl",
        "notes/methodology.jl",
        "reports/summary.jl",
        "extras.jl",
    ]
    @test inspect(s).stats.cells_evaluated == 0

    add_cell!(s, "extras.jl", "extra_value = total + 1"; id=extra_id)

    @test value(s, :extra_value) == 18
    @test inspect(s).stats.cells_evaluated == 1

    delete_sheet!(s, "extras.jl")

    @test inspect(s).sheets == [
        "inputs.jl",
        "model/shares.jl",
        "calculations.jl",
        "notes/methodology.jl",
        "reports/summary.jl",
    ]
    @test !isdefined(s.workspace, :extra_value)
    @test inspect(s).stats.cells_evaluated == 0
end

@testitem "reactivity: add_sheet action creates a blank starter cell" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)

    calculation = Sourcebooks.session_action!(s, "add_sheet", Dict(
        "name" => "notes", "kind" => "calculation"))
    calculation_sheet = Sourcebooks.same_sheet_cells(s.sheets, calculation["sheet"])
    @test length(calculation_sheet.cells) == 1
    calculation_cell = only(calculation_sheet.cells)
    @test string(calculation_cell.id) == calculation["cell_id"]
    @test calculation_cell.code == ""
    @test calculation_cell.layer === :calculation

    summary = Sourcebooks.session_action!(s, "add_sheet", Dict(
        "name" => "report", "kind" => "summary"))
    summary_sheet = Sourcebooks.same_sheet_cells(s.sheets, summary["sheet"])
    @test length(summary_sheet.cells) == 1
    summary_cell = only(summary_sheet.cells)
    @test string(summary_cell.id) == summary["cell_id"]
    @test summary_cell.code == ""
    @test summary_cell.layer === :summary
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
    @test_throws ArgumentError add_cell!(s, "missing.jl", "value = 1")
    @test_throws ArgumentError add_cell!(s, "inputs.jl",
        "value = 1"; id=REACTIVE_INPUT_LEFT_ID)
    @test_throws ArgumentError add_sheet!(s, "inputs.jl")
    @test_throws ArgumentError delete_sheet!(s, "missing.jl")
    @test_throws ArgumentError move_cell!(s, REACTIVE_TOTAL_ID, 1; sheet="missing.jl")
end

@testitem "reactivity: Markdown string interpolation tracks bindings" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    value_id = UUID("87000000-0000-4000-8000-000000000001")
    note_id = UUID("87000000-0000-4000-8000-000000000002")
    qualified_id = UUID("87000000-0000-4000-8000-000000000003")
    root = write_reactivity_project([
        Sourcebooks.SheetFile("main.jl"; cells=[
            Cell("value = 1"; id=value_id, sheet="main.jl"),
            Cell("note = md\"\"\"Value: \$(value)\"\"\""; id=note_id, sheet="main.jl"),
            Cell("qualified = Markdown.md\"\"\"Value: \$(value)\"\"\""; id=qualified_id,
                sheet="main.jl"),
        ]),
    ])

    s = open_project(root)
    @test :value in inspect(s, note_id).references
    @test :value in inspect(s, qualified_id).references
    @test occursin("Value: 1",
        Sourcebooks.cell_state_payload(s, Sourcebooks.get_cell(s, note_id))["output"]["body"])
    @test occursin("Value: 1",
        Sourcebooks.cell_state_payload(s, Sourcebooks.get_cell(s, qualified_id))["output"]["body"])

    update_cell!(s, value_id, "value = 2")

    @test inspect(s).stats.cells_evaluated == 3
    @test occursin("Value: 2",
        Sourcebooks.cell_state_payload(s, Sourcebooks.get_cell(s, note_id))["output"]["body"])
    @test occursin("Value: 2",
        Sourcebooks.cell_state_payload(s, Sourcebooks.get_cell(s, qualified_id))["output"]["body"])
end

@testitem "reactivity: dedicated calculation and summary sheets enforce allowed cell layers" tags=[:reactivity, :fast] setup=[ReactivitySetup] begin
    s = open_project(REACTIVITY_EXAMPLE_ROOT)
    @test inspect(s).sheet_kinds == Dict(
        "inputs.jl" => :calculation,
        "model/shares.jl" => :calculation,
        "calculations.jl" => :calculation,
        "notes/methodology.jl" => :summary,
        "reports/summary.jl" => :summary,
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
    move_cell!(s, summary_id, 1; sheet="reports/summary.jl")
    @test inspect(s, summary_id).sheet == "reports/summary.jl"
    @test value(s, :report_total) == 170

    update_cell!(s, summary_id; sheet="calculations.jl", layer=:calculation)
    @test inspect(s, summary_id).sheet == "calculations.jl"
    @test inspect(s, summary_id).layer === :calculation
    @test value(s, :report_total) == 170
end
