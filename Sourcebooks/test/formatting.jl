# Test items for the formatting area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=formatting julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet FormattingSetup begin
    using UUIDs
    using TOML
    using Sourcebooks

    function write_formatting_project(cells::Vector{Cell}; name="FormatTemp")
        root = mktempdir()
        sheet = Sourcebooks.SheetFile("sheet1.jl"; cells=cells)
        project = Sourcebooks.ProjectFile(name;
            includes=["sheet1.jl"],
            sheet_order=["sheet1.jl"],
        )
        Sourcebooks.write_project_files(Sourcebooks.ProjectSource(root, project, [sheet]))
        write(joinpath(root, "Project.toml"), sprint(io -> TOML.print(io, Dict(
            "name" => name,
            "uuid" => string(uuid4()),
            "version" => "0.1.0",
        ))))
        return root
    end
end

@testitem "formatting: an eligible cell rewrites source and keeps metadata" tags=[:formatting, :fast] setup=[FormattingSetup] begin
    id = UUID("90000000-0000-4000-8000-000000000001")
    cell = Cell("weight=1+2";
        id=id,
        sheet="sheet1.jl",
        metadata=Dict("title" => "Input", "width" => "half", "effect" => "volatile"),
    )
    root = write_formatting_project([cell])
    s = open_project(root)
    @test Sourcebooks.format_cell_code("weight=1+2") == "weight = 1 + 2"
    @test Sourcebooks.same_code_semantics(
        "function double(x)\nx * 2\nend",
        "function double(x)\n    return x * 2\nend",
    )

    result = Sourcebooks.format_cell!(s, id)
    @test result == (code="weight = 1 + 2", changed=true)
    formatted = Sourcebooks.get_cell(s, id)
    @test formatted.code == "weight = 1 + 2"
    @test formatted.layer === :calculation
    @test formatted.metadata == Dict("title" => "Input", "width" => "half", "effect" => "volatile")
    @test inspect(s).stats.cells_evaluated == 0
    @test value(s, :weight) == 3

    save_project(s)
    @test occursin("weight = 1 + 2", read(joinpath(root, "src", "sheet1.jl"), String))
    reopened = open_project(root)
    @test Sourcebooks.get_cell(reopened, id).metadata == formatted.metadata
    @test value(reopened, :weight) == 3
end

@testitem "formatting: a syntax error is refused with its diagnostic" tags=[:formatting, :fast] setup=[FormattingSetup] begin
    id = UUID("91000000-0000-4000-8000-000000000001")
    root = write_formatting_project([
        Cell("weight = 1"; id=id, sheet="sheet1.jl", metadata=Dict("title" => "Keep")),
    ])
    s = open_project(root)
    before_evaluated = inspect(s).stats.cells_evaluated

    err = try
        Sourcebooks.format_cell!(s, id; code="weight = (1 + 2")
        nothing
    catch failure
        failure
    end
    @test err isa Sourcebooks.CellFormatError
    @test occursin("syntax error", err.message)
    @test !isempty(err.diagnostics)
    @test err.diagnostics[1]["severity"] == "error"
    @test Sourcebooks.get_cell(s, id).code == "weight = 1"
    @test Sourcebooks.get_cell(s, id).metadata["title"] == "Keep"
    @test inspect(s).stats.cells_evaluated == before_evaluated
end

@testitem "formatting: formatting does not rerun dependents for unchanged semantics" tags=[:formatting, :fast] setup=[FormattingSetup] begin
    input_id = UUID("92000000-0000-4000-8000-000000000001")
    dependent_id = UUID("92000000-0000-4000-8000-000000000002")
    root = write_formatting_project([
        Cell("base_value=1"; id=input_id, sheet="sheet1.jl"),
        Cell("dependent_value=base_value+1"; id=dependent_id, sheet="sheet1.jl"),
    ])
    s = open_project(root)
    before_runs = copy(s.output_runs)
    before_runtime = s.runtimes[dependent_id]

    result = Sourcebooks.format_cell!(s, input_id)
    @test result.code == "base_value = 1"
    @test Sourcebooks.get_cell(s, input_id).code == "base_value = 1"
    @test inspect(s).stats.cells_evaluated == 0
    @test s.output_runs == before_runs
    @test s.runtimes[dependent_id] == before_runtime
    @test value(s, :dependent_value) == 2
end

@testitem "formatting: format on save is opt-in and skips invalid cells" tags=[:formatting, :fast] setup=[FormattingSetup] begin
    id = UUID("93000000-0000-4000-8000-000000000001")
    root = write_formatting_project([Cell("weight = 1"; id=id, sheet="sheet1.jl")])
    s = open_project(root)

    Sourcebooks.session_action!(s, "update_cell", Dict(
        "cell_id" => string(id),
        "code" => "value=2+3",
        "force_run" => true,
    ))
    @test Sourcebooks.get_cell(s, id).code == "value=2+3"

    Sourcebooks.session_action!(s, "update_cell", Dict(
        "cell_id" => string(id),
        "code" => "value=2+3",
        "force_run" => true,
        "format" => true,
    ))
    @test Sourcebooks.get_cell(s, id).code == "value = 2 + 3"
    @test value(s, :value) == 5

    Sourcebooks.session_action!(s, "update_cell", Dict(
        "cell_id" => string(id),
        "code" => "value = (2 + 3",
        "format" => true,
    ))
    @test Sourcebooks.get_cell(s, id).code == "value = (2 + 3"
    @test inspect(s, id).status === :error
    @test inspect(s, id).error isa Sourcebooks.CellParseError

    Sourcebooks.session_action!(s, "run_multiple_cells", Dict(
        "updates" => [Dict("cell_id" => string(id), "code" => "total=6+7")],
        "format" => true,
    ))
    @test Sourcebooks.get_cell(s, id).code == "total = 6 + 7"
    @test value(s, :total) == 13
end
