using Test
using UUIDs
using TOML
using Sourcebooks

const SESSION_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")

const INPUT_LEFT_ID = UUID("10000000-0000-4000-8000-000000000001")
const CALC_TOTAL_ID = UUID("20000000-0000-4000-8000-000000000004")
const SUMMARY_HEADLINE_ID = UUID("30000000-0000-4000-8000-000000000002")

"""
    write_temp_project(sheets; imports, name)

Write a throwaway project under a fresh temporary directory and return its root.
"""
function write_temp_project(sheets::Vector{Sourcebooks.SheetFile};
    imports=String[], name="TempProject")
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

@testset "session open" begin
    @testset "open_project runs the example project once" begin
        s = open_project(SESSION_EXAMPLE_ROOT)
        report = inspect(s)

        @test s isa Session
        @test report.status == :ready
        @test all(==(:ok), values(s.statuses))
        @test length(report.cells) == 9
        @test isempty(report.diagnostics)

        @test value(s, :left_sum) == 5
        @test value(s, :right_sum) == 12
        @test value(s, :total) == 17
        @test value(s, :headline) == "Total across branches: 17"

        # The left cell reads data/left.toml through @__DIR__, so this value
        # proves the evaluator uses the sheet path as the source file.
        @test value(s, :left) == [2, 3]
        @test isdefined(s.workspace, :TOML)

        @test report.stats.cells_analyzed == 9
        @test report.stats.cells_evaluated == 9
        @test report.stats.topology_time >= 0
        @test report.stats.evaluation_time >= 0
        @test all(runtime -> runtime >= 0, values(s.runtimes))

        @test occursin("ReactiveProject", sprint(show, s))
    end

    @testset "value reads one cell or one symbol" begin
        s = open_project(SESSION_EXAMPLE_ROOT)

        @test value(s, INPUT_LEFT_ID) == [2, 3]
        @test value(s, SUMMARY_HEADLINE_ID) == "Total across branches: 17"

        cell = inspect(s, CALC_TOTAL_ID)
        @test cell isa CellInspection
        @test cell.sheet == "calculations.jl"
        @test cell.layer === :transform
        @test cell.status === :ok
        @test cell.output == 17
        @test cell.error === nothing
        @test :left_sum in cell.references
        @test :total in cell.definitions

        symbol = inspect(s, :total)
        @test symbol isa SymbolInspection
        @test symbol.cell == CALC_TOTAL_ID
        @test symbol.sheet == "calculations.jl"
        @test symbol.layer === :transform
        @test symbol.status === :ok
        @test symbol.value == 17
        @test symbol.value_type === Int
    end

    @testset "inspect reports tab order and symbol links" begin
        s = open_project(SESSION_EXAMPLE_ROOT)
        report = inspect(s)

        @test report.sheets == ["summary.jl", "inputs.jl", "calculations.jl"]
        @test report.cells[1].sheet == "summary.jl"
        @test report.cells[1].id == SUMMARY_HEADLINE_ID
        @test report.symbols[:total] == CALC_TOTAL_ID
        @test report.symbols[:headline] == SUMMARY_HEADLINE_ID
        @test length(report.symbols) == 9
        @test all(cell -> cell.status === :ok, report.cells)
    end

    @testset "symbols are visible to the function that opened the session" begin
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[Cell("answer = 42"), Cell("empty_value = nothing")])
        root = write_temp_project([sheet])
        function open_and_read(root)
            s = open_project(root)
            @test value(s, :answer) == 42
            @test inspect(s, :answer).value == 42
            @test value(s, :empty_value) === nothing
            @test inspect(s, :empty_value).value_type === Nothing
        end
        open_and_read(root)
    end

    @testset "method cells link to workspace bindings" begin
        broken = Cell("pick(x::Int) = 1")
        conflict = Cell("pick(x::Int) = 2")
        working = Cell("pick(x::Float64) = 3")
        display_method = Cell("Base.show(io::IO, x::LocalValue) = print(io, x.value)")
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[
            broken, conflict, working, Cell("struct LocalValue; value::Int; end"), display_method,
        ])
        s = open_project(write_temp_project([sheet]))

        @test inspect(s, broken.id).status === :error
        @test inspect(s).symbols[:pick] == working.id
        @test inspect(s, :pick).status === :ok
        @test Base.invokelatest(value(s, :pick), 1.0) == 3
        @test !haskey(inspect(s).symbols, Symbol("Base.show"))
        @test isempty(inspect(s, display_method.id).definitions)
    end

    @testset "cells can use module eval and sheet-relative includes" begin
        include_cell = Cell("included = include(\"helper.jl\")")
        eval_cell = Cell("evaluated = eval(:(6 * 7))")
        sheet = Sourcebooks.SheetFile("nested/sheet.jl"; cells=[include_cell, eval_cell])
        root = write_temp_project([sheet])
        write(joinpath(root, "src", "nested", "helper.jl"), "include(\"leaf.jl\")")
        write(joinpath(root, "src", "nested", "leaf.jl"), "17")
        entry = joinpath(root, "src", "TempProject.jl")
        plain = Base.include(Module(:Plain), entry)

        s = open_project(root)

        @test inspect(s).status === :ready
        @test value(s, :included) == Base.invokelatest(getproperty, plain, :included) == 17
        @test value(s, :evaluated) == Base.invokelatest(getproperty, plain, :evaluated) == 42
    end

    @testset "unknown targets raise informative errors" begin
        s = open_project(SESSION_EXAMPLE_ROOT)
        missing_id = UUID("90000000-0000-4000-8000-000000000001")

        @test_throws KeyError inspect(s, missing_id)
        @test_throws KeyError value(s, missing_id)
        @test_throws ArgumentError inspect(s, :not_a_defined_symbol)

        err = try
            value(s, :not_a_defined_symbol)
            error("value returned instead of failing")
        catch caught
            caught
        end
        @test err isa ValueUnavailableError
        @test occursin("not_a_defined_symbol", sprint(showerror, err))
    end

    @testset "a runtime error blocks only its descendants" begin
        broken_id = UUID("70000000-0000-4000-8000-000000000002")
        blocked_id = UUID("70000000-0000-4000-8000-000000000003")
        independent_id = UUID("70000000-0000-4000-8000-000000000004")

        sheet = Sourcebooks.SheetFile("main.jl"; cells=[
            Cell("base_value = 1"; id=UUID("70000000-0000-4000-8000-000000000001"), sheet="main.jl"),
            Cell("broken_value = error(\"boom\")"; id=broken_id, sheet="main.jl"),
            Cell("blocked_value = broken_value + 1"; id=blocked_id, sheet="main.jl"),
            Cell("independent_value = base_value + 1"; id=independent_id, sheet="main.jl"),
        ])
        s = open_project(write_temp_project([sheet]))
        report = inspect(s)

        @test report.status == :partial
        @test s.statuses[broken_id] === :error
        @test s.statuses[blocked_id] === :blocked
        @test s.statuses[independent_id] === :ok
        @test value(s, :independent_value) == 2
        @test value(s, :base_value) == 1

        @test report.stats.cells_evaluated == 3
        diagnosis = inspect(s, broken_id)
        @test diagnosis.status === :error
        @test diagnosis.output === nothing
        @test occursin("boom", sprint(showerror, diagnosis.error))

        @test_throws ValueUnavailableError value(s, :broken_value)
        @test_throws ValueUnavailableError value(s, :blocked_value)
        @test_throws ValueUnavailableError value(s, blocked_id)
        @test inspect(s, :blocked_value).status === :blocked
        @test inspect(s, :blocked_value).value === nothing
    end

    @testset "disabled cells stay out of the run" begin
        hidden_id = UUID("71000000-0000-4000-8000-000000000001")
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[
            Cell("hidden_value = 1"; id=hidden_id, sheet="main.jl", disabled=true),
            Cell("visible_value = 2"; id=UUID("71000000-0000-4000-8000-000000000002"), sheet="main.jl"),
        ])
        s = open_project(write_temp_project([sheet]))

        @test s.statuses[hidden_id] === :disabled
        @test value(s, :visible_value) == 2
        @test inspect(s).stats.cells_evaluated == 1
        @test_throws ValueUnavailableError value(s, :hidden_value)
    end

    @testset "static topology errors survive the open" begin
        summary_id = UUID("72000000-0000-4000-8000-000000000001")
        bad_id = UUID("72000000-0000-4000-8000-000000000002")
        summary_sheet = Sourcebooks.SheetFile("summary.jl"; kind=:summary, cells=[
            Cell("summary_total = 41 + 1"; id=summary_id, sheet="summary.jl", layer=:summary),
        ])
        calc_sheet = Sourcebooks.SheetFile("layers.jl"; cells=[
            Cell("define_total = summary_total"; id=bad_id, sheet="layers.jl", layer=:define),
        ])
        s = open_project(write_temp_project([summary_sheet, calc_sheet]))
        report = inspect(s)

        @test report.status == :partial
        @test s.statuses[summary_id] === :ok
        @test s.statuses[bad_id] === :error
        @test s.diagnostics[bad_id] isa LayerError
        @test inspect(s, bad_id).output === nothing
        @test_throws ValueUnavailableError value(s, :define_total)
    end

    @testset "hand-edited sheet layer mismatches open as partial with SheetLayerError" begin
        bad_id = UUID("72100000-0000-4000-8000-000000000001")
        good_id = UUID("72100000-0000-4000-8000-000000000002")
        sheet = Sourcebooks.SheetFile("summary.jl"; kind=:summary, cells=[
            Cell("bad_calc = 1"; id=bad_id, sheet="summary.jl", layer=:define),
            Cell("good_summary = 2"; id=good_id, sheet="summary.jl", layer=:summary),
        ])
        root = write_temp_project([sheet])
        s = open_project(root)

        @test inspect(s).status === :partial
        @test inspect(s, bad_id).status === :error
        @test inspect(s, bad_id).error isa SheetLayerError
        @test inspect(s, good_id).status === :ok
        @test value(s, :good_summary) == 2
        @test_throws ValueUnavailableError value(s, :bad_calc)

        save_project(s)
        plain = Base.include(Module(:PlainSheetLayer), joinpath(root, "src", "TempProject.jl"))
        @test Base.invokelatest(getproperty, plain, :good_summary) == 2
        @test !isdefined(plain, :bad_calc)
    end

    @testset "a project with no successful cell is invalid" begin
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[
            Cell("only_value = error(\"nope\")"; id=UUID("73000000-0000-4000-8000-000000000001"), sheet="main.jl"),
        ])
        s = open_project(write_temp_project([sheet]))

        @test inspect(s).status == :invalid
    end

    @testset "an import failure blocks runnable cells and reports the cause" begin
        runnable = Cell("imported_value = 1")
        invalid = Cell("invalid_value =")
        disabled = Cell("disabled_value = 1"; disabled=true)
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[runnable, invalid, disabled])
        root = write_temp_project([sheet]; imports=["using ThisPackageDoesNotExist"])
        s = open_project(root)
        report = inspect(s)

        @test report.status == :invalid
        @test occursin("ThisPackageDoesNotExist", sprint(showerror, first(report.diagnostics)))
        @test inspect(s, runnable.id).status === :blocked
        @test inspect(s, invalid.id).status === :error
        @test inspect(s, invalid.id).error isa CellParseError
        @test inspect(s, disabled.id).status === :disabled
        @test report.stats.cells_evaluated == 0
        @test_throws ValueUnavailableError value(s, :imported_value)
    end

    @testset "new_project creates and opens a package" begin
        root = mktempdir()
        s = new_project(root; name="FreshProject", imports=["using TOML"], sheets=["main.jl"])
        report = inspect(s)

        @test isfile(joinpath(root, "Project.toml"))
        @test isfile(joinpath(root, "src", "FreshProject.jl"))
        @test isfile(joinpath(root, "src", "main.jl"))
        @test report.status == :ready
        @test report.sheets == ["main.jl"]
        @test isempty(report.cells)
        @test report.stats.cells_analyzed == 0
        @test isdefined(s.workspace, :TOML)

        project_toml = TOML.parsefile(joinpath(root, "Project.toml"))
        @test project_toml["name"] == "FreshProject"
        @test get(project_toml, "deps", Dict())["TOML"] == string(Base.PkgId(TOML).uuid)
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$root -e 'using FreshProject'`
        load_path = Sys.iswindows() ? "@;@stdlib" : "@:@stdlib"
        @test success(addenv(cmd, "JULIA_LOAD_PATH" => load_path))
    end

    @testset "new_project accepts ready-made sheets" begin
        root = mktempdir()
        result = Cell("result_value = base_value + offset")
        base = Cell("base_value = 41")
        notes = Sourcebooks.SheetFile("notes.jl"; cells=[result, base])
        inputs = Sourcebooks.SheetFile("inputs.jl"; cells=[Cell("offset = 1")])
        s = new_project(root; name="SheetProject", sheets=[notes, inputs])

        @test isfile(joinpath(root, "src", "notes.jl"))
        @test value(s, :result_value) == 42
        @test inspect(s).sheets == ["notes.jl", "inputs.jl"]
        @test [cell.id for cell in inspect(s).cells][1:2] == [result.id, base.id]
        entry = joinpath(root, "src", "SheetProject.jl")
        @test Sourcebooks.read_project_file(entry).includes == ["inputs.jl", "notes.jl"]
        saved = Sourcebooks.read_sheet_file(joinpath(root, "src", "notes.jl"))
        @test [cell.id for cell in saved.cells] == [base.id, result.id]
        plain = Base.include(Module(:Plain), entry)
        @test Base.invokelatest(getproperty, plain, :result_value) == 42
    end

    @testset "new_project comments out cells that cannot run" begin
        root = mktempdir()
        invalid = Cell("invalid_value =")
        summary = Cell("summary_value = 7"; layer=:summary)
        forbidden = Cell("forbidden_value = summary_value"; layer=:define)
        blocked = Cell("blocked_value = forbidden_value")
        calc_sheet = Sourcebooks.SheetFile("main.jl"; cells=[invalid, forbidden, blocked])
        summary_sheet = Sourcebooks.SheetFile("summary.jl"; kind=:summary, cells=[summary])
        s = new_project(root; name="PartialProject", sheets=[calc_sheet, summary_sheet])

        @test inspect(s, invalid.id).status === :error
        @test inspect(s, forbidden.id).status === :error
        @test inspect(s, blocked.id).status === :blocked
        entry = joinpath(root, "src", "PartialProject.jl")
        plain = Base.include(Module(:Plain), entry)
        @test Base.invokelatest(getproperty, plain, :summary_value) == value(s, :summary_value)
        @test !isdefined(plain, :blocked_value)
    end

    @testset "new_project validates its arguments" begin
        root = mktempdir()

        @test_throws ArgumentError new_project(root; name="not an identifier")
        @test_throws ArgumentError new_project(root; name="end")
        @test_throws ArgumentError new_project(root; name="true")
        @test_throws ArgumentError new_project(root; name="module")
        @test_throws ArgumentError new_project(root; name="public")
        @test_throws ArgumentError new_project(root; name="+")
        @test_throws ArgumentError new_project(root; name="GoodName", sheets=["a.jl", "a.jl"])
        @test_throws ArgumentError new_project(root; name="GoodName", sheets=["GoodName"])
        @test_throws ArgumentError new_project(root; name="GoodName", sheets=["nested/../a"])
        @test_throws ArgumentError new_project(root; name="GoodName", sheets=["a.jl", "a.jl/b.jl"])
        @test_throws ArgumentError new_project(root; name="GoodName", sheets=[:main])
        @test_throws ArgumentError new_project(root; name="GoodName", imports=[1])
        @test_throws ArgumentError new_project(root; name="GoodName", imports=["x = 1"])
        @test isempty(readdir(root))

        new_project(root; name="OnceOnly")
        @test_throws ArgumentError new_project(root; name="OnceOnly")
    end

    @testset "normalize_module_name builds a module name" begin
        @test Sourcebooks.normalize_module_name("my workbook") == "MyWorkbook"
        @test Sourcebooks.normalize_module_name("  my   workbook  ") == "MyWorkbook"
        @test Sourcebooks.normalize_module_name("myWorkbook") == "MyWorkbook"
        @test Sourcebooks.normalize_module_name("my-workbook.v2") == "MyWorkbookV2"
        @test Sourcebooks.normalize_module_name("my_project") == "My_project"
        @test Sourcebooks.normalize_module_name("end of year") == "EndOfYear"
        @test Sourcebooks.normalize_module_name("End") == "End"

        @test_throws ArgumentError Sourcebooks.normalize_module_name("")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("   ")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("...")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("2024 budget")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("end")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("  end  ")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("true")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("false")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("module")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("function")
        @test_throws ArgumentError Sourcebooks.normalize_module_name("public")
    end

    @testset "new_project preserves unterminated block comments" begin
        root = mktempdir()
        invalid = Cell("#= unfinished comment")
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[invalid])

        new_project(root; name="InvalidComment", sheets=[sheet])
        reopened = open_project(root)
        @test inspect(reopened, invalid.id).code == invalid.code
        @test inspect(reopened, invalid.id).error isa CellParseError
    end

    @testset "new_project preserves existing files" begin
        root = mktempdir()
        src = mkpath(joinpath(root, "src"))
        sheet = joinpath(src, "main.jl")
        write(sheet, "Keep this sheet")

        @test_throws ArgumentError new_project(root; name="NewName")
        @test read(sheet, String) == "Keep this sheet"
        @test !ispath(joinpath(src, "NewName.jl"))
        @test !ispath(joinpath(root, "Project.toml"))

        metadata = joinpath(root, "Project.toml")
        write(metadata, "name = \"OldName\"\n")
        @test_throws ArgumentError new_project(root; name="AnotherName", sheets=["other.jl"])
        @test read(metadata, String) == "name = \"OldName\"\n"
        @test !ispath(joinpath(src, "AnotherName.jl"))

        original = "name = \"OldName\"\nuuid = \"$(uuid4())\"\nversion = \"1.2.3\"\n"
        write(metadata, original)
        s = new_project(root; name="OldName", sheets=["other.jl"])
        @test inspect(s).status === :ready
        @test read(metadata, String) == original
    end

    @testset "session cell UUIDs are unique across sheets" begin
        first_cell = Cell("first_value = 1")
        second_cell = Cell("second_value = 2"; id=first_cell.id)
        sheets = [
            Sourcebooks.SheetFile("one.jl"; cells=[first_cell]),
            Sourcebooks.SheetFile("two.jl"; cells=[second_cell]),
        ]
        @test_throws ArgumentError open_project(write_temp_project(sheets))

        root = mktempdir()
        @test_throws ArgumentError new_project(root; name="DuplicateCells", sheets=sheets)
        @test isempty(readdir(root))
    end
end
