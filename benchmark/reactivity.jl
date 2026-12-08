using Sourcebooks
using UUIDs

const BATCH_COUNT = 8
const BATCH_CELLS = 123
const WARM_EDIT_SAMPLES = 120
const MOVE_SAMPLES = 20
const WIDE_SAMPLES = 10
const OPEN_SAMPLES = 5

"""
    percentile(sorted_values, fraction)

Return the nearest-rank percentile from an already sorted vector.
"""
function percentile(sorted_values::AbstractVector, fraction::Float64)
    isempty(sorted_values) && return NaN
    rank = clamp(ceil(Int, fraction * length(sorted_values)), 1, length(sorted_values))
    return sorted_values[rank]
end

format_time(seconds::Real) = seconds < 0.001 ?
    string(round(seconds * 1e6; digits=1), " us") :
    string(round(seconds * 1e3; digits=1), " ms")

format_bytes(bytes::Integer) = bytes < 1024^2 ?
    string(round(bytes / 1024; digits=1), " KiB") :
    string(round(bytes / 1024^2; digits=1), " MiB")

"""
    synthetic_sheets()

Build a multi-sheet project with one wide helper and one narrow branch.
"""
function synthetic_sheets()
    base_cells = Cell[
        Cell("seed_$index = $index"; sheet="base.jl", layer=:define)
        for index in 1:8
    ]
    push!(base_cells, Cell("scale(x, factor) = x * factor"; sheet="base.jl"))
    push!(base_cells, Cell("offset(x) = x + 1"; sheet="base.jl"))

    sheets = Sourcebooks.SheetFile[Sourcebooks.SheetFile("base.jl"; cells=base_cells)]
    for batch in 1:BATCH_COUNT
        cells = Cell[
            Cell("value_$(batch)_$index = offset(scale(seed_$(mod1(index, 8)), $index))";
                sheet="batch_$(batch).jl")
            for index in 1:BATCH_CELLS
        ]
        push!(sheets, Sourcebooks.SheetFile("batch_$(batch).jl"; cells=cells))
    end

    branch_cells = Cell[
        Cell("branch_input = 1"; sheet="branch.jl", layer=:define),
        Cell("branch_mid = branch_input + 1"; sheet="branch.jl"),
    ]
    push!(sheets, Sourcebooks.SheetFile("branch.jl"; cells=branch_cells))
    branch_summary = Cell[
        Cell("branch_leaf = branch_mid * 2"; sheet="branch_summary.jl", layer=:summary),
    ]
    push!(sheets, Sourcebooks.SheetFile("branch_summary.jl"; kind=:summary, cells=branch_summary))
    return sheets
end

"""
    find_cell(s, code)

Return the one session cell whose source is exactly `code`.
"""
function find_cell(s::Session, code::AbstractString)
    matches = Sourcebooks.Cell[cell for cell in values(s.cells) if cell.code == code]
    length(matches) == 1 || error("Benchmark expected one cell with code $(repr(code)).")
    return only(matches)
end

"""
    sample_action(action; warmups, samples)

Run one action after warmup and record its latency, allocations, and stats.
"""
function sample_action(action; warmups::Int=3, samples::Int=10)
    for _ in 1:warmups
        action()
    end

    rows = NamedTuple[]
    for _ in 1:samples
        GC.gc(false)
        result = @timed action()
        project = inspect(result.value)
        project.status === :ready || error(
            "Benchmark sample returned project status $(project.status). ",
            join(sprint.(showerror, project.diagnostics), "\n"),
        )
        stats = project.stats
        push!(rows, (
            time=result.time,
            bytes=result.bytes,
            analyzed=stats.cells_analyzed,
            evaluated=stats.cells_evaluated,
            topology=stats.topology_time,
            evaluation=stats.evaluation_time,
        ))
    end
    return rows
end

"""
    check_evaluations(label, rows, expected)

Fail the benchmark when an action reran an unexpected number of cells.
"""
function check_evaluations(label::AbstractString, rows::Vector, expected::Int)
    observed = sort(unique(row.evaluated for row in rows))
    observed == [expected] || error(
        "$label evaluated $(observed) cells; expected [$expected].",
    )
    return rows
end

"""
    summarize(rows)

Reduce samples to the percentiles and counters printed in each report line.
"""
function summarize(rows::Vector)
    times = sort(Float64[row.time for row in rows])
    bytes = sort(Int[row.bytes for row in rows])
    topologies = sort(Float64[row.topology for row in rows])
    evaluations = sort(Float64[row.evaluation for row in rows])
    return (
        count=length(rows),
        p50=percentile(times, 0.5),
        p95=percentile(times, 0.95),
        bytes=percentile(bytes, 0.5),
        topology=percentile(topologies, 0.5),
        evaluation=percentile(evaluations, 0.5),
        analyzed=rows[end].analyzed,
        evaluated=rows[end].evaluated,
    )
end

function print_header(total_cells::Int, sheet_count::Int)
    println("Sourcebooks reactivity benchmark")
    println("Julia: ", VERSION)
    println("Machine: ", Sys.MACHINE, " / ", Sys.ARCH, " / ", Sys.KERNEL)
    println("CPU: ", Sys.CPU_NAME, " (", Sys.CPU_THREADS, " threads)")
    println("Memory: ", round(Sys.total_memory() / 2^30; digits=1), " GiB")
    println("Word size: ", Sys.WORD_SIZE, " bits")
    println("Threads: ", Threads.nthreads())
    println("Project: ", total_cells, " cells across ", sheet_count, " sheets")
    println()
    println(rpad("action", 24), lpad("n", 4), "  ", rpad("p50", 10),
        rpad("p95", 10), rpad("allocs", 12), rpad("topology", 10),
        rpad("evaluate", 10), lpad("analyzed", 8), lpad("evaluated", 10))
end

function print_row(label::AbstractString, summary)
    println(rpad(label, 24), lpad(string(summary.count), 4), "  ",
        rpad(format_time(summary.p50), 10),
        rpad(format_time(summary.p95), 10),
        rpad(format_bytes(summary.bytes), 12),
        rpad(format_time(summary.topology), 10),
        rpad(format_time(summary.evaluation), 10),
        lpad(string(summary.analyzed), 8),
        lpad(string(summary.evaluated), 10))
end

function write_benchmark_project(root::AbstractString, sheets)
    project = Sourcebooks.ProjectFile("ReactivityBenchmark";
        includes=[sheet.name for sheet in sheets],
        sheet_order=[sheet.name for sheet in sheets],
    )
    Sourcebooks.write_project_files(Sourcebooks.ProjectSource(root, project, sheets))
    write(joinpath(root, "Project.toml"), """
        name = "ReactivityBenchmark"
        uuid = "00000000-0000-4000-8000-000000000000"
        version = "0.1.0"
        """)
    return root
end

function main()
    sheets = synthetic_sheets()
    root = mktempdir(; prefix="sourcebooks-benchmark-")
    build_started = time_ns()
    write_benchmark_project(root, sheets)
    s = open_project(root)
    build_time = (time_ns() - build_started) / 1e9
    total_cells = length(Sourcebooks.all_cells(s))
    println("Built synthetic project in ", format_time(build_time), ".")
    println()

    branch_input = find_cell(s, "branch_input = 1")
    scale = find_cell(s, "scale(x, factor) = x * factor")
    batch_cell = find_cell(s, "value_1_1 = offset(scale(seed_1, 1))")

    print_header(total_cells, length(s.sheets))

    open_rows = sample_action(() -> open_project(root);
        warmups=1, samples=OPEN_SAMPLES)
    check_evaluations("cold open", open_rows, total_cells)
    print_row("cold open", summarize(open_rows))

    move_cell_counter = Ref(0)
    move_cell_rows = sample_action(() -> begin
        move_cell_counter[] += 1
        position = isodd(move_cell_counter[]) ? 1 : 2
        move_cell!(s, batch_cell.id, position)
    end; warmups=2, samples=MOVE_SAMPLES)
    check_evaluations("move_cell!", move_cell_rows, 0)
    print_row("move_cell!", summarize(move_cell_rows))

    move_sheet_counter = Ref(0)
    move_sheet_rows = sample_action(() -> begin
        move_sheet_counter[] += 1
        position = isodd(move_sheet_counter[]) ? 1 : length(s.sheets)
        move_sheet!(s, "base.jl", position)
    end; warmups=2, samples=MOVE_SAMPLES)
    check_evaluations("move_sheet!", move_sheet_rows, 0)
    print_row("move_sheet!", summarize(move_sheet_rows))

    noop_code = Sourcebooks.get_cell(s, branch_input.id).code
    noop_rows = sample_action(() -> update_cell!(s, branch_input.id, noop_code);
        warmups=2, samples=MOVE_SAMPLES)
    check_evaluations("no-op update", noop_rows, 0)
    print_row("no-op update", summarize(noop_rows))

    branch_counter = Ref(0)
    branch_rows = sample_action(() -> begin
        branch_counter[] += 1
        code = isodd(branch_counter[]) ? "branch_input = 1" : "branch_input = 2"
        update_cell!(s, branch_input.id, code)
    end; warmups=3, samples=WARM_EDIT_SAMPLES)
    check_evaluations("warm branch edit", branch_rows, 3)
    print_row("warm branch edit", summarize(branch_rows))

    scale_counter = Ref(0)
    wide_rows = sample_action(() -> begin
        scale_counter[] += 1
        code = isodd(scale_counter[]) ?
            "scale(x, factor) = x * factor" :
            "scale(x, factor) = 3 * x * factor"
        update_cell!(s, scale.id, code)
    end; warmups=1, samples=WIDE_SAMPLES)
    wide_expected = BATCH_COUNT * BATCH_CELLS + 1
    check_evaluations("wide helper edit", wide_rows, wide_expected)
    print_row("wide helper edit", summarize(wide_rows))
    println()
    println("Warm branch edits: ", WARM_EDIT_SAMPLES, " samples after warmup.")
    println("Timings cover one action each. Allocation bytes are the median sample.")
end

main()
