# Test items for the session_open area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=session_open julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet SessionOpenSetup begin
    using UUIDs
    using TOML
    using Sourcebooks

    const SESSION_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")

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

end

@testitem "session_open: open_project runs the example project once" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: value reads one cell or one symbol" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    s = open_project(SESSION_EXAMPLE_ROOT)

    @test value(s, INPUT_LEFT_ID) == [2, 3]
    @test value(s, SUMMARY_HEADLINE_ID) == "Total across branches: 17"

    cell = inspect(s, CALC_TOTAL_ID)
    @test cell isa CellInspection
    @test cell.sheet == "calculations.jl"
    @test cell.layer === :calculation
    @test cell.status === :ok
    @test cell.output == 17
    @test cell.error === nothing
    @test :left_sum in cell.references
    @test :total in cell.definitions

    symbol = inspect(s, :total)
    @test symbol isa SymbolInspection
    @test symbol.cell == CALC_TOTAL_ID
    @test symbol.sheet == "calculations.jl"
    @test symbol.layer === :calculation
    @test symbol.status === :ok
    @test symbol.value == 17
    @test symbol.value_type === Int
end

@testitem "session_open: inspection reports the declared cell effect" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    volatile_cell = Cell("seed = 1"; metadata=Dict("effect" => "volatile"))
    plain_cell = Cell("value = 2")
    sheet = Sourcebooks.SheetFile("main.jl"; cells=[volatile_cell, plain_cell])
    s = open_project(write_temp_project([sheet]))

    @test inspect(s, volatile_cell.id).effect === VOLATILE
    @test inspect(s, plain_cell.id).effect === PURE
    @test inspect(s).cells[1].effect === VOLATILE
end

@testitem "session_open: inspect reports tab order and symbol links" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: symbols are visible to the function that opened the session" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: method cells link to workspace bindings" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: cells can use module eval and sheet-relative includes" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: unknown targets raise informative errors" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: a runtime error blocks only its descendants" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: disabled cells stay out of the run" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: static topology errors survive the open" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    summary_id = UUID("72000000-0000-4000-8000-000000000001")
    bad_id = UUID("72000000-0000-4000-8000-000000000002")
    summary_sheet = Sourcebooks.SheetFile("summary.jl"; kind=:summary, cells=[
        Cell("summary_total = 41 + 1"; id=summary_id, sheet="summary.jl", layer=:summary),
    ])
    calc_sheet = Sourcebooks.SheetFile("layers.jl"; cells=[
        Cell("calc_total = summary_total"; id=bad_id, sheet="layers.jl"),
    ])
    s = open_project(write_temp_project([summary_sheet, calc_sheet]))
    report = inspect(s)

    @test report.status == :partial
    @test s.statuses[summary_id] === :ok
    @test s.statuses[bad_id] === :error
    @test s.diagnostics[bad_id] isa LayerError
    @test inspect(s, bad_id).output === nothing
    @test_throws ValueUnavailableError value(s, :calc_total)
end

@testitem "session_open: hand-edited sheet layer mismatches open as partial with SheetLayerError" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    bad_id = UUID("72100000-0000-4000-8000-000000000001")
    good_id = UUID("72100000-0000-4000-8000-000000000002")
    sheet = Sourcebooks.SheetFile("summary.jl"; kind=:summary, cells=[
        Cell("bad_calc = 1"; id=bad_id, sheet="summary.jl"),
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

@testitem "session_open: a project with no successful cell is invalid" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    sheet = Sourcebooks.SheetFile("main.jl"; cells=[
        Cell("only_value = error(\"nope\")"; id=UUID("73000000-0000-4000-8000-000000000001"), sheet="main.jl"),
    ])
    s = open_project(write_temp_project([sheet]))

    @test inspect(s).status == :invalid
end

@testitem "session_open: an import failure blocks runnable cells and reports the cause" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: new_project creates one calculation sheet" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    root = mktempdir()
    s = new_project(root; name="FreshProject", imports=["using TOML"])
    report = inspect(s)

    @test isfile(joinpath(root, "Project.toml"))
    @test isfile(joinpath(root, "src", "FreshProject.jl"))
    @test isfile(joinpath(root, "src", "sheet1.jl"))
    @test isfile(joinpath(root, ".gitignore"))
    ignore_lines = [
        strip(line) for line in eachline(joinpath(root, ".gitignore"))
        if !startswith(strip(line), "#")
    ]
    @test ".sourcebooks.user/" in ignore_lines
    @test "LocalPreferences.toml" in ignore_lines
    @test !("Manifest.toml" in ignore_lines)
    @test !("Manifest*.toml" in ignore_lines)
    @test !isfile(joinpath(root, "src", "main.jl"))
    @test report.status == :ready
    @test report.sheets == ["sheet1.jl"]
    @test isempty(report.cells)
    @test report.stats.cells_analyzed == 0
    @test isdefined(s.workspace, :TOML)
    @test s.project.imports == ["using TOML"]
    @test Sourcebooks.read_sheet_file(joinpath(root, "src", "sheet1.jl")).kind === :calculation

    add_cell!(s, "sheet1.jl", "total = 1")
    @test only(s.sheets[1].cells).layer === :calculation
    @test value(s, :total) == 1

    project_toml = TOML.parsefile(joinpath(root, "Project.toml"))
    @test project_toml["name"] == "FreshProject"
    @test get(project_toml, "deps", Dict())["TOML"] == string(Base.PkgId(TOML).uuid)
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$root -e 'using FreshProject'`
    load_path = Sys.iswindows() ? "@;@stdlib" : "@:@stdlib"
    @test success(addenv(cmd, "JULIA_LOAD_PATH" => load_path))
end

@testitem "session_open: new_project never changes an existing .gitignore" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    root = mktempdir()
    gitignore = joinpath(root, ".gitignore")
    custom = "# Keep this file exactly.\nbuild/\n"
    write(gitignore, custom)

    s = new_project(root; name="CustomIgnore")
    @test read(gitignore, String) == custom

    add_cell!(s, "sheet1.jl", "value = 1")
    save_project(s)
    @test read(gitignore, String) == custom

    # A repeated create still refuses to overwrite project files, and the
    # ignore file stays untouched by that failure.
    @test_throws ArgumentError new_project(root; name="CustomIgnore")
    @test read(gitignore, String) == custom
end

@testitem "session_open: new workbooks can use Markdown literals" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    mktempdir() do root
        s = new_project(root; name="WorkbookNotes")
        @test isempty(s.project.imports)
        metadata = TOML.parsefile(joinpath(root, "Project.toml"))
        @test get(metadata, "deps", Dict()) == Dict("Markdown" => string(Base.identify_package("Markdown").uuid))

        note = Cell("note = md\"**Ready to go**\"")
        add_cell!(s, "sheet1.jl", note)
        @test inspect(s, note.id).status === :ok
        @test value(s, :note) isa Sourcebooks.Markdown.MD
        save_project(s)
        entry = read(joinpath(root, "src", "WorkbookNotes.jl"), String)
        @test occursin("using Markdown", entry)
        @test isempty(Sourcebooks.read_project_file(
            joinpath(root, "src", "WorkbookNotes.jl")).imports)
        @test inspect(open_project(root), note.id).status === :ok

        script = "using WorkbookNotes; @assert WorkbookNotes.note isa WorkbookNotes.Markdown.MD"
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$root -e $script`
        load_path = Sys.iswindows() ? "@;@stdlib" : "@:@stdlib"
        @test success(addenv(cmd, "JULIA_LOAD_PATH" => load_path))
    end
end

@testitem "session_open: existing projects gain Markdown without an import" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    note = Cell("note = md\"**Existing project**\"")
    sheet = Sourcebooks.SheetFile("main.jl"; cells=[note])
    root = write_temp_project([sheet])
    entry = joinpath(root, "src", "TempProject.jl")
    legacy = replace(read(entry, String), "using Markdown\n\n" => "")
    write(entry, legacy)
    @test !occursin("using Markdown", read(entry, String))

    s = open_project(root)
    @test inspect(s, note.id).status === :ok
    @test value(s, :note) isa Sourcebooks.Markdown.MD

    save_project(s)
    @test occursin("using Markdown", read(entry, String))
    @test isempty(Sourcebooks.read_project_file(entry).imports)
    metadata = TOML.parsefile(joinpath(root, "Project.toml"))
    @test get(metadata, "deps", Dict())["Markdown"] ==
          string(Base.identify_package("Markdown").uuid)
    @test inspect(open_project(root), note.id).status === :ok

    script = "using TempProject; @assert TempProject.note isa TempProject.Markdown.MD"
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$root -e $script`
    load_path = Sys.iswindows() ? "@;@stdlib" : "@:@stdlib"
    @test success(addenv(cmd, "JULIA_LOAD_PATH" => load_path))
end

@testitem "session_open: editing imports keeps Markdown available" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    mktempdir() do root
        s = new_project(root; name="ImportEdits", imports=["using TOML"])
        note = Cell("note = md\"**Still available**\"")
        add_cell!(s, "sheet1.jl", note)
        @test inspect(s, note.id).status === :ok

        set_imports!(s, ["using Dates"])
        @test s.project.imports == ["using Dates"]
        @test inspect(s, note.id).status === :ok
        @test value(s, :note) isa Sourcebooks.Markdown.MD

        set_imports!(s, String[])
        @test isempty(s.project.imports)
        @test inspect(s, note.id).status === :ok
        @test value(s, :note) isa Sourcebooks.Markdown.MD

        save_project(s)
        reopened = open_project(root)
        @test isempty(reopened.project.imports)
        @test inspect(reopened, note.id).status === :ok
        @test value(reopened, :note) isa Sourcebooks.Markdown.MD
    end
end

@testitem "session_open: a workbook named Markdown can use Markdown literals" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    mktempdir() do root
        s = new_project(root; name="Markdown")
        @test isempty(s.project.imports)
        @test !haskey(TOML.parsefile(joinpath(root, "Project.toml")), "deps")

        note = Cell("note = md\"**Named module**\"")
        add_cell!(s, "sheet1.jl", note)
        @test inspect(s, note.id).status === :ok
        @test value(s, :note) isa Sourcebooks.Markdown.MD

        save_project(s)
        entry = joinpath(root, "src", "Markdown.jl")
        @test Sourcebooks.read_project_file(entry).imports == String[]
        reopened = open_project(root)
        @test inspect(reopened, note.id).status === :ok
        @test value(reopened, :note) isa Sourcebooks.Markdown.MD

        script = "using Markdown; @assert nameof(typeof(Markdown.note)) == :MD"
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$root -e $script`
        load_path = Sys.iswindows() ? "@;@stdlib" : "@:@stdlib"
        @test success(addenv(cmd, "JULIA_LOAD_PATH" => load_path))
    end
end

@testitem "session_open: saving comments out cells that cannot run" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    root = mktempdir()
    s = new_project(root; name="PartialProject")
    add_sheet!(s, "summary.jl"; kind=:summary)
    invalid = Cell("invalid_value =")
    summary = Cell("summary_value = 7"; layer=:summary)
    forbidden = Cell("forbidden_value = summary_value")
    blocked = Cell("blocked_value = forbidden_value")
    add_cell!(s, "sheet1.jl", invalid)
    add_cell!(s, "summary.jl", summary)
    add_cell!(s, "sheet1.jl", forbidden)
    add_cell!(s, "sheet1.jl", blocked)

    @test inspect(s, invalid.id).status === :error
    @test inspect(s, forbidden.id).status === :error
    @test inspect(s, blocked.id).status === :blocked
    save_project(s)
    entry = joinpath(root, "src", "PartialProject.jl")
    plain = Base.include(Module(:Plain), entry)
    @test Base.invokelatest(getproperty, plain, :summary_value) == value(s, :summary_value)
    @test !isdefined(plain, :invalid_value)
    @test !isdefined(plain, :forbidden_value)
    @test !isdefined(plain, :blocked_value)
end

@testitem "session_open: new_project validates its arguments" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    root = mktempdir()

    @test_throws ArgumentError new_project(root; name="not an identifier")
    @test_throws ArgumentError new_project(root; name="end")
    @test_throws ArgumentError new_project(root; name="true")
    @test_throws ArgumentError new_project(root; name="module")
    @test_throws ArgumentError new_project(root; name="public")
    @test_throws ArgumentError new_project(root; name="+")
    @test_throws MethodError new_project(root; name="GoodName", sheets=["a.jl"])
    @test_throws ArgumentError new_project(root; name="GoodName", imports=[1])
    @test_throws ArgumentError new_project(root; name="GoodName", imports=["x = 1"])
    @test isempty(readdir(root))

    new_project(root; name="OnceOnly")
    @test_throws ArgumentError new_project(root; name="OnceOnly")
end

@testitem "session_open: normalize_module_name builds a module name" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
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

@testitem "session_open: saving preserves unterminated block comments" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    root = mktempdir()
    invalid = Cell("#= unfinished comment")

    s = new_project(root; name="InvalidComment")
    add_cell!(s, "sheet1.jl", invalid)
    save_project(s)
    reopened = open_project(root)
    @test inspect(reopened, invalid.id).code == invalid.code
    @test inspect(reopened, invalid.id).error isa CellParseError
end

@testitem "session_open: new_project preserves existing files" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    root = mktempdir()
    src = mkpath(joinpath(root, "src"))
    sheet = joinpath(src, "sheet1.jl")
    write(sheet, "Keep this sheet")

    @test_throws ArgumentError new_project(root; name="NewName")
    @test read(sheet, String) == "Keep this sheet"
    @test !ispath(joinpath(src, "NewName.jl"))
    @test !ispath(joinpath(root, "Project.toml"))

    rm(sheet)
    metadata = joinpath(root, "Project.toml")
    write(metadata, "name = \"OldName\"\n")
    @test_throws ArgumentError new_project(root; name="AnotherName")
    @test read(metadata, String) == "name = \"OldName\"\n"
    @test !ispath(joinpath(src, "AnotherName.jl"))
    @test !ispath(sheet)

    original = "name = \"OldName\"\nuuid = \"$(uuid4())\"\nversion = \"1.2.3\"\n"
    write(metadata, original)
    s = new_project(root; name="OldName")
    @test inspect(s).status === :ready
    @test isempty(s.project.imports)
    updated = read(metadata, String)
    @test startswith(updated, original)
    parsed = TOML.parsefile(metadata)
    @test parsed["name"] == "OldName"
    @test parsed["version"] == "1.2.3"
    @test parsed["deps"]["Markdown"] == string(Base.identify_package("Markdown").uuid)
end

@testitem "session_open: session cell UUIDs are unique across sheets" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    first_cell = Cell("first_value = 1")
    second_cell = Cell("second_value = 2"; id=first_cell.id)
    sheets = [
        Sourcebooks.SheetFile("one.jl"; cells=[first_cell]),
        Sourcebooks.SheetFile("two.jl"; cells=[second_cell]),
    ]
    @test_throws ArgumentError open_project(write_temp_project(sheets))
end

@testitem "session_open: a multi-statement cell reports one diagnostic and saves commented" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    root = mktempdir()
    s = new_project(root; name="OneExpression")
    bad = Cell("bad_a = 1\nbad_b = 2")
    dependent = Cell("bad_sum = bad_a + bad_b")
    add_cell!(s, "sheet1.jl", bad)
    add_cell!(s, "sheet1.jl", dependent)

    @test inspect(s, bad.id).status === :error
    @test inspect(s, bad.id).error isa MultipleExpressionsError
    @test inspect(s, dependent.id).status === :blocked
    @test_throws ValueUnavailableError value(s, :bad_a)

    save_project(s)
    entry = joinpath(root, "src", "OneExpression.jl")
    plain = Base.include(Module(:PlainOneExpression), entry)
    @test !isdefined(plain, :bad_a)
    @test !isdefined(plain, :bad_b)
    @test !isdefined(plain, :bad_sum)

    reopened = open_project(root)
    @test inspect(reopened, bad.id).status === :error
    @test inspect(reopened, bad.id).error isa MultipleExpressionsError
    @test inspect(reopened, bad.id).code == "bad_a = 1\nbad_b = 2"
end
