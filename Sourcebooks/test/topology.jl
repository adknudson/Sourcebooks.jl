# Test items for the topology area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=topology julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet TopologySetup begin
    using UUIDs
    using PlutoDependencyExplorer
    using Sourcebooks

    const EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")

    const INPUT_LEFT_ID = UUID("10000000-0000-4000-8000-000000000001")
    const CALC_HELPER_ID = UUID("20000000-0000-4000-8000-000000000001")
    const CALC_TOTAL_ID = UUID("20000000-0000-4000-8000-000000000004")
    const SUMMARY_HEADLINE_ID = UUID("30000000-0000-4000-8000-000000000002")

end

@testitem "topology: previous analysis reuses unchanged cell nodes" tags=[:topology, :fast] setup=[TopologySetup] begin
    first_cell = Cell("cache_first = 1";
        id=UUID("70000000-0000-4000-8000-000000000001"), sheet="main.jl")
    second_cell = Cell("cache_second = cache_first + 1";
        id=UUID("70000000-0000-4000-8000-000000000002"), sheet="main.jl")
    before = analyze([first_cell, second_cell])
    before_node = before.topology.nodes[second_cell]

    changed_first = Cell("cache_first = 2"; id=first_cell.id, sheet="main.jl")
    after = analyze([changed_first, second_cell]; previous=before)
    @test after.topology.nodes[changed_first] !== before.topology.nodes[first_cell]
    @test after.topology.nodes[second_cell] === before_node
    @test after.analysis_cache[second_cell.id].node === before_node

    disabled_second = Cell(second_cell.code; id=second_cell.id, sheet="main.jl", disabled=true)
    third = analyze([changed_first, disabled_second]; previous=after)
    @test !haskey(third.analysis_cache, second_cell.id)
    @test haskey(third.analysis_cache, first_cell.id)
end

@testitem "topology: example project analyzes clean" tags=[:topology, :fast] setup=[TopologySetup] begin
    source = Sourcebooks.read_project_files(EXAMPLE_ROOT)
    topo = analyze(source)

    @test topo.statuses[INPUT_LEFT_ID] == :ok
    @test topo.statuses[CALC_HELPER_ID] == :ok
    @test topo.statuses[CALC_TOTAL_ID] == :ok
    @test topo.statuses[SUMMARY_HEADLINE_ID] == :ok
    @test length(topo.statuses) == 9
    @test all(==(:ok), values(topo.statuses))
    @test isempty(topo.diagnostics)

    @test topo.include_order == ["inputs.jl", "calculations.jl", "summary.jl"]
    @test topo.sheet_order == source.project.sheet_order

    positions = Dict{UUID,Int}(cell.id => i for (i, cell) in enumerate(topo.execution_order))
    @test length(positions) == 9
    @test positions[CALC_HELPER_ID] < positions[CALC_TOTAL_ID]
    @test positions[INPUT_LEFT_ID] < positions[CALC_TOTAL_ID]
    @test positions[CALC_TOTAL_ID] < positions[SUMMARY_HEADLINE_ID]

    @test topo.topology isa PlutoDependencyExplorer.NotebookTopology
    @test length(topo.topology.cell_order) == 9
end

@testitem "topology: out-of-order tabs and cells sort into valid orders" tags=[:topology, :fast] setup=[TopologySetup] begin
    sheet_a = Sourcebooks.SheetFile("a.jl"; cells=[
        Cell("first_value = 1"; id=UUID("50000000-0000-4000-8000-000000000001"), sheet="a.jl"),
    ])
    sheet_b = Sourcebooks.SheetFile("b.jl"; cells=[
        Cell("second_value = helper_value + 1"; id=UUID("51000000-0000-4000-8000-000000000001"), sheet="b.jl"),
        Cell("helper_value = 1"; id=UUID("51000000-0000-4000-8000-000000000002"), sheet="b.jl"),
    ])
    sheet_c = Sourcebooks.SheetFile("c.jl"; cells=[
        Cell("third_value = second_value"; id=UUID("52000000-0000-4000-8000-000000000001"), sheet="c.jl"),
    ])

    source = Sourcebooks.ProjectSource(
        "synthetic",
        Sourcebooks.ProjectFile("Synthetic"; includes=["c.jl", "b.jl", "a.jl"]),
        [sheet_c, sheet_b, sheet_a],
    )
    topo = analyze(source)

    @test topo.include_order == ["b.jl", "c.jl", "a.jl"]
    @test topo.sheet_order == ["c.jl", "b.jl", "a.jl"]
    @test isempty(topo.diagnostics)

    executed = [cell.id for cell in topo.execution_order]
    @test executed == [
        UUID("51000000-0000-4000-8000-000000000002"),
        UUID("51000000-0000-4000-8000-000000000001"),
        UUID("52000000-0000-4000-8000-000000000001"),
        UUID("50000000-0000-4000-8000-000000000001"),
    ]
end

@testitem "topology: a define cell cannot read a summary value" tags=[:topology, :fast] setup=[TopologySetup] begin
    summary = Cell("headline_value = total_value"; id=UUID("60000000-0000-4000-8000-000000000001"), sheet="layers.jl", layer=:summary)
    shared = Cell("total_value = 41 + 1"; id=UUID("60000000-0000-4000-8000-000000000002"), sheet="layers.jl")
    bad = Cell("flag_value = headline_value"; id=UUID("60000000-0000-4000-8000-000000000003"), sheet="layers.jl")
    dependent = Cell("count_value = flag_value + 1"; id=UUID("60000000-0000-4000-8000-000000000004"), sheet="layers.jl")

    topo = analyze([bad, dependent, summary, shared])

    @test topo.statuses[bad.id] == :error
    diagnosis = topo.diagnostics[bad.id]
    @test diagnosis isa LayerError
    @test diagnosis.cell == bad
    @test diagnosis.symbols == [:headline_value]

    @test topo.statuses[dependent.id] == :blocked
    @test topo.statuses[summary.id] == :ok
    @test topo.statuses[shared.id] == :ok

    executed = [cell.id for cell in topo.execution_order]
    @test sort(executed; by=string) == sort([summary.id, shared.id]; by=string)
end

@testitem "topology: variable cycles mark both cells as errors" tags=[:topology, :fast] setup=[TopologySetup] begin
    left = Cell("cycle_left = cycle_right"; id=UUID("61000000-0000-4000-8000-000000000001"), sheet="cycle.jl")
    right = Cell("cycle_right = cycle_left"; id=UUID("61000000-0000-4000-8000-000000000002"), sheet="cycle.jl")
    outside = Cell("cycle_out = cycle_left + 1"; id=UUID("61000000-0000-4000-8000-000000000003"), sheet="cycle.jl")

    topo = analyze([left, right, outside])

    @test topo.statuses[left.id] == :error
    @test topo.statuses[right.id] == :error
    diagnosis = topo.diagnostics[left.id]
    @test diagnosis isa CyclicReferenceError
    @test diagnosis.symbols == [:cycle_left, :cycle_right]
    @test [cell.id for cell in diagnosis.cells] == sort([left.id, right.id]; by=string)

    @test topo.statuses[outside.id] == :blocked
    @test isempty(topo.execution_order)
end

@testitem "topology: two cells defining one name fail" tags=[:topology, :fast] setup=[TopologySetup] begin
    first = Cell("shared_value = 1"; id=UUID("62000000-0000-4000-8000-000000000001"), sheet="one.jl")
    second = Cell("shared_value = 2"; id=UUID("62000000-0000-4000-8000-000000000002"), sheet="two.jl")
    reader = Cell("reader_value = shared_value"; id=UUID("62000000-0000-4000-8000-000000000003"), sheet="three.jl")

    topo = analyze([first, second, reader])

    @test topo.statuses[first.id] == :error
    @test topo.statuses[second.id] == :error
    diagnosis = topo.diagnostics[first.id]
    @test diagnosis isa MultipleDefinitionsError
    @test diagnosis.symbols == [:shared_value]
    @test [cell.id for cell in diagnosis.cells] == sort([first.id, second.id]; by=string)
    @test topo.statuses[reader.id] == :blocked
    @test !haskey(topo.diagnostics, reader.id)

    @test topo.include_order == ["one.jl", "two.jl", "three.jl"]
    @test isempty(topo.execution_order)
end

@testitem "topology: previous analysis respects the new include hint" tags=[:topology, :fast] setup=[TopologySetup] begin
    cells = [Cell("a = 1"; sheet="a.jl"), Cell("b = 2"; sheet="b.jl")]
    previous = analyze(cells)
    @test previous.include_order == ["a.jl", "b.jl"]
    @test analyze(cells; include_hint=["b.jl", "a.jl"], previous).include_order ==
        ["b.jl", "a.jl"]
end

@testitem "topology: previous analysis respects sheet membership after an in-place edit" tags=[:topology, :fast] setup=[TopologySetup] begin
    provider = Cell("input = 1"; sheet="a.jl")
    consumer = Cell("result = input"; sheet="b.jl")
    cells = [provider, consumer]
    sheet_order = ["a.jl", "b.jl", "c.jl"]
    previous = analyze(cells; sheet_order)
    @test previous.include_order == ["a.jl", "b.jl", "c.jl"]

    provider.sheet = "c.jl"
    @test analyze(cells; sheet_order, previous).include_order == ["a.jl", "c.jl", "b.jl"]
end

@testitem "topology: mutual top-level values across sheets fail as a sheet cycle" tags=[:topology, :fast] setup=[TopologySetup] begin
    left_start = Cell("left_start = 1"; id=UUID("63000000-0000-4000-8000-000000000001"), sheet="left.jl")
    left_end = Cell("left_end = right_mid + 1"; id=UUID("63000000-0000-4000-8000-000000000002"), sheet="left.jl")
    right_mid = Cell("right_mid = left_start + 1"; id=UUID("63000000-0000-4000-8000-000000000003"), sheet="right.jl")

    left_sheet = Sourcebooks.SheetFile("left.jl"; cells=[left_start, left_end])
    right_sheet = Sourcebooks.SheetFile("right.jl"; cells=[right_mid])
    source = Sourcebooks.ProjectSource(
        "synthetic",
        Sourcebooks.ProjectFile("Cyclic"; includes=["left.jl", "right.jl"]),
        [left_sheet, right_sheet],
    )

    err = try
        analyze(source)
        error("analyze returned instead of failing")
    catch caught
        caught
    end

    @test err isa SheetCycleError
    @test err.sheets == ["left.jl", "right.jl"]
    @test err.symbols == [:left_start, :right_mid]
    @test [cell.id for cell in err.cells] == sort([left_start.id, left_end.id, right_mid.id]; by=string)
end

@testitem "topology: cross-sheet variable cycles report CyclicReferenceError" tags=[:topology, :fast] setup=[TopologySetup] begin
    left_cell = Cell("left_value = right_value"; id=UUID("63100000-0000-4000-8000-000000000001"), sheet="left.jl")
    right_cell = Cell("right_value = left_value"; id=UUID("63100000-0000-4000-8000-000000000002"), sheet="right.jl")

    topo = analyze([left_cell, right_cell])

    @test topo.statuses[left_cell.id] == :error
    @test topo.statuses[right_cell.id] == :error
    @test topo.diagnostics[left_cell.id] isa CyclicReferenceError
    @test topo.diagnostics[right_cell.id] isa CyclicReferenceError
    @test isempty(topo.execution_order)
end

@testitem "topology: editing left_sum to read headline reports LayerError and blocks dependents" tags=[:topology, :fast] setup=[TopologySetup] begin
    source = Sourcebooks.read_project_files(EXAMPLE_ROOT)
    left_sum_id = UUID("20000000-0000-4000-8000-000000000002")
    right_sum_id = UUID("20000000-0000-4000-8000-000000000003")
    summary_table_id = UUID("30000000-0000-4000-8000-000000000001")

    cells = reduce(vcat, (sheet.cells for sheet in source.sheets); init=Cell[])
    for cell in cells
        if cell.id == left_sum_id
            cell.code = "left_sum = headline"
        end
    end

    topo = analyze(cells; sheet_order=source.project.sheet_order, include_hint=source.project.includes)

    @test topo.statuses[left_sum_id] == :error
    diagnosis = topo.diagnostics[left_sum_id]
    @test diagnosis isa LayerError
    @test diagnosis.cell.id == left_sum_id
    @test diagnosis.symbols == [:headline]

    @test topo.statuses[CALC_TOTAL_ID] == :blocked
    @test topo.statuses[summary_table_id] == :blocked
    @test topo.statuses[SUMMARY_HEADLINE_ID] == :blocked
    @test topo.statuses[right_sum_id] == :ok
    @test topo.statuses[INPUT_LEFT_ID] == :ok
    @test !(left_sum_id in (cell.id for cell in topo.execution_order))
    @test right_sum_id in (cell.id for cell in topo.execution_order)
end

@testitem "topology: summary layer method extensions do not trigger false LayerError" tags=[:topology, :fast] setup=[TopologySetup] begin
    summary_show = Cell("Base.show(io::IO, x::Int) = print(io, x)"; id=UUID("63200000-0000-4000-8000-000000000001"), sheet="summary.jl", layer=:summary)
    calc_cell = Cell("formatted = sprint(show, 42)"; id=UUID("63200000-0000-4000-8000-000000000002"), sheet="calc.jl")

    topo = analyze([summary_show, calc_cell])

    @test topo.statuses[summary_show.id] == :ok
    @test topo.statuses[calc_cell.id] == :ok
    @test isempty(topo.diagnostics)
end

@testitem "topology: load-time type, signature, and macro references order sheets" tags=[:topology, :fast] setup=[TopologySetup] begin
    # Struct supertype and field type evaluate at include time.
    sub_cell = Cell("struct Sub <: Bar; x::Foo; end"; id=UUID("63300000-0000-4000-8000-000000000001"), sheet="a.jl")
    bar_cell = Cell("abstract type Bar end"; id=UUID("63300000-0000-4000-8000-000000000002"), sheet="b.jl")
    foo_cell = Cell("struct Foo; x::Int; end"; id=UUID("63300000-0000-4000-8000-000000000003"), sheet="b.jl")
    topo_types = analyze([sub_cell, bar_cell, foo_cell])
    @test topo_types.include_order == ["b.jl", "a.jl"]

    # Method argument type annotations evaluate at include time.
    fn_cell = Cell("read_x(v::Foo) = v.x"; id=UUID("63300000-0000-4000-8000-000000000004"), sheet="a.jl")
    topo_sig = analyze([fn_cell, foo_cell])
    @test topo_sig.include_order == ["b.jl", "a.jl"]

    # Macros expand at include time at top level and inside function bodies.
    macro_top = Cell("expanded_top = @id_macro 1"; id=UUID("63300000-0000-4000-8000-000000000005"), sheet="a.jl")
    macro_def = Cell("macro id_macro(x); x; end"; id=UUID("63300000-0000-4000-8000-000000000006"), sheet="b.jl")
    topo_macro_top = analyze([macro_top, macro_def])
    @test topo_macro_top.include_order == ["b.jl", "a.jl"]

    macro_body = Cell("wrap(x) = @id_macro x"; id=UUID("63300000-0000-4000-8000-000000000007"), sheet="a.jl")
    topo_macro_body = analyze([macro_body, macro_def])
    @test topo_macro_body.include_order == ["b.jl", "a.jl"]

    # Global reads inside a function body stay call-time and do not cause a sheet cycle.
    helper = Cell("add_base(x) = x + base_value"; id=UUID("63300000-0000-4000-8000-000000000008"), sheet="a.jl")
    base = Cell("base_value = 10"; id=UUID("63300000-0000-4000-8000-000000000009"), sheet="b.jl")
    call = Cell("result_value = add_base(5)"; id=UUID("63300000-0000-4000-8000-000000000010"), sheet="b.jl")
    topo_body_ref = analyze([helper, base, call])
    @test topo_body_ref.include_order == ["a.jl", "b.jl"]
end

@testitem "topology: overlapping multiple definitions report all conflicting cells" tags=[:topology, :fast] setup=[TopologySetup] begin
    both_a = Cell("dup_a = 1; dup_b = 2"; id=UUID("63400000-0000-4000-8000-000000000001"), sheet="s.jl")
    both_b = Cell("dup_a = 3; dup_b = 4"; id=UUID("63400000-0000-4000-8000-000000000002"), sheet="s.jl")
    only_a = Cell("dup_a = 5"; id=UUID("63400000-0000-4000-8000-000000000003"), sheet="s.jl")

    topo = analyze([both_a, both_b, only_a])
    all_ids = sort([both_a.id, both_b.id, only_a.id]; by=string)
    @test [c.id for c in topo.diagnostics[both_a.id].cells] == all_ids
    @test topo.diagnostics[both_a.id].symbols == [:dup_a, :dup_b]
    @test [c.id for c in topo.diagnostics[only_a.id].cells] == all_ids
    @test topo.diagnostics[only_a.id].symbols == [:dup_a]

    split_both = Cell("split_a = 1; split_b = 2"; id=UUID("63400000-0000-4000-8000-000000000004"), sheet="s.jl")
    split_a = Cell("split_a = 3"; id=UUID("63400000-0000-4000-8000-000000000005"), sheet="s.jl")
    split_b = Cell("split_b = 4"; id=UUID("63400000-0000-4000-8000-000000000006"), sheet="s.jl")

    topo_split = analyze([split_both, split_a, split_b])
    @test [c.id for c in topo_split.diagnostics[split_both.id].cells] == sort([split_both.id, split_a.id, split_b.id]; by=string)
    @test topo_split.diagnostics[split_both.id].symbols == [:split_a, :split_b]
    @test [c.id for c in topo_split.diagnostics[split_a.id].cells] == sort([split_both.id, split_a.id]; by=string)
    @test [c.id for c in topo_split.diagnostics[split_b.id].cells] == sort([split_both.id, split_b.id]; by=string)

    # Conflicting method signatures do not pull in unrelated methods of the same function.
    m1 = Cell("fn_dup(x::Int) = x + 1"; id=UUID("63400000-0000-4000-8000-000000000007"), sheet="s.jl")
    m2 = Cell("fn_dup(x::Int) = x + 2"; id=UUID("63400000-0000-4000-8000-000000000008"), sheet="s.jl")
    m3 = Cell("fn_dup(x::Float64) = x + 3"; id=UUID("63400000-0000-4000-8000-000000000009"), sheet="s.jl")

    topo_methods = analyze([m1, m2, m3])
    @test topo_methods.statuses[m1.id] == :error
    @test topo_methods.statuses[m2.id] == :error
    @test topo_methods.statuses[m3.id] == :ok
    @test [c.id for c in topo_methods.diagnostics[m1.id].cells] == sort([m1.id, m2.id]; by=string)
    @test topo_methods.diagnostics[m1.id].symbols == [:fn_dup]
end

@testitem "topology: mutable Cell identity works with PlutoDependencyExplorer.updated_topology" tags=[:topology, :fast] setup=[TopologySetup] begin
    c1 = Cell("x_val = 1"; id=UUID("63500000-0000-4000-8000-000000000001"), sheet="s.jl")
    c2 = Cell("y_val = x_val + 1"; id=UUID("63500000-0000-4000-8000-000000000002"), sheet="s.jl")
    initial = analyze([c1, c2]).topology

    parse_count = Ref(0)
    parse_cell(c) = (parse_count[] += 1; Meta.parseall(c.code; filename=something(c.sheet, "<cell>")))

    c1.disabled = true
    disabled_topo = PlutoDependencyExplorer.updated_topology(
        initial, [c1, c2], [c1];
        get_code_str=c -> c.code,
        get_code_expr=parse_cell,
        get_cell_disabled=c -> c.disabled,
    )
    @test c1 in disabled_topo.disabled_cells
    @test parse_count[] == 0

    c1.disabled = false
    enabled_topo = PlutoDependencyExplorer.updated_topology(
        disabled_topo, [c1, c2], [c1];
        get_code_str=c -> c.code,
        get_code_expr=parse_cell,
        get_cell_disabled=c -> c.disabled,
    )
    @test !(c1 in enabled_topo.disabled_cells)
    @test parse_count[] == 0

    c1.folded = true
    c1.metadata["note"] = "ui-only"
    ui_topo = PlutoDependencyExplorer.updated_topology(
        enabled_topo, [c1, c2], [c1];
        get_code_str=c -> c.code,
        get_code_expr=parse_cell,
        get_cell_disabled=c -> c.disabled,
    )
    @test ui_topo.codes[c1] == enabled_topo.codes[c1]
    @test parse_count[] == 0
end

@testitem "topology: mutual function calls across sheets stay valid" tags=[:topology, :fast] setup=[TopologySetup] begin
    left_cell = Cell("mutual_left(x) = mutual_right(x) + 1"; id=UUID("64000000-0000-4000-8000-000000000001"), sheet="left.jl")
    right_cell = Cell("mutual_right(x) = mutual_left(x)"; id=UUID("64000000-0000-4000-8000-000000000002"), sheet="right.jl")

    left_sheet = Sourcebooks.SheetFile("left.jl"; cells=[left_cell])
    right_sheet = Sourcebooks.SheetFile("right.jl"; cells=[right_cell])
    source = Sourcebooks.ProjectSource(
        "synthetic",
        Sourcebooks.ProjectFile("Mutual"; includes=["left.jl", "right.jl"]),
        [left_sheet, right_sheet],
    )

    topo = analyze(source)

    @test isempty(topo.diagnostics)
    @test topo.statuses[left_cell.id] == :ok
    @test topo.statuses[right_cell.id] == :ok
    @test topo.include_order == ["left.jl", "right.jl"]
    @test length(topo.execution_order) == 2
end

@testitem "topology: a broken cell reports its sheet and id" tags=[:topology, :fast] setup=[TopologySetup] begin
    broken = Cell("broken_cell = "; id=UUID("65000000-0000-4000-8000-000000000001"), sheet="bad.jl")

    topo = analyze([broken])

    @test topo.statuses[broken.id] == :error
    diagnosis = topo.diagnostics[broken.id]
    @test diagnosis isa CellParseError
    @test diagnosis.cell == broken
    @test occursin("bad.jl", diagnosis.message)
    @test isempty(topo.execution_order)
end

@testitem "topology: disabled cells stay out of the topology" tags=[:topology, :fast] setup=[TopologySetup] begin
    disabled = Cell("hidden_value = 1"; id=UUID("66000000-0000-4000-8000-000000000001"), sheet="off.jl", disabled=true)
    reader = Cell("reader_value = hidden_value"; id=UUID("66000000-0000-4000-8000-000000000002"), sheet="off.jl")

    topo = analyze([disabled, reader])

    @test topo.statuses[disabled.id] == :disabled
    @test topo.statuses[reader.id] == :ok
    @test isempty(topo.diagnostics)
    @test [cell.id for cell in topo.execution_order] == [reader.id]
    @test length(topo.topology.cell_order) == 1
end

@testitem "topology: analyze sorts shuffled example cells" tags=[:topology, :fast] setup=[TopologySetup] begin
    source = Sourcebooks.read_project_files(EXAMPLE_ROOT)
    shuffled = reduce(vcat, (reverse(sheet.cells) for sheet in reverse(source.sheets)); init=Cell[])

    topo = analyze(shuffled)

    @test length(topo.execution_order) == 9
    @test topo.include_order == ["inputs.jl", "calculations.jl", "summary.jl"]
    @test isempty(topo.diagnostics)
end

@testitem "topology: analyze rejects cells whose layer conflicts with their sheet kind" tags=[:topology, :fast] setup=[TopologySetup] begin
    bad_summary = Cell("bad_summary = 1"; id=UUID("67000000-0000-4000-8000-000000000001"), sheet="calc.jl", layer=:summary)
    good_calc = Cell("good_calc = 2"; id=UUID("67000000-0000-4000-8000-000000000002"), sheet="calc.jl")
    bad_calc = Cell("bad_calc = good_calc + 1"; id=UUID("67000000-0000-4000-8000-000000000003"), sheet="report.jl")
    blocked_summary = Cell("blocked_summary = bad_calc + 1"; id=UUID("67000000-0000-4000-8000-000000000004"), sheet="report.jl", layer=:summary)
    good_summary = Cell("good_summary = good_calc * 2"; id=UUID("67000000-0000-4000-8000-000000000005"), sheet="report.jl", layer=:summary)

    calc_sheet = Sourcebooks.SheetFile("calc.jl"; kind=:calculation, cells=[bad_summary, good_calc])
    report_sheet = Sourcebooks.SheetFile("report.jl"; kind=:summary, cells=[bad_calc, blocked_summary, good_summary])
    source = Sourcebooks.ProjectSource(
        "synthetic",
        Sourcebooks.ProjectFile("SheetKinds"; includes=["calc.jl", "report.jl"]),
        [calc_sheet, report_sheet],
    )

    topo = analyze(source)
    @test topo.statuses[bad_summary.id] === :error
    @test topo.diagnostics[bad_summary.id] isa SheetLayerError
    @test topo.diagnostics[bad_summary.id].sheet_kind === :calculation
    @test topo.statuses[bad_calc.id] === :error
    @test topo.diagnostics[bad_calc.id] isa SheetLayerError
    @test topo.diagnostics[bad_calc.id].sheet_kind === :summary
    @test occursin("report.jl", sprint(showerror, topo.diagnostics[bad_calc.id]))
    @test occursin("calculation", sprint(showerror, topo.diagnostics[bad_calc.id]))
    @test occursin("summary", sprint(showerror, topo.diagnostics[bad_calc.id]))
    @test topo.statuses[blocked_summary.id] === :blocked
    @test topo.statuses[good_calc.id] === :ok
    @test topo.statuses[good_summary.id] === :ok
    @test Set(cell.id for cell in topo.execution_order) == Set([good_calc.id, good_summary.id])
end

@testitem "topology: a cell holds one expression" tags=[:topology, :fast] setup=[TopologySetup] begin
    two = Cell("a_value = 1\nb_value = 2"; id=UUID("67000000-0000-4000-8000-000000000001"), sheet="one.jl")
    dependent = Cell("sum_value = a_value + b_value"; id=UUID("67000000-0000-4000-8000-000000000002"), sheet="one.jl")

    topo = analyze([two, dependent])

    @test topo.statuses[two.id] == :error
    @test topo.diagnostics[two.id] isa MultipleExpressionsError
    @test topo.diagnostics[two.id].cell == two
    @test occursin("one expression", sprint(showerror, topo.diagnostics[two.id]))
    @test topo.statuses[dependent.id] == :blocked
    @test isempty(topo.execution_order)
end

@testitem "topology: one-expression forms stay runnable" tags=[:topology, :fast] setup=[TopologySetup] begin
    semicolons = Cell("semi_a = 1; semi_b = 2"; id=UUID("67100000-0000-4000-8000-000000000001"), sheet="one.jl")
    block = Cell("begin\n block_a = 1\n block_b = 2\nend"; id=UUID("67100000-0000-4000-8000-000000000002"), sheet="one.jl")
    letblock = Cell("let\n local_a = 1\n local_b = 2\nend"; id=UUID("67100000-0000-4000-8000-000000000003"), sheet="one.jl")
    doc = Cell("\"doc\"\nfunction doc_fn(x)\n x\nend"; id=UUID("67100000-0000-4000-8000-000000000004"), sheet="one.jl")

    topo = analyze([semicolons, block, letblock, doc])

    @test all(==(:ok), values(topo.statuses))
    @test isempty(topo.diagnostics)
    @test length(topo.execution_order) == 4
    @test :semi_a in topo.topology.nodes[semicolons].definitions
    @test :semi_b in topo.topology.nodes[semicolons].definitions
    @test :block_a in topo.topology.nodes[block].definitions
    @test :block_b in topo.topology.nodes[block].definitions
end

@testitem "topology: disabled multi-statement cells stay exempt" tags=[:topology, :fast] setup=[TopologySetup] begin
    disabled = Cell("off_a = 1\noff_b = 2"; id=UUID("67200000-0000-4000-8000-000000000001"), sheet="one.jl", disabled=true)

    topo = analyze([disabled])

    @test topo.statuses[disabled.id] == :disabled
    @test isempty(topo.diagnostics)
end
