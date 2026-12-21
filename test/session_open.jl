# Test items for the session_open area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=session_open julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'

@testsnippet SessionOpenSetup begin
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
    @test length(report.cells) == 15
    @test isempty(report.diagnostics)

    @test value(s, :left_sum) == 5
    @test value(s, :right_sum) == 12
    @test value(s, :total) == 17
    @test value(s, :headline) == "Total across branches: 17"
    @test value(s, :report) isa Sourcebooks.Markdown.MD

    # The left cell reads data/left.toml through @__DIR__, so this value
    # proves the evaluator uses the sheet path as the source file.
    @test value(s, :left) == [2, 3]
    @test isdefined(s.workspace, :TOML)

    @test report.stats.cells_analyzed == 15
    @test report.stats.cells_evaluated == 15
    @test report.stats.topology_time >= 0
    @test report.stats.evaluation_time >= 0
    @test all(runtime -> runtime >= 0, values(s.runtimes))

    @test occursin("ReactiveProject", sprint(show, s))
end

@testitem "session_open: example project shows visual editors, markdown, and docstrings" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    s = open_project(SESSION_EXAMPLE_ROOT)
    entries = Dict(entry.name => entry for entry in catalog(s))

    for name in (:right, :branch_adjustments, :branch_weights)
        check = Sourcebooks.visual_edit_check(s, entries[name])
        @test entries[name].visual_editor !== nothing
        @test check.editable
        @test check.reason === nothing
    end

    for name in (:weighted_sum, :branch_share)
        output = Sourcebooks.cell_state_payload(s,
            Sourcebooks.get_cell(s, entries[name].cell))["output"]
        @test output["mime"] == "text/html"
        @test output["docstring"] === true
    end

    notes = Sourcebooks.same_sheet_cells(s.sheets, "notes/methodology.jl")
    notes_output = Sourcebooks.cell_state_payload(s, first(notes.cells))["output"]
    @test occursin("class=\"tex\"", notes_output["body"])

    report_output(cell) = Sourcebooks.cell_state_payload(s,
        Sourcebooks.get_cell(s, cell.cell))["output"]["body"]
    @test occursin("<table>", report_output(entries[:report]))
    @test occursin("17", report_output(entries[:report]))

    Sourcebooks.set_visual_value!(s, :branch_weights, [["2", "1"]])
    @test value(s, :total) == 22
    @test occursin("22", report_output(entries[:report]))

    Sourcebooks.set_visual_value!(s, :branch_adjustments, [["left", "3"], ["right", "0"]])
    @test value(s, :left_sum) == 8
    @test value(s, :total) == 28

    Sourcebooks.set_visual_value!(s, :right, ["6", "8"])
    @test value(s, :right_sum) == 14
    @test value(s, :total) == 30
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

@testitem "session_open: docstring cells render as documentation cards" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    id = UUID("74000000-0000-4000-8000-000000000001")
    code = "\"\"\"\n    my_function(x)\n\nmy function does 3 times x\n\"\"\"\nmy_function(x) = 3x"
    cell = Cell(code; id=id, sheet="main.jl")
    s = open_project(write_temp_project([Sourcebooks.SheetFile("main.jl"; cells=[cell])]))

    output = Sourcebooks.cell_state_payload(s, cell)["output"]
    @test output["mime"] == "text/html"
    @test output["docstring"] === true
    @test occursin("sb-docs-binding-title\">my_function<", output["body"])
    @test occursin("my_function&#40;x&#41;", output["body"])
    @test occursin("my function does 3 times x", output["body"])

    update_cell!(s, id, "\"\"\"\nupdated docs\n\"\"\"\nmy_function(x) = 3x"; force_run=true)
    updated = Sourcebooks.cell_state_payload(s, Sourcebooks.get_cell(s, id))["output"]
    @test occursin("updated docs", updated["body"])
    @test !occursin("my function does 3 times x", updated["body"])
    @test isempty(s.logs[id])
end

@testitem "session_open: function cells show a method summary when undocumented" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    id = UUID("75000000-0000-4000-8000-000000000001")
    cell = Cell("my_function(x) = 3x"; id=id, sheet="main.jl")
    s = open_project(write_temp_project([Sourcebooks.SheetFile("main.jl"; cells=[cell])]))

    output = Sourcebooks.cell_state_payload(s, cell)["output"]
    @test output["mime"] == "text/html"
    @test output["function_output"] === true
    @test occursin("my_function (generic function with 1 method)", output["body"])
    @test occursin("<li><code>my_function(x)</code></li>", output["body"])

    alias_cell = Cell("alias_function = my_function"; sheet="main.jl")
    s_alias = open_project(write_temp_project([
        Sourcebooks.SheetFile("main.jl"; cells=[Cell("my_function(x) = 3x"; sheet="main.jl"), alias_cell]),
    ]))
    alias_output = Sourcebooks.cell_state_payload(s_alias, alias_cell)["output"]
    @test alias_output["mime"] == "text/plain"
    @test get(alias_output, "function_output", false) === false

    documented_id = UUID("75000000-0000-4000-8000-000000000002")
    documented = Cell(
        "\"\"\"\n    documented(x)\n\nDocumented function.\n\"\"\"\ndocumented(x) = 4x";
        id=documented_id, sheet="main.jl",
    )
    s2 = open_project(write_temp_project([
        Sourcebooks.SheetFile("main.jl"; cells=[documented]),
    ]))
    output2 = Sourcebooks.cell_state_payload(s2, documented)["output"]
    @test output2["docstring"] === true
    @test get(output2, "function_output", false) === false

    value_cell = Cell(
        "\"\"\"\nThis should not render.\n\"\"\"\nleft_sum = 5";
        sheet="main.jl",
    )
    s3 = open_project(write_temp_project([
        Sourcebooks.SheetFile("main.jl"; cells=[value_cell]),
    ]))
    value_output = Sourcebooks.cell_state_payload(s3, value_cell)["output"]
    @test value_output["mime"] == "text/plain"
    @test value_output["body"] == "5"
    @test get(value_output, "docstring", false) === false

    first_cell = Cell(
        "\"\"\"\nFirst method docs.\n\"\"\"\nexpected_value(p, x) = p * x";
        sheet="main.jl",
    )
    second_cell = Cell(
        "\"\"\"\nSecond method docs.\n\"\"\"\nfunction expected_value(ps::AbstractVector, xs::AbstractVector)\n    dot(ps, xs)\nend";
        sheet="main.jl",
    )
    s4 = open_project(write_temp_project([
        Sourcebooks.SheetFile("main.jl"; cells=[first_cell, second_cell]),
    ]))
    first_output = Sourcebooks.cell_state_payload(s4, first_cell)["output"]
    second_output = Sourcebooks.cell_state_payload(s4, second_cell)["output"]
    @test occursin("First method docs.", first_output["body"])
    @test !occursin("Second method docs.", first_output["body"])
    @test occursin("Second method docs.", second_output["body"])
    @test !occursin("First method docs.", second_output["body"])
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

@testitem "session_open: inspect reports include order and symbol links" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    s = open_project(SESSION_EXAMPLE_ROOT)
    report = inspect(s)

    @test report.sheets == [
        "inputs.jl",
        "model/shares.jl",
        "calculations.jl",
        "notes/methodology.jl",
        "reports/summary.jl",
    ]
    @test report.cells[1].sheet == "inputs.jl"
    @test report.cells[1].id == INPUT_LEFT_ID
    @test report.symbols[:total] == CALC_TOTAL_ID
    @test report.symbols[:headline] == SUMMARY_HEADLINE_ID
    @test length(report.symbols) == 13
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
    @test isempty(Sourcebooks.syntax_diagnostics("broken_value = error(\"boom\")"))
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

@testitem "session_open: print report uses linear summary cell order and full tables" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    first_id = UUID("74000000-0000-4000-8000-000000000001")
    second_id = UUID("74000000-0000-4000-8000-000000000002")
    table_id = UUID("74000000-0000-4000-8000-000000000003")
    wide_column = repeat("x", 100)
    table_code = "wide_table = (a = [1], b = [2], c = [3], d = [4], e = [5], " *
                 "f = [6], g = [7], h = [8], i = [9], note = [\"$wide_column\"])"
    sheet = Sourcebooks.SheetFile("report.jl"; kind=:summary, cells=[
        Cell("headline = \"Hello\""; id=first_id, sheet="report.jl", layer=:summary,
            metadata=Dict("width" => "half", "title" => "Old card")),
        Cell("total = 2 + 2"; id=second_id, sheet="report.jl", layer=:summary),
        Cell(table_code; id=table_id, sheet="report.jl", layer=:summary),
    ])
    s = open_project(write_temp_project([sheet]))
    report = Sourcebooks.session_read(s, "print_report", Dict{String,Any}())
    sheet_payload = only(report["report"]["sheets"])

    @test haskey(sheet_payload, "cells")
    @test !haskey(sheet_payload, "cards")
    @test [cell["id"] for cell in sheet_payload["cells"]] ==
          [string(first_id), string(second_id), string(table_id)]
    for cell in sheet_payload["cells"]
        @test !haskey(cell, "metadata")
        @test !haskey(cell, "definitions")
    end
    table_cell = only(filter(cell -> cell["output"] !== nothing &&
        cell["output"]["mime"] == Sourcebooks.TABLE_MIME, sheet_payload["cells"]))
    @test table_cell["id"] == string(table_id)
    @test length(table_cell["output"]["body"]["columns"]) == 10
    @test !table_cell["output"]["body"]["columns_truncated"]
    @test only(table_cell["output"]["body"]["rows"])[end] == wide_column
end

@testitem "session_open: print report orders sheets and resolves report references" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    figure_definition = """
    begin
        struct ReportFigure end
        Base.show(io::IO, ::MIME"image/svg+xml", ::ReportFigure) = print(io, "<svg/>")
        ReportFigure()
    end
    """
    cover_cells = [
        Cell("md\"\"\"# Overview\n\"\"\""; id=UUID("75000000-0000-4000-8000-000000000001"),
            sheet="cover.jl", layer=:summary, metadata=Dict("label" => "sec-overview")),
        Cell("md\"\"\"See @fig-plot, @tbl-numbers, @eq-energy, and @sec-details.\"\"\"";
            id=UUID("75000000-0000-4000-8000-000000000002"),
            sheet="cover.jl", layer=:summary),
        Cell("md\"\"\"## Details\n\"\"\""; id=UUID("75000000-0000-4000-8000-000000000003"),
            sheet="cover.jl", layer=:summary, metadata=Dict("label" => "sec-details")),
        Cell("Markdown.parse(" * repr(raw"$$E = mc^2$$") * ")";
            id=UUID("75000000-0000-4000-8000-000000000004"),
            sheet="cover.jl", layer=:summary, metadata=Dict("label" => "eq-energy")),
        Cell("Markdown.parse(" * repr(raw"$$a^2 + b^2 = c^2$$") * ")";
            id=UUID("75000000-0000-4000-8000-000000000005"),
            sheet="cover.jl", layer=:summary),
        Cell(figure_definition; id=UUID("75000000-0000-4000-8000-000000000006"),
            sheet="cover.jl", layer=:summary),
        Cell("ReportFigure()"; id=UUID("75000000-0000-4000-8000-000000000007"),
            sheet="cover.jl", layer=:summary,
            metadata=Dict("label" => "fig-plot", "caption" => "Plot caption",
                "alt" => "Plot alt text")),
        Cell("numbers = (branch = [\"left\", \"right\"], value = [5, 12])";
            id=UUID("75000000-0000-4000-8000-000000000008"),
            sheet="cover.jl", layer=:summary,
            metadata=Dict("label" => "tbl-numbers", "caption" => "Number table")),
    ]
    report_sheet = Sourcebooks.SheetFile("report.jl"; kind=:summary,
        metadata=Dict("title" => "Ignored title", "report_order" => 2),
        cells=[
            Cell("md\"\"\"# Appendix\n\"\"\""; id=UUID("75000000-0000-4000-8000-000000000009"),
                sheet="report.jl", layer=:summary),
            Cell("md\"\"\"Last appendix.\"\"\""; id=UUID("75000000-0000-4000-8000-00000000000a"),
                sheet="report.jl", layer=:summary),
        ])
    cover = Sourcebooks.SheetFile("cover.jl"; kind=:summary,
        metadata=Dict("title" => "Combined report", "authors" => ["Alex", "Ada"],
            "date" => "2026-12-21", "contents" => true, "report_order" => 1),
        cells=cover_cells)
    s = open_project(write_temp_project([report_sheet, cover]))
    report = Sourcebooks.session_read(s, "print_report", Dict{String,Any}())["report"]

    @test [sheet["name"] for sheet in report["sheets"]] == ["cover.jl", "report.jl"]
    @test report["title"] == "Combined report"
    @test report["authors"] == ["Alex", "Ada"]
    @test report["date"] == "2026-12-21"
    @test report["contents"]
    @test isempty(report["errors"])
    @test [(entry["number"], entry["title"]) for entry in report["toc"]] ==
          [("1", "Overview"), ("1.1", "Details"), ("2", "Appendix")]

    cover_payload = report["sheets"][1]["cells"]
    @test occursin("id=\"sec-overview\"", cover_payload[1]["output"]["body"])
    @test occursin("section-number", cover_payload[1]["output"]["body"])
    prose = cover_payload[2]["output"]["body"]
    @test occursin("Figure 1", prose)
    @test occursin("Table 1", prose)
    @test occursin("(1)", prose)
    @test occursin("Section 1.1", prose)
    @test !occursin("@fig-plot", prose)
    @test occursin("equation-number", cover_payload[4]["output"]["body"])
    @test occursin("(2)", cover_payload[5]["output"]["body"])
    figure_cell = cover_payload[7]
    @test figure_cell["report"]["kind"] == "figure"
    @test figure_cell["report"]["number"] == "Figure 1"
    @test figure_cell["report"]["caption"] == "Plot caption"
    @test figure_cell["report"]["alt"] == "Plot alt text"
    @test figure_cell["report"]["id"] == "fig-plot"
    table_cell = cover_payload[8]
    @test table_cell["report"]["kind"] == "table"
    @test table_cell["report"]["number"] == "Table 1"
    @test table_cell["report"]["caption"] == "Number table"
    @test table_cell["report"]["id"] == "tbl-numbers"
    @test occursin(">2<", report["sheets"][2]["cells"][1]["output"]["body"])
    @test all(==(:ok), values(s.statuses))
end

@testitem "session_open: print report order uses explicit values then include order" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    sheets = [
        Sourcebooks.SheetFile("a.jl"; kind=:summary, metadata=Dict("report_order" => 2)),
        Sourcebooks.SheetFile("b.jl"; kind=:summary),
        Sourcebooks.SheetFile("c.jl"; kind=:summary, metadata=Dict("report_order" => 1)),
        Sourcebooks.SheetFile("d.jl"; kind=:summary),
        Sourcebooks.SheetFile("e.jl"; kind=:summary, metadata=Dict("report_order" => 2)),
    ]
    ordered = Sourcebooks.sort_report_sheets(sheets)
    @test [sheet.name for sheet in ordered] == ["c.jl", "a.jl", "e.jl", "b.jl", "d.jl"]
end

@testitem "session_open: sheet report metadata survives edits, rename, and save" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    metadata = Dict(
        "title" => "Report title",
        "authors" => ["Alex"],
        "date" => "2026-12-21",
        "contents" => true,
        "report_order" => 3,
    )
    id = UUID("76000000-0000-4000-8000-000000000001")
    sheet = Sourcebooks.SheetFile("report.jl"; kind=:summary, metadata=metadata,
        cells=[Cell("value = 1"; id=id, sheet="report.jl", layer=:summary)])
    root = write_temp_project([sheet])
    s = open_project(root)
    update_cell!(s, id, "value = 2")
    @test s.sheets[1].metadata == metadata
    rename_sheet!(s, "report.jl", "renamed.jl")
    @test s.sheets[1].metadata == metadata
    save_project(s)
    reopened = open_project(root)
    @test reopened.sheets[1].metadata == metadata
    @test value(reopened, :value) == 2
end

@testitem "session_open: print report reports duplicate labels and bad references" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    figure_definition = """
    begin
        struct ReportErrorFigure end
        Base.show(io::IO, ::MIME"image/svg+xml", ::ReportErrorFigure) = print(io, "<svg/>")
        ReportErrorFigure()
    end
    """
    cells = [
        Cell(figure_definition; layer=:summary, sheet="errors.jl"),
        Cell("ReportErrorFigure()"; layer=:summary, sheet="errors.jl",
            metadata=Dict("label" => "fig-dup", "caption" => "First")),
        Cell("ReportErrorFigure()"; layer=:summary, sheet="errors.jl",
            metadata=Dict("label" => "fig-dup", "caption" => "Second")),
        Cell("md\"\"\"See @fig-dup and @fig-nowhere.\"\"\"";
            layer=:summary, sheet="errors.jl"),
        Cell("md\"\"\"## No equation here.\"\"\"";
            layer=:summary, sheet="errors.jl", metadata=Dict("label" => "eq-empty")),
        Cell("bad_label_value = 1"; layer=:summary, sheet="errors.jl",
            metadata=Dict("label" => "bad-label")),
        Cell("wrong_kind = (a = [1],)"; layer=:summary, sheet="errors.jl",
            metadata=Dict("label" => "fig-wrong")),
    ]
    sheet = Sourcebooks.SheetFile("errors.jl"; kind=:summary, cells=cells)
    s = open_project(write_temp_project([sheet]))
    report = Sourcebooks.session_read(s, "print_report", Dict{String,Any}())["report"]

    error_types = Set(error["type"] for error in report["errors"])
    @test "duplicate_label" in error_types
    @test "invalid_label" in error_types
    @test "missing_target" in error_types
    @test "label_type_mismatch" in error_types
    @test "ambiguous_reference" in error_types
    @test "missing_reference" in error_types
    @test any(error -> occursin("fig-dup", error["message"]), report["errors"])
    @test any(error -> occursin("@fig-nowhere", error["message"]), report["errors"])
    prose = report["sheets"][1]["cells"][4]["output"]["body"]
    @test occursin("report-reference-error", prose)
    @test occursin("@fig-nowhere", prose)
    @test report["sheets"][1]["cells"][2]["report"]["number"] == "Figure 1"
    @test report["sheets"][1]["cells"][3]["report"]["number"] == "Figure 2"
    @test report["sheets"][1]["cells"][2]["report"]["id"] == "fig-dup"
    @test report["sheets"][1]["cells"][3]["report"]["id"] === nothing
    @test all(==(:ok), values(s.statuses))
end

@testitem "session_open: a project with no successful cell is invalid" tags=[:session_open, :fast] setup=[SessionOpenSetup] begin
    sheet = Sourcebooks.SheetFile("main.jl"; cells=[
        Cell("only_value = error(\"nope\")"; id=UUID("73000000-0000-4000-8000-000000000001"), sheet="main.jl"),
    ])
    s = open_project(write_temp_project([sheet]))

    @test inspect(s).status == :invalid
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
