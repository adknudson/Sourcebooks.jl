# Test items for the format area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=format julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet FormatSetup begin
    using UUIDs
    using PlutoDependencyExplorer
    using Sourcebooks

    const EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")

end

@testitem "format: Cell stores one reactive cell" tags=[:format, :fast] setup=[FormatSetup] begin
    cell = Cell("x = 1")

    @test cell isa PlutoDependencyExplorer.AbstractCell
    @test cell.id isa UUID
    @test cell.sheet === nothing
    @test cell.code == "x = 1"
    @test cell.layer === :calculation
    @test !cell.folded
    @test !cell.disabled
    @test isempty(cell.metadata)
end

@testitem "format: Cell accepts every keyword" tags=[:format, :fast] setup=[FormatSetup] begin
    id = UUID("10000000-0000-4000-8000-000000000001")
    cell = Cell("headline = 1";
        id=id,
        sheet="summary.jl",
        layer=:summary,
        folded=true,
        disabled=true,
        metadata=Dict("note" => "kept"),
    )

    @test cell.id == id
    @test cell.sheet == "summary.jl"
    @test cell.layer === :summary
    @test cell.folded
    @test cell.disabled
    @test cell.metadata == Dict("note" => "kept")
end

@testitem "format: Cell accepts a string id and rejects an unknown layer" tags=[:format, :fast] setup=[FormatSetup] begin
    id = UUID("10000000-0000-4000-8000-000000000002")

    @test Cell("x = 2"; id="10000000-0000-4000-8000-000000000002").id == id
    @test_throws ArgumentError Cell("x = 2"; layer=:unknown)
    @test_throws ArgumentError Cell("x = 2"; metadata=Dict("layer" => "calculation"))
    @test_throws ArgumentError Cell("x = 2"; metadata=Dict("disabled" => true))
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

@testitem "format: equal values hash alike" tags=[:format, :fast] setup=[FormatSetup] begin
    id = UUID("10000000-0000-4000-8000-000000000003")
    cell_a = Cell("x = 3"; id=id, metadata=Dict("note" => "kept"))
    cell_b = Cell("x = 3"; id=id, metadata=Dict("note" => "kept"))

    @test cell_a == cell_b
    @test hash(cell_a) == hash(cell_b)
    @test cell_a in Set([cell_b])

    project_a = Sourcebooks.ProjectFile("Project")
    project_b = Sourcebooks.ProjectFile("Project")
    @test hash(project_a) == hash(project_b)
    @test project_a in Set([project_b])

    sheet_a = Sourcebooks.SheetFile("sheet.jl"; cells=[cell_a])
    sheet_b = Sourcebooks.SheetFile("sheet.jl"; cells=[cell_b])
    @test hash(sheet_a) == hash(sheet_b)
    @test sheet_a in Set([sheet_b])
end

@testitem "format: Cell is mutable with a constant id" tags=[:format, :fast] setup=[FormatSetup] begin
    cell = Cell("x = 1"; sheet="inputs.jl")
    original_hash = hash(cell)

    cell.code = "x = 2"
    cell.sheet = "summary.jl"
    cell.layer = :summary
    cell.folded = true
    cell.disabled = true
    cell.metadata["note"] = "edited"

    @test cell.code == "x = 2"
    @test cell.sheet == "summary.jl"
    @test cell.layer === :summary
    @test cell.folded
    @test cell.disabled
    @test cell.metadata == Dict("note" => "edited")
    @test hash(cell) == original_hash
    @test_throws ErrorException (cell.id = uuid4())
end

@testitem "format: the example project file parses" tags=[:format, :fast] setup=[FormatSetup] begin
    project = Sourcebooks.read_project_file(
        joinpath(EXAMPLE_ROOT, "src", "ReactiveProject.jl"),
    )

    @test project.name == "ReactiveProject"
    @test project.version == "0.1.0"
    @test project.imports == ["using TOML"]
    @test project.includes == ["inputs.jl", "calculations.jl", "summary.jl"]
    @test project.sheet_order == ["summary.jl", "inputs.jl", "calculations.jl"]
end

@testitem "format: the example sheets parse" tags=[:format, :fast] setup=[FormatSetup] begin
    source = Sourcebooks.read_project_files(EXAMPLE_ROOT)

    @test source.project.name == "ReactiveProject"
    @test [sheet.name for sheet in source.sheets] ==
          ["inputs.jl", "calculations.jl", "summary.jl"]

    inputs = source.sheets[1]
    @test inputs.version == "0.1.0"
    @test [cell.code for cell in inputs.cells] == [
        "left = TOML.parsefile(joinpath(@__DIR__, \"..\", \"data\", \"left.toml\"))[\"values\"]",
        "right = [5, 7]",
        "weight = 1",
    ]
    @test all(cell -> cell.layer === :calculation, inputs.cells)
    @test [cell.id for cell in inputs.cells] == [
        UUID("10000000-0000-4000-8000-000000000001"),
        UUID("10000000-0000-4000-8000-000000000002"),
        UUID("10000000-0000-4000-8000-000000000003"),
    ]
    @test inputs.display_order == [cell.id for cell in inputs.cells]
    @test all(cell -> !cell.folded, inputs.cells)
    @test all(cell -> !cell.disabled, inputs.cells)

    calculations = source.sheets[2]
    @test [cell.code for cell in calculations.cells] == [
        "weighted_sum(xs, w) = w * sum(xs)",
        "left_sum = weighted_sum(left, weight)",
        "right_sum = sum(right)",
        "total = left_sum + right_sum",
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

    summary = source.sheets[3]
    @test inputs.kind === :calculation
    @test calculations.kind === :calculation
    @test summary.kind === :summary
    @test [cell.layer for cell in summary.cells] == [:summary, :summary]
    @test summary.display_order == [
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

@testitem "format: summary card metadata round-trip" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0
    # ╠═╡ kind = "summary"

    # ╔═╡ 43000000-0000-4000-8000-000000000001
    # ╠═╡ width = "half"
    # ╠═╡ title = "Branch totals"
    rows = [(branch = :left, subtotal = 5)]

    # ╔═╡ Cell order:
    # ╠═43000000-0000-4000-8000-000000000001
    """

    sheet = Sourcebooks.parse_sheet(text; name="report.jl")
    cell = only(sheet.cells)
    @test sheet.kind === :summary
    @test cell.metadata == Dict("width" => "half", "title" => "Branch totals")

    reparsed = Sourcebooks.parse_sheet(Sourcebooks.format_sheet(sheet); name="report.jl")
    @test reparsed == sheet
    @test reparsed.cells[1].metadata["width"] == "half"
    @test reparsed.cells[1].metadata["title"] == "Branch totals"

    # Validation runs on writes. A saved file may still hold any width.
    @test Sourcebooks.validate_cell_metadata(Dict("width" => "half", "title" => "Branches")) ==
          Dict{String,Any}("width" => "half", "title" => "Branches")
    @test Sourcebooks.validate_cell_metadata(Dict("note" => "kept")) ==
          Dict{String,Any}("note" => "kept")
    @test_throws ArgumentError Sourcebooks.validate_cell_metadata(Dict("width" => "wide"))
    @test_throws ArgumentError Sourcebooks.validate_cell_metadata(Dict("width" => 2))
    @test_throws ArgumentError Sourcebooks.validate_cell_metadata(Dict("title" => 2))
end

@testitem "format: a commented cell without disabled metadata stays enabled" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0

    # ╔═╡ 41000000-0000-4000-8000-000000000001
    #=╠═╡
    x = 1
      ╠═╡ =#

    # ╔═╡ Cell order:
    # ╠═41000000-0000-4000-8000-000000000001
    """

    sheet = Sourcebooks.parse_sheet(text; name="static.jl")
    cell = only(sheet.cells)

    @test !cell.disabled
    @test cell.code == "x = 1"
end

@testitem "format: commented cells unwrap with blank lines and padded markers" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0

    # ╔═╡ 41000000-0000-4000-8000-000000000002
    # ╠═╡ disabled = true

      #=╠═╡  
    x = 1   
    ╠═╡ =#  

    # ╔═╡ Cell order:
    # ╠═41000000-0000-4000-8000-000000000002
    """

    sheet = Sourcebooks.parse_sheet(text; name="spaced.jl")
    cell = only(sheet.cells)

    @test cell.disabled
    @test cell.code == "x = 1   "
    @test Sourcebooks.parse_sheet(Sourcebooks.format_sheet(sheet); name="spaced.jl") == sheet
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

    # ╔═╡ Sheet order:
    # ╠═sheet1.jl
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
        includes=["my inputs.jl", "nested/cash flow.jl"],
        sheet_order=["nested/cash flow.jl", "my inputs.jl"],
    )

    text = Sourcebooks.format_project(project)
    @test Sourcebooks.parse_project(text) == project
end

@testitem "format: nested metadata round-trips" tags=[:format, :fast] setup=[FormatSetup] begin
    id = UUID("42000000-0000-4000-8000-000000000001")
    cell = Cell("x = 1";
        id=id,
        sheet="meta.jl",
        metadata=Dict("ui" => Dict("width" => 10), "note" => "kept"),
    )
    sheet = Sourcebooks.SheetFile("meta.jl"; cells=[cell])

    text = Sourcebooks.format_sheet(sheet)
    @test occursin("# ╠═╡ [ui]", text)
    @test occursin("# ╠═╡ width = 10", text)

    reparsed = Sourcebooks.parse_sheet(text; name="meta.jl")
    @test reparsed == sheet
    @test reparsed.cells[1].code == "x = 1"
end

@testitem "format: the sheet version comes from the header" tags=[:format, :fast] setup=[FormatSetup] begin
    text = """
    ### A Sourcebooks.jl sheet ###
    # v0.1.0

    # ╔═╡ 43000000-0000-4000-8000-000000000001
    # v2
    x = 1

    # ╔═╡ Cell order:
    # ╠═43000000-0000-4000-8000-000000000001
    """

    @test Sourcebooks.parse_sheet(text; name="version.jl").version == "0.1.0"
end

@testitem "format: order validation rejects incomplete or unknown entries" tags=[:format, :fast] setup=[FormatSetup] begin
    cell = Cell("x = 1"; sheet="t.jl")
    sheet = Sourcebooks.SheetFile("t.jl"; cells=[cell], display_order=UUID[])
    @test_throws ArgumentError Sourcebooks.format_sheet(sheet)

    project = Sourcebooks.ProjectFile("Project";
        includes=["inputs.jl"],
        sheet_order=["summary.jl"],
    )
    @test_throws ArgumentError Sourcebooks.format_project(project)
    @test_throws ArgumentError Sourcebooks.parse_project("""
    module Project
    include("inputs.jl")
    end

    # ╔═╡ Sheet order:
    # ╠═summary.jl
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

@testitem "format: writers create files that parse back" tags=[:format, :fast] setup=[FormatSetup] begin
    source = Sourcebooks.read_project_files(EXAMPLE_ROOT)

    mktempdir() do root
        write(joinpath(root, "Project.toml"), "name = \"ReactiveProject\"\n")
        Sourcebooks.write_project_files(source, root)

        reloaded = Sourcebooks.read_project_files(root)
        @test reloaded.project == source.project
        @test reloaded.sheets == source.sheets
    end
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

@testitem "format: sheet files use the Sourcebooks header" tags=[:format, :fast] setup=[FormatSetup] begin
    sheet = Sourcebooks.SheetFile("header.jl";
        cells=[Cell("x = 1"; sheet="header.jl")])
    text = Sourcebooks.format_sheet(sheet)

    header = "### A Sourcebooks.jl sheet ###\n# v$(Sourcebooks.SOURCEBOOKS_VERSION)\n"
    @test startswith(text, header)

    old_header = replace(text,
        "### A Sourcebooks.jl sheet ###" => "### A Pluto.jl notebook ###")
    err = try
        Sourcebooks.parse_sheet(old_header; name="old.jl")
        nothing
    catch caught
        caught
    end
    @test err isa ArgumentError
    @test occursin("not a Sourcebooks.jl sheet", sprint(showerror, err))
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
