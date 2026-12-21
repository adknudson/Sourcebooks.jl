# Test items for the planning area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=planning julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'

@testsnippet PlanningSetup begin
    using UUIDs
    using Sourcebooks

    const PLANNING_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")
    const PLANNING_WEIGHT_ID = UUID("10000000-0000-4000-8000-000000000003")
    const PLANNING_LEFT_SUM_ID = UUID("20000000-0000-4000-8000-000000000002")
    const PLANNING_RIGHT_SUM_ID = UUID("20000000-0000-4000-8000-000000000003")
    const PLANNING_TOTAL_ID = UUID("20000000-0000-4000-8000-000000000004")
    const PLANNING_TABLE_ID = UUID("30000000-0000-4000-8000-000000000001")
    const PLANNING_HEADLINE_ID = UUID("30000000-0000-4000-8000-000000000002")
    const PLANNING_REPORT_ID = UUID("30000000-0000-4000-8000-000000000003")

    function planning_edited_cell(cell::Cell; code::AbstractString=cell.code,
        disabled::Bool=cell.disabled,
    )
        return Cell(code; id=cell.id, sheet=cell.sheet, layer=cell.layer,
            folded=cell.folded, disabled=disabled, metadata=copy(cell.metadata))
    end

    function planning_replace_cell(s::Session, cell::Cell)
        return Sourcebooks.SheetFile[
            Sourcebooks.SheetFile(file.name; version=file.version, kind=file.kind,
                cells=Cell[other.id == cell.id ? cell : other for other in file.cells],
                display_order=copy(file.display_order))
            for file in s.sheets
        ]
    end

    function planning_without_cell(s::Session, id::UUID)
        return Sourcebooks.SheetFile[
            Sourcebooks.SheetFile(file.name; version=file.version, kind=file.kind,
                cells=Cell[cell for cell in file.cells if cell.id != id],
                display_order=UUID[other for other in file.display_order if other != id])
            for file in s.sheets
        ]
    end
end

@testitem "planning: weight edit schedules dependents and clears their bindings" tags=[:planning, :fast] setup=[PlanningSetup] begin
    s = open_project(PLANNING_EXAMPLE_ROOT)
    weight = Sourcebooks.get_cell(s, PLANNING_WEIGHT_ID)
    edited = planning_edited_cell(weight; code="weight = 2")
    plan = Sourcebooks.plan_change(s; sheets=planning_replace_cell(s, edited))

    affected = Set((
        PLANNING_WEIGHT_ID, PLANNING_LEFT_SUM_ID, PLANNING_TOTAL_ID,
        PLANNING_TABLE_ID, PLANNING_HEADLINE_ID, PLANNING_REPORT_ID,
    ))
    @test plan.affected == affected
    @test plan.execution.workspace === :reuse
    @test plan.execution.clear_symbols ==
          Set((:weight, :left_sum, :total, :summary_table, :headline, :report))
    @test plan.execution.clear_methods == affected
    @test plan.execution.clear_docstrings == affected

    order = [cell.id for cell in plan.execution.rerun]
    @test Set(order) == affected
    @test findfirst(==(PLANNING_WEIGHT_ID), order) < findfirst(==(PLANNING_LEFT_SUM_ID), order) <
          findfirst(==(PLANNING_TOTAL_ID), order)
    @test findfirst(==(PLANNING_TOTAL_ID), order) <
          findfirst(==(PLANNING_TABLE_ID), order)
    @test findfirst(==(PLANNING_TOTAL_ID), order) <
          findfirst(==(PLANNING_REPORT_ID), order)
    @test !haskey(plan.outputs, PLANNING_WEIGHT_ID)

    # Planning must leave the live session and its workspace untouched.
    @test Sourcebooks.get_cell(s, PLANNING_WEIGHT_ID).code == "weight = 1"
    @test value(s, :total) == 17
end

@testitem "planning: formatting-only edit runs no cells" tags=[:planning, :fast] setup=[PlanningSetup] begin
    s = open_project(PLANNING_EXAMPLE_ROOT)
    weight = Sourcebooks.get_cell(s, PLANNING_WEIGHT_ID)
    edited = planning_edited_cell(weight; code="weight=1")
    plan = Sourcebooks.plan_change(s; sheets=planning_replace_cell(s, edited))

    @test PLANNING_WEIGHT_ID in plan.changed
    @test isempty(plan.affected)
    @test plan.execution.workspace === :none
    @test isempty(plan.execution.rerun)
    @test isempty(plan.execution.clear_symbols)
    @test plan.execution.clear_methods == Set{UUID}()
end

@testitem "planning: deleting a cell clears stale bindings and reruns dependents" tags=[:planning, :fast] setup=[PlanningSetup] begin
    s = open_project(PLANNING_EXAMPLE_ROOT)
    plan = Sourcebooks.plan_change(s;
        sheets=planning_without_cell(s, PLANNING_WEIGHT_ID),
        seeds=Set{UUID}((PLANNING_WEIGHT_ID,)),
    )

    @test PLANNING_WEIGHT_ID in plan.affected
    @test PLANNING_LEFT_SUM_ID in plan.affected
    @test PLANNING_TOTAL_ID in plan.affected
    @test PLANNING_TABLE_ID in plan.affected
    @test PLANNING_HEADLINE_ID in plan.affected
    @test !(PLANNING_RIGHT_SUM_ID in plan.affected)
    @test :weight in plan.execution.clear_symbols
    @test :left_sum in plan.execution.clear_symbols
    @test !(:right_sum in plan.execution.clear_symbols)

    rerun = Set(cell.id for cell in plan.execution.rerun)
    @test !(PLANNING_WEIGHT_ID in rerun)
    @test PLANNING_LEFT_SUM_ID in rerun
    @test plan.execution.workspace === :reuse
end

@testitem "planning: import change replaces the workspace and reruns every cell" tags=[:planning, :fast] setup=[PlanningSetup] begin
    s = open_project(PLANNING_EXAMPLE_ROOT)
    project = Sourcebooks.project_with(s.project; imports=["using TOML", "using Dates"])
    plan = Sourcebooks.plan_change(s; project, reimport=true)

    @test plan.execution.workspace === :replace
    @test plan.affected == Set(keys(s.cells))
    @test isempty(plan.execution.clear_symbols)
    @test isempty(plan.execution.clear_docstrings)
    @test plan.execution.clear_methods == Set(keys(s.cells))
    @test length(plan.execution.rerun) == length(s.cells)
end

@testitem "planning: layer errors stay blocked in the plan" tags=[:planning, :fast] setup=[PlanningSetup] begin
    s = open_project(PLANNING_EXAMPLE_ROOT)
    left_sum = Sourcebooks.get_cell(s, PLANNING_LEFT_SUM_ID)
    edited = planning_edited_cell(left_sum; code="left_sum = headline")
    plan = Sourcebooks.plan_change(s; sheets=planning_replace_cell(s, edited))

    @test plan.statuses[PLANNING_LEFT_SUM_ID] === :error
    @test plan.diagnostics[PLANNING_LEFT_SUM_ID] isa LayerError
    @test plan.statuses[PLANNING_TOTAL_ID] === :blocked
    @test plan.statuses[PLANNING_TABLE_ID] === :blocked
    @test plan.statuses[PLANNING_HEADLINE_ID] === :blocked

    rerun = Set(cell.id for cell in plan.execution.rerun)
    @test !(PLANNING_LEFT_SUM_ID in rerun)
    @test !(PLANNING_TOTAL_ID in rerun)
    @test !(PLANNING_TABLE_ID in rerun)
    @test !(PLANNING_HEADLINE_ID in rerun)
end

@testitem "planning: disabling a cell skips it and reruns dependents" tags=[:planning, :fast] setup=[PlanningSetup] begin
    s = open_project(PLANNING_EXAMPLE_ROOT)
    weight = Sourcebooks.get_cell(s, PLANNING_WEIGHT_ID)
    disabled = planning_edited_cell(weight; disabled=true)
    plan = Sourcebooks.plan_change(s; sheets=planning_replace_cell(s, disabled))

    @test plan.statuses[PLANNING_WEIGHT_ID] === :disabled
    @test :weight in plan.execution.clear_symbols
    rerun = Set(cell.id for cell in plan.execution.rerun)
    @test !(PLANNING_WEIGHT_ID in rerun)
    @test PLANNING_LEFT_SUM_ID in rerun
    @test PLANNING_TOTAL_ID in rerun
end
