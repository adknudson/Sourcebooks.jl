# Test items for the package_parity area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=package_parity julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'

@testsnippet PackageParitySetup begin
    using UUIDs
    using TOML
    using Sourcebooks

    const PARITY_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")

    const PARITY_HELPER_ID = UUID("20000000-0000-4000-8000-000000000001")
    const PARITY_LEFT_SUM_ID = UUID("20000000-0000-4000-8000-000000000002")
    const PARITY_RIGHT_SUM_ID = UUID("20000000-0000-4000-8000-000000000003")
    const PARITY_TOTAL_ID = UUID("20000000-0000-4000-8000-000000000004")
    const PARITY_TABLE_ID = UUID("30000000-0000-4000-8000-000000000001")
    const PARITY_HEADLINE_ID = UUID("30000000-0000-4000-8000-000000000002")

    """
        copy_example_project()

    Copy the example package into a fresh temporary directory and return its root.
    """
    function copy_example_project()
        root = mktempdir()
        for entry in readdir(PARITY_EXAMPLE_ROOT)
            cp(joinpath(PARITY_EXAMPLE_ROOT, entry), joinpath(root, entry); force=true)
        end
        return root
    end

    function plain_value(mod::Module, name::Symbol)
        return Base.invokelatest(getproperty, mod, name)
    end

    """
        write_temp_project(sheets; name)

    Write a throwaway project under a fresh temporary directory and return its root.
    """
    function write_temp_project(sheets::Vector{Sourcebooks.SheetFile}; name="ParityTemp")
        root = mktempdir()
        project = Sourcebooks.ProjectFile(name;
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

@testitem "package_parity: saved files load in plain Julia after tab and cell moves" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    root = copy_example_project()
    entry = joinpath(root, "src", "ReactiveProject.jl")
    project = Sourcebooks.read_project_file(entry)
    Sourcebooks.write_project_file(entry, Sourcebooks.project_with(project;
        includes=reverse(project.includes)))
    calculations_path = joinpath(root, "src", "calculations.jl")
    calculations = Sourcebooks.read_sheet_file(calculations_path)
    pushfirst!(calculations.cells, pop!(calculations.cells))
    Sourcebooks.write_sheet_file(calculations_path, calculations)
    s = open_project(root)

    move_sheet!(s, "inputs.jl", 1)
    move_cell!(s, PARITY_TOTAL_ID, 2)
    move_cell!(s, PARITY_HEADLINE_ID, 2)

    tabs = inspect(s).sheets
    @test tabs == ["inputs.jl", "summary.jl", "calculations.jl"]
    @test save_project(s) === s
    @test inspect(s).stats.cells_evaluated == 0

    saved = Sourcebooks.read_project_file(entry)
    @test saved.includes == ["inputs.jl", "calculations.jl", "summary.jl"]
    @test saved.sheet_order == tabs

    calculations = Sourcebooks.read_sheet_file(calculations_path)
    ranks = Dict(cell.id => rank for (rank, cell) in enumerate(calculations.cells))
    @test ranks[PARITY_HELPER_ID] < ranks[PARITY_LEFT_SUM_ID] < ranks[PARITY_TOTAL_ID]
    @test ranks[PARITY_RIGHT_SUM_ID] < ranks[PARITY_TOTAL_ID]
    @test calculations.display_order == [
        PARITY_LEFT_SUM_ID, PARITY_TOTAL_ID, PARITY_RIGHT_SUM_ID, PARITY_HELPER_ID,
        UUID("20000000-0000-4000-8000-000000000005"),
        UUID("79b3ba9d-6aa3-44f4-8f25-53d51bbda5a1"),
    ]

    summary = Sourcebooks.read_sheet_file(joinpath(root, "src", "summary.jl"))
    @test summary.display_order == [PARITY_TABLE_ID, PARITY_HEADLINE_ID]

    plain = Base.include(Module(:PlainParity), entry)
    for (name, _) in inspect(s).symbols
        expected = value(s, name)
        actual = plain_value(plain, name)
        if expected isa Function
            @test nameof(actual) == nameof(expected)
        else
            @test actual == expected
        end
    end
    @test Base.invokelatest(plain_value(plain, :weighted_sum), [2, 3], 1) == 5

    reopened = open_project(root)
    @test inspect(reopened).status === :ready
    @test inspect(reopened).sheets == tabs
    for name in tabs
        @test Sourcebooks.same_sheet_cells(reopened.sheets, name).display_order ==
              Sourcebooks.same_sheet_cells(s.sheets, name).display_order
    end
    @test value(reopened, :left_sum) == value(s, :left_sum) == 5
    @test value(reopened, :right_sum) == value(s, :right_sum) == 12
    @test value(reopened, :total) == value(s, :total) == 17
    @test value(reopened, :headline) == value(s, :headline) ==
          "Total across branches: 17"
end

@testitem "package_parity: rename preserves sheet order and updates file locations" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="ParityRename")
        add_cell!(s, "sheet1.jl", "base_value = 9")
        add_sheet!(s, "report.jl"; kind=:summary, index=1)
        location = Cell("report_path = (@__FILE__, @__DIR__, base_value)";
            layer=:summary, folded=true)
        dependent = Cell("report_location = join(report_path[1:2], \" | \")"; layer=:summary)
        add_cell!(s, "report.jl", location)
        add_sheet!(s, "details.jl"; kind=:summary)
        add_cell!(s, "details.jl", dependent)
        add_cell!(s, "report.jl", "headline = \"Report\""; index=1)
        original_order = Sourcebooks.same_sheet_cells(s.sheets, "report.jl").display_order
        save_project(s)

        src = joinpath(root, "src")
        old_path = joinpath(src, "report.jl")
        new_path = joinpath(src, "reports", "overview.jl")
        unrelated = joinpath(src, "manual.jl")
        write(unrelated, "manual code")
        @test value(s, :report_path) == (old_path, src, 9)
        @test_throws ArgumentError rename_sheet!(s, "missing.jl", "overview")
        for invalid in ("", "../overview", "sheet1", "ParityRename", "sheet1.jl/nested", "manual")
            @test_throws ArgumentError rename_sheet!(s, "report.jl", invalid)
        end
        @test rename_sheet!(s, "report.jl", "report") === s
        @test inspect(s).sheets == ["report.jl", "sheet1.jl", "details.jl"]

        @test rename_sheet!(s, "report.jl", "reports/overview") === s
        @test inspect(s).sheets == ["reports/overview.jl", "sheet1.jl", "details.jl"]
        @test inspect(s).sheet_kinds["reports/overview.jl"] === :summary
        @test inspect(s, location.id).sheet == "reports/overview.jl"
        @test Sourcebooks.get_cell(s, location.id).folded
        @test Sourcebooks.same_sheet_cells(s.sheets, "reports/overview.jl").display_order == original_order
        @test inspect(s).stats.cells_evaluated == 3
        @test value(s, :report_path) == (new_path, dirname(new_path), 9)
        @test value(s, :report_location) == "$new_path | $(dirname(new_path))"
        @test isfile(old_path)

        mktempdir() do export_root
            save_project(s, export_root)
            @test isfile(old_path)
            @test isfile(joinpath(export_root, "src", "reports", "overview.jl"))
        end

        obstruction = mkpath(new_path)
        entry = joinpath(src, "ParityRename.jl")
        @test_throws ArgumentError save_project(s)
        @test "report.jl" in Sourcebooks.read_project_file(entry).includes
        @test isfile(old_path)
        rm(obstruction)

        save_project(s, root * "/")
        @test !ispath(old_path)
        @test read(unrelated, String) == "manual code"
        @test Sourcebooks.read_sheet_file(new_path).display_order == original_order
        plain = Base.include(Module(:PlainRename), entry)
        reopened = open_project(root)
        @test inspect(reopened).sheets == inspect(s).sheets
        @test plain_value(plain, :report_path) == value(reopened, :report_path) == value(s, :report_path)
        @test plain_value(plain, :report_location) == value(reopened, :report_location)
    end
end

@testitem "package_parity: save removes deleted sheets and keeps reused paths" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="ParityCleanup")
        add_sheet!(s, "remove.jl")
        save_project(s)
        rename_sheet!(s, "sheet1.jl", "temporary")
        rename_sheet!(s, "temporary.jl", "sheet1")
        delete_sheet!(s, "remove.jl")
        @test isfile(joinpath(root, "src", "remove.jl"))
        save_project(s)
        @test !ispath(joinpath(root, "src", "remove.jl"))
        @test !ispath(joinpath(root, "src", "temporary.jl"))
        @test inspect(open_project(root)).sheets == ["sheet1.jl"]
    end
end

@testitem "package_parity: edits that move a function read to load time reorder saved sheets" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    helper = Cell("read_input() = input; snapshot = 0")
    sheets = [
        Sourcebooks.SheetFile("calculations.jl"; cells=[helper]),
        Sourcebooks.SheetFile("inputs.jl"; cells=[Cell("input = 7")]),
    ]
    root = write_temp_project(sheets; name="ParityLoadTime")
    s = open_project(root)
    entry = joinpath(root, "src", "ParityLoadTime.jl")
    @test Sourcebooks.read_project_file(entry).includes == ["calculations.jl", "inputs.jl"]

    update_cell!(s, helper.id, "read_input() = 0; snapshot = input")
    @test value(s, :snapshot) == 7

    save_project(s)
    @test Sourcebooks.read_project_file(entry).includes == ["inputs.jl", "calculations.jl"]
    plain = Base.include(Module(:PlainLoadTime), entry)
    @test plain_value(plain, :snapshot) == value(s, :snapshot)
end

@testitem "package_parity: disabled and static-error cells save as comments" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    root = mktempdir()
    s = new_project(root; name="ParityPartial")
    add_sheet!(s, "summary.jl"; kind=:summary)

    good = Cell("good_value = 7")
    hidden = Cell("hidden_value = 1"; disabled=true)
    summary = Cell("summary_value = 3"; layer=:summary)
    forbidden = Cell("forbidden_value = summary_value")
    blocked = Cell("blocked_value = forbidden_value")
    add_cell!(s, "sheet1.jl", good)
    add_cell!(s, "sheet1.jl", hidden)
    add_cell!(s, "summary.jl", summary)
    add_cell!(s, "sheet1.jl", forbidden)
    add_cell!(s, "sheet1.jl", blocked)
    @test inspect(s, forbidden.id).status === :error
    @test inspect(s, blocked.id).status === :blocked
    @test inspect(s, hidden.id).status === :disabled

    save_project(s)
    text = read(joinpath(root, "src", "sheet1.jl"), String)
    @test count("#=╠═╡", text) == 3

    entry = joinpath(root, "src", "ParityPartial.jl")
    plain = Base.include(Module(:PlainPartial), entry)
    @test plain_value(plain, :good_value) == 7
    @test plain_value(plain, :summary_value) == 3
    @test !isdefined(plain, :hidden_value)
    @test !isdefined(plain, :forbidden_value)
    @test !isdefined(plain, :blocked_value)

    reopened = open_project(root)
    @test inspect(reopened, good.id).status === :ok
    @test inspect(reopened, hidden.id).status === :disabled
    @test inspect(reopened, forbidden.id).status === :error
    @test inspect(reopened, forbidden.id).error isa Sourcebooks.LayerError
    @test inspect(reopened, blocked.id).status === :blocked
end

@testitem "package_parity: a blocked destination preserves the previously saved project" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="ParityRetry")
        original = Cell("saved_value = 1")
        add_cell!(s, "sheet1.jl", original)
        save_project(s)

        src = joinpath(root, "src")
        entry = joinpath(src, "ParityRetry.jl")
        sheet_path = joinpath(src, "sheet1.jl")
        old_entry = read(entry, String)
        old_sheet = read(sheet_path, String)

        update_cell!(s, original.id, "saved_value = 2")
        add_sheet!(s, "notes.jl")
        obstruction = mkdir(joinpath(src, "notes.jl"))

        @test_throws ArgumentError save_project(s)
        @test read(entry, String) == old_entry
        @test read(sheet_path, String) == old_sheet

        rm(obstruction)
        @test save_project(s) === s
        reopened = open_project(root)
        @test inspect(reopened).sheets == ["sheet1.jl", "notes.jl"]
        @test value(reopened, :saved_value) == 2
    end
end

@testitem "package_parity: commented cells preserve unmatched block comment delimiters" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="ParityDrafts")
        disabled = Cell("opening = \"#=\"\nclosing = \"=#=#\""; disabled=true)
        draft = Cell("#= unfinished comment\nvalue = 12")
        add_cell!(s, disabled)
        add_cell!(s, draft)
        @test inspect(s, draft.id).error isa CellParseError

        @test save_project(s) === s
        plain = Base.include(Module(:PlainDrafts), joinpath(root, "src", "ParityDrafts.jl"))
        @test !isdefined(plain, :opening)
        @test !isdefined(plain, :closing)

        reopened = open_project(root)
        @test inspect(reopened, disabled.id).code == disabled.code
        @test inspect(reopened, disabled.id).status === :disabled
        @test inspect(reopened, draft.id).code == draft.code
        @test inspect(reopened, draft.id).error isa CellParseError
    end
end

@testitem "package_parity: a footer marker inside cell code stays in the cell" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="ParityMarkers")
        cell = Cell("label = \"\"\"\n# ╔═╡ Cell order:\n\"\"\"")
        add_cell!(s, cell)
        save_project(s)

        reopened = open_project(root)
        @test inspect(reopened, cell.id).code == cell.code
        @test value(reopened, :label) == value(s, :label)
    end
end

@testitem "package_parity: empty and populated summary sheets persist their kind across saves" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="ParityKinds")
        add_cell!(s, "sheet1.jl", "base_value = 9")
        add_sheet!(s, "empty_report.jl"; kind=:summary)
        add_sheet!(s, "filled_report.jl"; kind=:summary)
        add_cell!(s, "filled_report.jl", "banner = \"value=\$(base_value)\"")

        save_project(s)

        plain = Base.include(Module(:PlainKinds), joinpath(root, "src", "ParityKinds.jl"))
        @test plain_value(plain, :banner) == "value=9"

        reopened = open_project(root)
        @test inspect(reopened).sheet_kinds == Dict(
            "sheet1.jl" => :calculation,
            "empty_report.jl" => :summary,
            "filled_report.jl" => :summary,
        )
        @test value(reopened, :banner) == "value=9"
    end
end

@testitem "package_parity: inline test items live in calculation cells" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    s = open_project(PARITY_EXAMPLE_ROOT)
    test_cells = [cell for cell in Sourcebooks.ordered_cells(s) if occursin("@testitem", cell.code)]
    @test length(test_cells) == 2
    cell = only(filter(entry -> occursin("workbook values", entry.code), test_cells))
    @test cell.layer === :calculation
    @test inspect(s, cell.id).status === :ok
    @test value(s, cell.id) === nothing
    @test isempty(s.topology.topology.nodes[cell].references)
end
