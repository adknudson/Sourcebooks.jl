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
    const PARITY_REPORT_ID = UUID("30000000-0000-4000-8000-000000000003")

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

@testitem "package_parity: saved files load in plain Julia after cell moves" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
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

    move_cell!(s, PARITY_TOTAL_ID, 2)
    move_cell!(s, PARITY_HEADLINE_ID, 2)

    tabs = inspect(s).sheets
    @test tabs == [
        "notes/methodology.jl",
        "model/shares.jl",
        "inputs.jl",
        "calculations.jl",
        "reports/summary.jl",
    ]
    @test save_project(s) === s
    @test inspect(s).stats.cells_evaluated == 0

    saved = Sourcebooks.read_project_file(entry)
    @test saved.includes == tabs

    calculations = Sourcebooks.read_sheet_file(calculations_path)
    ranks = Dict(cell.id => rank for (rank, cell) in enumerate(calculations.cells))
    @test ranks[PARITY_HELPER_ID] < ranks[PARITY_LEFT_SUM_ID] < ranks[PARITY_TOTAL_ID]
    @test ranks[PARITY_RIGHT_SUM_ID] < ranks[PARITY_TOTAL_ID]
    @test calculations.display_order == [
        PARITY_LEFT_SUM_ID, PARITY_TOTAL_ID, PARITY_RIGHT_SUM_ID, PARITY_HELPER_ID,
    ]

    summary = Sourcebooks.read_sheet_file(
        joinpath(root, "src", "reports", "summary.jl"))
    @test summary.display_order == [
        PARITY_REPORT_ID, PARITY_HEADLINE_ID, PARITY_TABLE_ID,
    ]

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

@testitem "package_parity: rename preserves include order and updates file locations" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="ParityRename")
        add_cell!(s, "sheet1.jl", "base_value = 9")
        add_sheet!(s, "report.jl"; kind=:summary)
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
        @test inspect(s).sheets == ["sheet1.jl", "report.jl", "details.jl"]

        @test rename_sheet!(s, "report.jl", "reports/overview") === s
        @test inspect(s).sheets == ["sheet1.jl", "reports/overview.jl", "details.jl"]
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

@testitem "package_parity: empty solution folders persist on disk" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="FolderProject")
        add_cell!(s, "sheet1.jl", "base_value = 1")
        add_folder!(s, "empty")
        add_folder!(s, "reports/2026")
        @test inspect(s).stats.cells_evaluated == 0
        @test "empty" in s.project.folders
        @test "reports" in s.project.folders
        @test "reports/2026" in s.project.folders
        @test_throws ArgumentError add_folder!(s, "empty")
        @test_throws ArgumentError add_folder!(s, "../outside")

        save_project(s)
        @test isdir(joinpath(root, "src", "empty"))
        @test isdir(joinpath(root, "src", "reports", "2026"))
        entry = joinpath(root, "src", "FolderProject.jl")
        saved = Sourcebooks.read_project_file(entry)
        @test "empty" in saved.folders
        @test "reports/2026" in saved.folders

        reopened = open_project(root)
        @test "empty" in reopened.project.folders
        @test "reports/2026" in reopened.project.folders
        add_sheet!(reopened, "reports/2026/new.jl"; kind=:summary)
        @test_throws ArgumentError delete_folder!(reopened, "reports")
        @test_throws ArgumentError delete_folder!(reopened, "reports/2026")

        # Moving the last sheet out keeps the folder as an empty folder.
        rename_sheet!(reopened, "reports/2026/new.jl", "new.jl")
        save_project(reopened)
        @test !ispath(joinpath(root, "src", "reports", "2026", "new.jl"))
        @test isdir(joinpath(root, "src", "reports", "2026"))
        @test "reports/2026" in Sourcebooks.read_project_file(entry).folders

        delete_folder!(reopened, "empty")
        save_project(reopened)
        @test !ispath(joinpath(root, "src", "empty"))
        @test !("empty" in Sourcebooks.read_project_file(entry).folders)
    end
end

@testitem "package_parity: deleting a non-empty folder deletes its sheets" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="DeleteFolderProject")
        add_cell!(s, "sheet1.jl", "base_value = 9")
        add_folder!(s, "reports")
        add_sheet!(s, "reports/leaf.jl")
        leaf_id = UUID("84000000-0000-4000-8000-000000000001")
        add_cell!(s, "reports/leaf.jl", "leaf_value = base_value + 1"; id=leaf_id)
        add_sheet!(s, "after.jl")
        after_id = UUID("84000000-0000-4000-8000-000000000002")
        add_cell!(s, "after.jl", "after_value = leaf_value + 1"; id=after_id)
        save_project(s)
        @test value(s, :leaf_value) == 10
        @test value(s, :after_value) == 11

        @test_throws ArgumentError delete_folder!(s, "reports")
        @test isfile(joinpath(root, "src", "reports", "leaf.jl"))
        @test value(s, :leaf_value) == 10

        delete_folder!(s, "reports"; recursive=true)
        @test !("reports" in s.project.folders)
        @test !haskey(s.cells, leaf_id)
        @test !isdefined(s.workspace, :leaf_value)
        @test inspect(s, after_id).status === :error
        @test inspect(s, after_id).error isa UndefVarError
        save_project(s)
        @test !ispath(joinpath(root, "src", "reports"))
        @test !("reports" in Sourcebooks.read_project_file(
            joinpath(root, "src", "DeleteFolderProject.jl")).folders)
        reopened = open_project(root)
        @test inspect(reopened).sheets == ["sheet1.jl", "after.jl"]
    end
end

@testitem "package_parity: batch solution moves and deletes are atomic" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="BatchSolutionProject")
        add_folder!(s, "reports")
        add_folder!(s, "reports/2026")
        add_folder!(s, "archive")
        add_sheet!(s, "reports/2026/a.jl")
        add_sheet!(s, "reports/b.jl")
        add_sheet!(s, "other.jl")
        add_cell!(s, "reports/2026/a.jl", "report_value = 4")
        add_cell!(s, "other.jl", "other_value = report_value + 1")
        add_cell!(s, "sheet1.jl", "dependent_value = report_value + 2")
        save_project(s)
        @test value(s, :other_value) == 5
        @test value(s, :dependent_value) == 6

        sheets_before = inspect(s).sheets
        @test_throws ArgumentError Sourcebooks.move_solution_items!(s;
            folders=["reports"], folder="reports/2026")
        @test inspect(s).sheets == sheets_before
        @test isfile(joinpath(root, "src", "reports", "2026", "a.jl"))

        moved_folder = Sourcebooks.move_solution_items!(s;
            folders=["reports/2026"], folder="archive")
        @test moved_folder == Dict("reports/2026/a.jl" => "archive/2026/a.jl")
        @test "archive/2026/a.jl" in inspect(s).sheets
        @test !("reports/2026/a.jl" in inspect(s).sheets)
        @test "archive/2026" in s.project.folders
        @test !("reports/2026" in s.project.folders)
        @test value(s, :other_value) == 5
        @test value(s, :dependent_value) == 6

        moved_sheets = Sourcebooks.session_action!(s, "move_solution_items", Dict(
            "sheets" => ["reports/b.jl", "other.jl"],
            "folders" => String[],
            "folder" => "archive",
        ))
        @test moved_sheets["renamed"] == Dict(
            "reports/b.jl" => "archive/b.jl",
            "other.jl" => "archive/other.jl",
        )
        @test "archive/b.jl" in inspect(s).sheets
        @test "archive/other.jl" in inspect(s).sheets
        @test value(s, :other_value) == 5

        deleted = Sourcebooks.session_action!(s, "delete_solution_items", Dict(
            "sheets" => ["archive/other.jl"],
            "folders" => ["archive/2026"],
        ))
        @test sort(deleted["removed_sheets"]) == [
            "archive/2026/a.jl",
            "archive/other.jl",
        ]
        @test inspect(s).sheets == ["sheet1.jl", "archive/b.jl"]
        @test inspect(s).stats.cells_evaluated == 1
        dependent = only(filter(cell ->
            cell.code == "dependent_value = report_value + 2", inspect(s).cells))
        @test dependent.status === :error
        save_project(s)
        @test !ispath(joinpath(root, "src", "archive", "2026"))
        @test isfile(joinpath(root, "src", "archive", "b.jl"))
        @test !isfile(joinpath(root, "src", "archive", "other.jl"))
    end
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

@testitem "package_parity: folder duplication copies sheets and folders as disabled cells" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="DuplicateFolder")
        leaf_id = UUID("92000000-0000-4000-8000-000000000001")
        note_id = UUID("92000000-0000-4000-8000-000000000002")
        add_cell!(s, "sheet1.jl", "base_value = 9")
        add_sheet!(s, "reports/leaf.jl")
        add_sheet!(s, "reports/nested/notes.jl"; kind=:summary)
        add_cell!(s, "reports/leaf.jl",
            Cell("leaf_value = base_value + 1"; id=leaf_id, folded=true,
                metadata=Dict("title" => "Leaf")))
        add_cell!(s, "reports/nested/notes.jl",
            Cell("nested_value = 3"; id=note_id, layer=:summary))
        add_folder!(s, "reports/empty/deep")

        duplicate_folder!(s, "reports", "copies/reports_copy")
        @test inspect(s).stats.cells_evaluated == 0
        @test value(s, :base_value) == 9
        @test value(s, :leaf_value) == 10
        @test value(s, :nested_value) == 3
        @test "copies/reports_copy/leaf.jl" in s.project.includes
        @test "copies/reports_copy/nested/notes.jl" in s.project.includes
        for folder in ("copies/reports_copy", "copies/reports_copy/nested",
            "copies/reports_copy/empty", "copies/reports_copy/empty/deep")
            @test folder in s.project.folders
        end
        @test isempty(s.project.disabled_sheets)

        copied_leaf = Sourcebooks.same_sheet_cells(s.sheets, "copies/reports_copy/leaf.jl")
        @test copied_leaf.kind === :calculation
        copied_cell = only(copied_leaf.cells)
        @test copied_cell.id != leaf_id
        @test copied_cell.disabled
        @test copied_cell.folded
        @test copied_cell.metadata == Dict("title" => "Leaf")
        @test inspect(s, copied_cell.id).status === :disabled
        copied_note = only(Sourcebooks.same_sheet_cells(
            s.sheets, "copies/reports_copy/nested/notes.jl").cells)
        @test copied_note.layer === :summary
        @test copied_note.disabled

        update_cell!(s, copied_cell.id, "copy_only_value = 123")
        save_project(s)
        entry = joinpath(root, "src", "DuplicateFolder.jl")
        @test occursin("include(\"copies/reports_copy/leaf.jl\")", read(entry, String))
        @test isfile(joinpath(root, "src", "copies", "reports_copy", "leaf.jl"))
        copied_text = read(joinpath(root, "src", "copies", "reports_copy", "leaf.jl"), String)
        @test occursin("#=╠═╡", copied_text)
        plain = Base.include(Module(:PlainDuplicateFolder), entry)
        @test plain_value(plain, :base_value) == 9
        @test plain_value(plain, :leaf_value) == 10
        @test plain_value(plain, :nested_value) == 3
        @test !isdefined(plain, :copy_only_value)

        reopened = open_project(root)
        @test "copies/reports_copy/leaf.jl" in inspect(reopened).sheets
        @test inspect(reopened, copied_cell.id).status === :disabled
        @test value(reopened, :leaf_value) == 10

        @test_throws ArgumentError duplicate_folder!(reopened, "reports", "reports")
        @test_throws ArgumentError duplicate_folder!(reopened, "reports", "reports/inside")
        @test_throws ArgumentError duplicate_folder!(reopened, "reports", "copies/reports_copy")
        @test_throws ArgumentError duplicate_folder!(reopened, "missing", "other")
        @test_throws ArgumentError Sourcebooks.session_action!(reopened,
            "duplicate_folder", Dict("name" => "reports", "new_name" => "copies/reports_copy"))
    end
end

@testitem "package_parity: disabled sheets save as commented includes" tags=[:package_parity, :fast] setup=[PackageParitySetup] begin
    mktempdir() do root
        s = new_project(root; name="ParityDisabledSheet")
        visible_id = UUID("91000000-0000-4000-8000-000000000001")
        hidden_id = UUID("91000000-0000-4000-8000-000000000002")
        add_sheet!(s, "scratch.jl")
        add_cell!(s, "sheet1.jl", Cell("visible_value = 7"; id=visible_id))
        add_cell!(s, "scratch.jl", Cell("hidden_value = 3"; id=hidden_id))
        set_sheet_disabled!(s, "scratch.jl")
        @test inspect(s, hidden_id).status === :disabled
        save_project(s)

        entry = joinpath(root, "src", "ParityDisabledSheet.jl")
        @test occursin("#= disabled include(\"scratch.jl\") =#", read(entry, String))
        @test isfile(joinpath(root, "src", "scratch.jl"))

        plain = Base.include(Module(:PlainDisabledSheet), entry)
        @test plain_value(plain, :visible_value) == 7
        @test !isdefined(plain, :hidden_value)

        reopened = open_project(root)
        @test reopened.project.disabled_sheets == Set(["scratch.jl"])
        @test inspect(reopened, visible_id).status === :ok
        @test inspect(reopened, hidden_id).status === :disabled
        @test value(reopened, :visible_value) == 7

        rename_sheet!(reopened, "scratch.jl", "archive/scratch.jl")
        @test reopened.project.disabled_sheets == Set(["archive/scratch.jl"])
        save_project(reopened)
        @test isfile(joinpath(root, "src", "archive", "scratch.jl"))
        @test !isfile(joinpath(root, "src", "scratch.jl"))
        @test occursin("#= disabled include(\"archive/scratch.jl\") =#", read(entry, String))

        moved = Sourcebooks.move_solution_items!(reopened;
            sheets=["archive/scratch.jl"], folder="moved")
        @test moved == Dict("archive/scratch.jl" => "moved/scratch.jl")
        @test reopened.project.disabled_sheets == Set(["moved/scratch.jl"])
        save_project(reopened)
        @test isfile(joinpath(root, "src", "moved", "scratch.jl"))
        @test !isfile(joinpath(root, "src", "archive", "scratch.jl"))

        delete_sheet!(reopened, "moved/scratch.jl")
        save_project(reopened)
        @test !isfile(joinpath(root, "src", "moved", "scratch.jl"))
        @test isempty(Sourcebooks.read_project_file(entry).disabled_sheets)
        @test Sourcebooks.read_project_file(entry).includes == ["sheet1.jl"]
    end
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
