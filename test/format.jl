# Test items for the format area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=format julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'

@testsnippet FormatSetup begin
    using UUIDs
    using Sourcebooks

    const EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")

end

@testitem "format: removed layers are rejected in cells and sheet files" tags=[:format, :fast] setup=[FormatSetup] begin
    for layer in ("define", "transform")
        @test_throws ArgumentError Cell("x = 1"; layer)

        text = """
        ### A Sourcebooks.jl sheet ###
        # ╔═╡ 10000000-0000-4000-8000-000000000004
        # ╠═╡ layer = "$layer"
        x = 1
        """
        @test_throws ArgumentError Sourcebooks.parse_sheet(text; name="inputs.jl")
    end
end

@testitem "format: the example project file parses" tags=[:format, :fast] setup=[FormatSetup] begin
    project = Sourcebooks.read_project_file(
        joinpath(EXAMPLE_ROOT, "src", "ReactiveProject.jl"),
    )

    @test project.name == "ReactiveProject"
    @test project.version == "0.1.0"
    @test project.imports == ["using TOML"]
    @test project.includes == [
        "inputs.jl",
        "model/shares.jl",
        "calculations.jl",
        "notes/methodology.jl",
        "reports/summary.jl",
    ]
    @test project.folders == ["model", "notes", "reports"]
end

@testitem "format: the summary report example parses with report metadata" tags=[:format, :fast] setup=[FormatSetup] begin
    root = joinpath(@__DIR__, "..", "examples", "report_project")
    source = Sourcebooks.read_project_files(root)
    @test source.project.name == "ReportProject"
    @test source.project.imports == ["using Plots", "using PrettyTables"]
    @test source.project.includes == [
        "inputs.jl",
        "calculations.jl",
        "report_helpers.jl",
        "reports/appendix.jl",
        "reports/overview.jl",
    ]
    @test source.project.folders == ["reports"]

    sheets = Dict(sheet.name => sheet for sheet in source.sheets)
    overview = sheets["reports/overview.jl"]
    appendix = sheets["reports/appendix.jl"]
    @test overview.kind === :summary
    @test overview.metadata["title"] == "Acquisition report"
    @test overview.metadata["contents"] === true
    @test overview.metadata["report_order"] == 1
    @test appendix.metadata["report_order"] == 2
    @test [sheet.name for sheet in Sourcebooks.sort_report_sheets([appendix, overview])] ==
          ["reports/overview.jl", "reports/appendix.jl"]
    table_cell = only(filter(cell -> get(cell.metadata, "label", "") == "tbl-channels",
        overview.cells))
    @test table_cell.metadata["caption"] == "Conversions and revenue by acquisition channel."
    @test any(cell -> get(cell.metadata, "label", "") == "eq-blended-rate", overview.cells)
    @test all(sheet -> Sourcebooks.parse_sheet(Sourcebooks.format_sheet(sheet);
        name=sheet.name) == sheet, source.sheets)
end

@testitem "format: disabled sheet includes round-trip" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl project ###
    # v0.1.0

    module DisabledIncludes

    using Markdown

    include("inputs.jl")
    #= disabled include("scratch.jl") =#
    include("summary.jl")

    end
    """

    project = Sourcebooks.parse_project(text)
    @test project.includes == ["inputs.jl", "scratch.jl", "summary.jl"]
    @test project.disabled_sheets == Set(["scratch.jl"])

    formatted = Sourcebooks.format_project(project)
    @test occursin("include(\"inputs.jl\")", formatted)
    @test occursin("#= disabled include(\"scratch.jl\") =#", formatted)
    @test Sourcebooks.parse_project(formatted) == project
    @test_throws ArgumentError Sourcebooks.format_project(Sourcebooks.ProjectFile(
        "Bad"; includes=["a.jl"], disabled_sheets=["b.jl"]))
end

@testitem "format: the example sheets parse" tags=[:format, :fast] setup=[FormatSetup] begin
    source = Sourcebooks.read_project_files(EXAMPLE_ROOT)
    sheets = Dict(sheet.name => sheet for sheet in source.sheets)

    @test source.project.name == "ReactiveProject"
    @test [sheet.name for sheet in source.sheets] == [
        "inputs.jl",
        "model/shares.jl",
        "calculations.jl",
        "notes/methodology.jl",
        "reports/summary.jl",
    ]

    inputs = sheets["inputs.jl"]
    @test inputs.version == "0.1.0"
    @test [cell.code for cell in inputs.cells] == [
        "left = TOML.parsefile(joinpath(@__DIR__, \"..\", \"data\", \"left.toml\"))[\"values\"]",
        "right = Int[5, 7]",
        "weight = 1",
        "branch_adjustments = Dict{String, Int}(\"left\" => 0, \"right\" => 0)",
        "branch_weights = Int[1 1]",
    ]
    @test all(cell -> cell.layer === :calculation, inputs.cells)
    @test [cell.id for cell in inputs.cells] == [
        UUID("10000000-0000-4000-8000-000000000001"),
        UUID("10000000-0000-4000-8000-000000000002"),
        UUID("10000000-0000-4000-8000-000000000003"),
        UUID("10000000-0000-4000-8000-000000000004"),
        UUID("10000000-0000-4000-8000-000000000005"),
    ]
    @test inputs.display_order == [cell.id for cell in inputs.cells]
    @test all(cell -> !cell.folded, inputs.cells)
    @test all(cell -> !cell.disabled, inputs.cells)

    shares = sheets["model/shares.jl"]
    @test shares.kind === :calculation
    @test length(shares.cells) == 1
    @test occursin("branch_share(subtotal, total)", only(shares.cells).code)

    calculations = sheets["calculations.jl"]
    @test [cell.code for cell in calculations.cells] == [
        """
        \"\"\"
            weighted_sum(xs, w)

        Return the weighted sum `w * sum(xs)` of a collection `xs`.
        \"\"\"
        weighted_sum(xs, w) = w * sum(xs)""",
        "left_sum = weighted_sum(left, weight) + branch_adjustments[\"left\"]",
        "right_sum = sum(right) + branch_adjustments[\"right\"]",
        "total = only(branch_weights * [left_sum, right_sum])",
    ]
    @test all(cell -> cell.layer === :calculation, calculations.cells)
    @test [cell.folded for cell in calculations.cells] ==
          [true, false, false, false]
    @test calculations.display_order == [
        UUID("20000000-0000-4000-8000-000000000004"),
        UUID("20000000-0000-4000-8000-000000000002"),
        UUID("20000000-0000-4000-8000-000000000003"),
        UUID("20000000-0000-4000-8000-000000000001"),
    ]

    notes = sheets["notes/methodology.jl"]
    @test notes.kind === :summary
    @test [cell.id for cell in notes.cells] == [
        UUID("50000000-0000-4000-8000-000000000001"),
        UUID("50000000-0000-4000-8000-000000000002"),
    ]
    @test all(cell -> cell.layer === :summary, notes.cells)
    @test all(cell -> occursin("Markdown.parse", cell.code) ||
                      occursin("md\"\"\"", cell.code), notes.cells)

    summary = sheets["reports/summary.jl"]
    @test inputs.kind === :calculation
    @test calculations.kind === :calculation
    @test summary.kind === :summary
    @test [cell.layer for cell in summary.cells] == [:summary, :summary, :summary]
    @test summary.display_order == [
        UUID("30000000-0000-4000-8000-000000000003"),
        UUID("30000000-0000-4000-8000-000000000002"),
        UUID("30000000-0000-4000-8000-000000000001"),
    ]
end

@testitem "format: the example project round-trips without changing text" tags=[:format, :fast] setup=[FormatSetup] begin
    source = Sourcebooks.read_project_files(EXAMPLE_ROOT)

    project_path = joinpath(EXAMPLE_ROOT, "src", "ReactiveProject.jl")
    @test Sourcebooks.format_project(source.project) == read(project_path, String)
    @test Sourcebooks.parse_project(read(project_path, String)) == source.project

    for sheet in source.sheets
        path = joinpath(EXAMPLE_ROOT, "src", sheet.name)
        text = read(path, String)
        @test Sourcebooks.format_sheet(sheet) == text
        @test Sourcebooks.parse_sheet(text; name=sheet.name) == sheet
    end
end

@testitem "format: disabled, folded, and extra metadata round-trip" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0

    # ╔═╡ 40000000-0000-4000-8000-000000000001
    # ╠═╡ layer = "summary"
    # ╠═╡ disabled = true
    #=╠═╡
    error("this code must not run")
    ╠═╡ =#

    # ╔═╡ 40000000-0000-4000-8000-000000000002
    # ╠═╡ note = "keep me"
    y = x + 1

    # ╔═╡ Cell order:
    # ╟─40000000-0000-4000-8000-000000000001
    # ╠═40000000-0000-4000-8000-000000000002
    """

    sheet = Sourcebooks.parse_sheet(text; name="custom.jl")

    @test length(sheet.cells) == 2
    first_cell, second_cell = sheet.cells
    @test first_cell.layer === :summary
    @test first_cell.disabled
    @test first_cell.folded
    @test first_cell.code == "error(\"this code must not run\")"
    @test second_cell.layer === :calculation
    @test !second_cell.disabled
    @test !second_cell.folded
    @test second_cell.metadata == Dict("note" => "keep me")
    @test sheet.display_order == [first_cell.id, second_cell.id]

    reparsed = Sourcebooks.parse_sheet(Sourcebooks.format_sheet(sheet); name="custom.jl")
    @test reparsed == sheet
end

@testitem "format: cell effect tags default to pure" tags=[:format, :fast] setup=[FormatSetup] begin
    @test cell_effect(Cell("x = 1")) === PURE

    for (tag, effect) in (
        ("pure", PURE),
        ("everywhere", EVERYWHERE),
        ("resource", RESOURCE),
        ("volatile", VOLATILE),
        ("impure", IMPURE),
    )
        cell = Cell("x = 1"; metadata=Dict("effect" => tag))
        @test cell_effect(cell) === effect
        @test cell.metadata["effect"] == tag
    end

    @test_throws ArgumentError Cell("x = 1"; metadata=Dict("effect" => "random"))
    @test_throws ArgumentError Cell("x = 1"; metadata=Dict("effect" => 1))

    @test Sourcebooks.validate_cell_metadata(Dict("effect" => "resource")) ==
          Dict{String,Any}("effect" => "resource")
    @test_throws ArgumentError Sourcebooks.validate_cell_metadata(Dict("effect" => "random"))
    @test_throws ArgumentError Sourcebooks.validate_cell_metadata(Dict("effect" => 1))
end

@testitem "format: cell effect metadata round-trips" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0

    # ╔═╡ 44000000-0000-4000-8000-000000000001
    # ╠═╡ effect = "volatile"
    seed = 1

    # ╔═╡ Cell order:
    # ╠═44000000-0000-4000-8000-000000000001
    """

    sheet = Sourcebooks.parse_sheet(text; name="main.jl")
    cell = only(sheet.cells)
    @test cell.metadata == Dict{String,Any}("effect" => "volatile")
    @test cell_effect(cell) === VOLATILE

    reparsed = Sourcebooks.parse_sheet(Sourcebooks.format_sheet(sheet); name="main.jl")
    @test reparsed == sheet
    @test cell_effect(only(reparsed.cells)) === VOLATILE

    bad = replace(text, "volatile" => "sometimes")
    @test_throws ArgumentError Sourcebooks.parse_sheet(bad; name="main.jl")
end

@testitem "format: summary cell metadata round-trip" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0
    # ╠═╡ kind = "summary"

    # ╔═╡ 43000000-0000-4000-8000-000000000001
    # ╠═╡ label = "fig-branch"
    # ╠═╡ caption = "Branch totals"
    # ╠═╡ alt = "Bar chart of branch totals"
    rows = [(branch = :left, subtotal = 5)]

    # ╔═╡ Cell order:
    # ╠═43000000-0000-4000-8000-000000000001
    """

    sheet = Sourcebooks.parse_sheet(text; name="report.jl")
    cell = only(sheet.cells)
    @test sheet.kind === :summary
    @test cell.metadata == Dict(
        "label" => "fig-branch",
        "caption" => "Branch totals",
        "alt" => "Bar chart of branch totals",
    )

    reparsed = Sourcebooks.parse_sheet(Sourcebooks.format_sheet(sheet); name="report.jl")
    @test reparsed == sheet
    @test reparsed.cells[1].metadata == cell.metadata

    # Validation runs on writes and keeps unknown metadata keys.
    @test Sourcebooks.validate_cell_metadata(Dict("note" => "kept")) ==
          Dict{String,Any}("note" => "kept")
    @test Sourcebooks.validate_cell_metadata(Dict("label" => "fig-a", "caption" => "A", "alt" => "Alt")) ==
          Dict{String,Any}("label" => "fig-a", "caption" => "A", "alt" => "Alt")
    @test_throws ArgumentError Sourcebooks.validate_cell_metadata(Dict("label" => 2))
    @test_throws ArgumentError Sourcebooks.validate_cell_metadata(Dict("caption" => 2))
    @test_throws ArgumentError Sourcebooks.validate_cell_metadata(Dict("alt" => 2))
end

@testitem "format: summary sheet report metadata round-trip" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0
    # ╠═╡ kind = "summary"
    # ╠═╡ title = "Branch report"
    # ╠═╡ authors = ["Alex Knudson", "Ada Lovelace"]
    # ╠═╡ date = "2026-12-21"
    # ╠═╡ contents = true
    # ╠═╡ report_order = 2
    # ╠═╡ note = "kept"

    # ╔═╡ 44000000-0000-4000-8000-000000000001
    report = 1

    # ╔═╡ Cell order:
    # ╠═44000000-0000-4000-8000-000000000001
    """

    sheet = Sourcebooks.parse_sheet(text; name="report.jl")
    @test sheet.metadata == Dict(
        "title" => "Branch report",
        "authors" => ["Alex Knudson", "Ada Lovelace"],
        "date" => "2026-12-21",
        "contents" => true,
        "report_order" => 2,
        "note" => "kept",
    )
    formatted = Sourcebooks.format_sheet(sheet)
    @test occursin("# ╠═╡ kind = \"summary\"", formatted)
    @test occursin("# ╠═╡ report_order = 2", formatted)
    @test Sourcebooks.parse_sheet(formatted; name="report.jl") == sheet

    @test_throws ArgumentError Sourcebooks.SheetFile("bad.jl"; kind=:summary,
        metadata=Dict("title" => 2))
    @test_throws ArgumentError Sourcebooks.SheetFile("bad.jl"; kind=:summary,
        metadata=Dict("authors" => "Alex"))
    @test_throws ArgumentError Sourcebooks.SheetFile("bad.jl"; kind=:summary,
        metadata=Dict("contents" => "yes"))
    @test_throws ArgumentError Sourcebooks.SheetFile("bad.jl"; kind=:summary,
        metadata=Dict("report_order" => true))
    @test_throws ArgumentError Sourcebooks.SheetFile("bad.jl"; kind=:summary,
        metadata=Dict("kind" => "summary"))
end

@testitem "format: project files hide the automatic Markdown import" tags=[:format, :fast] setup=[FormatSetup] begin
    project = Sourcebooks.ProjectFile("ImportProject";
        imports=["using TOML"],
        includes=["sheet1.jl"],
    )
    text = Sourcebooks.format_project(project)
    @test occursin("\nusing Markdown\n", text)
    @test Sourcebooks.parse_project(text) == project

    legacy = """
    module LegacyProject
    using Markdown
    using TOML
    include("sheet1.jl")
    end
    """
    parsed = Sourcebooks.parse_project(legacy)
    @test parsed.imports == ["using TOML"]
    @test Sourcebooks.format_project(parsed) == replace(text, "ImportProject" => "LegacyProject")

    named = Sourcebooks.ProjectFile("Markdown"; includes=["sheet1.jl"])
    named_text = Sourcebooks.format_project(named)
    @test occursin("using ._SourcebooksMarkdown: @md_str", named_text)
    @test !occursin("\nusing Markdown\n", named_text)
    @test Sourcebooks.parse_project(named_text) == named
end

@testitem "format: project files round-trip sheet names with spaces" tags=[:format, :fast] setup=[FormatSetup] begin
    project = Sourcebooks.ProjectFile("SpacedProject";
        includes=["nested/cash flow.jl", "my inputs.jl"],
    )

    text = Sourcebooks.format_project(project)
    @test Sourcebooks.parse_project(text) == project
end

@testitem "format: solution folders persist including empty folders" tags=[:format, :fast] setup=[FormatSetup] begin
    project = Sourcebooks.ProjectFile("FolderProject";
        includes=["nested/values.jl", "sheet1.jl"],
        folders=["empty", "reports/2026"],
    )
    @test project.folders == ["empty", "reports", "reports/2026", "nested"]

    text = Sourcebooks.format_project(project)
    @test occursin("# ╔═╡ Solution folders:", text)
    @test occursin("# ╠═empty", text)
    @test occursin("# ╠═reports/2026", text)
    parsed = Sourcebooks.parse_project(text)
    @test parsed == project
    @test "empty" in parsed.folders
    @test "reports/2026" in parsed.folders

    @test_throws ArgumentError Sourcebooks.ProjectFile("Bad"; folders=["../outside"])
    @test_throws ArgumentError Sourcebooks.format_project(Sourcebooks.ProjectFile(
        "Bad"; includes=["same.jl"], folders=["same.jl"]))
end

@testitem "format: order validation rejects duplicate or invalid entries" tags=[:format, :fast] setup=[FormatSetup] begin
    cell = Cell("x = 1"; sheet="t.jl")
    sheet = Sourcebooks.SheetFile("t.jl"; cells=[cell], display_order=UUID[])
    @test_throws ArgumentError Sourcebooks.format_sheet(sheet)

    project = Sourcebooks.ProjectFile("Project";
        includes=["inputs.jl", "inputs.jl"],
    )
    @test_throws ArgumentError Sourcebooks.format_project(project)
    @test_throws ArgumentError Sourcebooks.parse_project("""
    module Project
    include("inputs.jl")
    include("inputs.jl")
    end
    """)

    @test_throws ArgumentError Sourcebooks.parse_sheet("""
    ### A Sourcebooks.jl sheet ###
    # v0.1.0

    # ╔═╡ 44000000-0000-4000-8000-000000000001
    x = 1

    # ╔═╡ Cell order:
    # ╠═not-a-uuid
    """)

    err = try
        Sourcebooks.parse_sheet("""
        ### A Sourcebooks.jl sheet ###
        # v0.1.0

        # ╔═╡ 44000000-0000-4000-8000-000000000001
        x = 1

        # ╔═╡ Cell order:
        # ╠═000000000000000000000000000000000000
        """; name="bad_uuid.jl")
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("bad_uuid.jl", sprint(showerror, err))
end

@testitem "format: a malformed file raises an informative error" tags=[:format, :fast] setup=[FormatSetup] begin
    @test_throws ArgumentError Sourcebooks.parse_project("# v0.1.0\n")
    @test_throws ArgumentError Sourcebooks.parse_sheet("function broken(\n")
    @test_throws ArgumentError Sourcebooks.parse_sheet("""
    ### A Sourcebooks.jl sheet ###
    # v0.1.0

    # ╔═╡ 50000000-0000-4000-8000-000000000001
    # ╠═╡ layer = "wrong"
    x = 1
    """)
end

@testitem "format: sheet kinds persist in headers and validate inputs" tags=[:format, :fast] setup=[FormatSetup] begin
    calc = Sourcebooks.SheetFile("calc.jl")
    @test calc.kind === :calculation
    @test !occursin("kind =", Sourcebooks.format_sheet(calc))

    empty_summary = Sourcebooks.SheetFile("report.jl"; kind=:summary)
    @test empty_summary.kind === :summary
    @test empty_summary != Sourcebooks.SheetFile("report.jl"; kind=:calculation)
    summary_text = Sourcebooks.format_sheet(empty_summary)
    @test occursin("# ╠═╡ kind = \"summary\"", summary_text)
    @test Sourcebooks.parse_sheet(summary_text; name="report.jl") == empty_summary

    # Cells without explicit layer metadata in a summary sheet default to :summary.
    implicit_text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0
    # ╠═╡ kind = "summary"

    # ╔═╡ 51000000-0000-4000-8000-000000000001
    headline = "ok"

    # ╔═╡ Cell order:
    # ╠═51000000-0000-4000-8000-000000000001
    """
    parsed_summary = Sourcebooks.parse_sheet(implicit_text; name="report.jl")
    @test parsed_summary.kind === :summary
    @test only(parsed_summary.cells).layer === :summary

    @test_throws ArgumentError Sourcebooks.SheetFile("bad.jl"; kind=:unknown)
    @test_throws ArgumentError Sourcebooks.parse_sheet("""
    ### A Sourcebooks.jl sheet ###
    # v0.1.0
    # ╠═╡ kind = "unknown"

    # ╔═╡ Cell order:
    """; name="bad.jl")
    @test_throws ArgumentError Sourcebooks.parse_sheet("""
    ### A Sourcebooks.jl sheet ###
    # v0.1.0
    # ╠═╡ kind = 42

    # ╔═╡ Cell order:
    """; name="bad_type.jl")
end
