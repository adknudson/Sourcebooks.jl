using Test
using UUIDs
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

@testset "package parity" begin
    @testset "saved files load in plain Julia after tab and cell moves" begin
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

    @testset "edits that move a function read to load time reorder saved sheets" begin
        mktempdir() do root
            helper = Cell("read_input() = input\nsnapshot = 0")
            sheets = [
                Sourcebooks.SheetFile("calculations.jl"; cells=[helper]),
                Sourcebooks.SheetFile("inputs.jl"; cells=[Cell("input = 7")]),
            ]
            s = new_project(root; name="ParityLoadTime", sheets)
            entry = joinpath(root, "src", "ParityLoadTime.jl")
            @test Sourcebooks.read_project_file(entry).includes == ["calculations.jl", "inputs.jl"]

            update_cell!(s, helper.id, "read_input() = 0\nsnapshot = input")
            @test value(s, :snapshot) == 7

            save_project(s)
            @test Sourcebooks.read_project_file(entry).includes == ["inputs.jl", "calculations.jl"]
            plain = Base.include(Module(:PlainLoadTime), entry)
            @test plain_value(plain, :snapshot) == value(s, :snapshot)
        end
    end

    @testset "disabled and static-error cells save as comments" begin
        root = mktempdir()
        s = new_project(root; name="ParityPartial", sheets=["main.jl"])
        add_sheet!(s, "summary.jl"; kind=:summary)

        good = Cell("good_value = 7"; layer=:define)
        hidden = Cell("hidden_value = 1"; disabled=true)
        summary = Cell("summary_value = 3"; layer=:summary)
        forbidden = Cell("forbidden_value = summary_value"; layer=:define)
        blocked = Cell("blocked_value = forbidden_value")
        add_cell!(s, "main.jl", good)
        add_cell!(s, "main.jl", hidden)
        add_cell!(s, "summary.jl", summary)
        add_cell!(s, "main.jl", forbidden)
        add_cell!(s, "main.jl", blocked)
        @test inspect(s, forbidden.id).status === :error
        @test inspect(s, blocked.id).status === :blocked
        @test inspect(s, hidden.id).status === :disabled

        save_project(s)
        text = read(joinpath(root, "src", "main.jl"), String)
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

    @testset "a blocked destination preserves the previously saved project" begin
        mktempdir() do root
            original = Cell("saved_value = 1")
            sheet = Sourcebooks.SheetFile("main.jl"; cells=[original])
            s = new_project(root; name="ParityRetry", sheets=[sheet])
            src = joinpath(root, "src")
            entry = joinpath(src, "ParityRetry.jl")
            main = joinpath(src, "main.jl")
            old_entry = read(entry, String)
            old_main = read(main, String)

            update_cell!(s, original.id, "saved_value = 2")
            add_sheet!(s, "notes.jl")
            obstruction = mkdir(joinpath(src, "notes.jl"))

            @test_throws ArgumentError save_project(s)
            @test read(entry, String) == old_entry
            @test read(main, String) == old_main

            rm(obstruction)
            @test save_project(s) === s
            reopened = open_project(root)
            @test inspect(reopened).sheets == ["main.jl", "notes.jl"]
            @test value(reopened, :saved_value) == 2
        end
    end

    @testset "commented cells preserve unmatched block comment delimiters" begin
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

    @testset "a footer marker inside cell code stays in the cell" begin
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

    @testset "empty and populated summary sheets persist their kind across saves" begin
        mktempdir() do root
            s = new_project(root; name="ParityKinds", sheets=["calc.jl"])
            add_cell!(s, "calc.jl", "base_value = 9"; layer=:define)
            add_sheet!(s, "empty_report.jl"; kind=:summary)
            add_sheet!(s, "filled_report.jl"; kind=:summary)
            add_cell!(s, "filled_report.jl", "banner = \"value=\$(base_value)\"")

            save_project(s)

            plain = Base.include(Module(:PlainKinds), joinpath(root, "src", "ParityKinds.jl"))
            @test plain_value(plain, :banner) == "value=9"

            reopened = open_project(root)
            @test inspect(reopened).sheet_kinds == Dict(
                "calc.jl" => :calculation,
                "empty_report.jl" => :summary,
                "filled_report.jl" => :summary,
            )
            @test value(reopened, :banner) == "value=9"
        end
    end
end
