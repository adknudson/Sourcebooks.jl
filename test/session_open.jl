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
        present_id = UUID("72000000-0000-4000-8000-000000000001")
        bad_id = UUID("72000000-0000-4000-8000-000000000002")
        sheet = Sourcebooks.SheetFile("layers.jl"; cells=[
            Cell("present_total = 41 + 1"; id=present_id, sheet="layers.jl", layer=:present),
            Cell("define_total = present_total"; id=bad_id, sheet="layers.jl", layer=:define),
        ])
        s = open_project(write_temp_project([sheet]))
        report = inspect(s)

        @test report.status == :partial
        @test s.statuses[present_id] === :ok
        @test s.statuses[bad_id] === :error
        @test s.diagnostics[bad_id] isa LayerError
        @test inspect(s, bad_id).output === nothing
        @test_throws ValueUnavailableError value(s, :define_total)
    end

    @testset "a project with no successful cell is invalid" begin
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[
            Cell("only_value = error(\"nope\")"; id=UUID("73000000-0000-4000-8000-000000000001"), sheet="main.jl"),
        ])
        s = open_project(write_temp_project([sheet]))

        @test inspect(s).status == :invalid
    end

    @testset "an import failure blocks every cell" begin
        sheet = Sourcebooks.SheetFile("main.jl"; cells=[
            Cell("imported_value = 1"; id=UUID("74000000-0000-4000-8000-000000000001"), sheet="main.jl"),
        ])
        root = write_temp_project([sheet]; imports=["using ThisPackageDoesNotExist"])
        s = open_project(root)
        report = inspect(s)

        @test report.status == :invalid
        @test s.import_error !== nothing
        @test s.statuses[UUID("74000000-0000-4000-8000-000000000001")] === :blocked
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
    end

    @testset "new_project accepts ready-made sheets" begin
        root = mktempdir()
        sheet = Sourcebooks.SheetFile("notes.jl"; cells=[
            Cell("start_value = 41 + 1"; id=UUID("75000000-0000-4000-8000-000000000001"), sheet="notes.jl"),
        ])
        s = new_project(root; name="SheetProject", sheets=[sheet])

        @test isfile(joinpath(root, "src", "notes.jl"))
        @test value(s, :start_value) == 42
        @test inspect(s).sheets == ["notes.jl"]
    end

    @testset "new_project validates its arguments" begin
        root = mktempdir()

        @test_throws ArgumentError new_project(root; name="not an identifier")
        @test_throws ArgumentError new_project(root; name="GoodName", sheets=["a.jl", "a.jl"])
        @test_throws ArgumentError new_project(root; name="GoodName", sheets=[:main])
        @test_throws ArgumentError new_project(root; name="GoodName", imports=[1])

        new_project(root; name="OnceOnly")
        @test_throws ArgumentError new_project(root; name="OnceOnly")
    end
end
