"""
    ExecutionPlan

The workspace work for one reactive update. `workspace` is `:replace` to build
a fresh workspace, `:reuse` to update the current workspace, or `:none` when
no cell is stale. `clear_symbols` names bindings to remove, and
`clear_methods` and `clear_docstrings` name cells whose old definitions must be
removed. `rerun` lists the candidate cells in execution order. Runtime failures
can still block later candidates during execution.
"""
struct ExecutionPlan
    workspace::Symbol
    clear_symbols::Set{Symbol}
    clear_methods::Set{UUID}
    clear_docstrings::Set{UUID}
    rerun::Vector{Cell}
end

"""
    ReactivePlan

The result of planning one project change without touching the workspace. It
holds the next project shape, the affected cells, the carried and initial
statuses, and the workspace execution plan.
"""
struct ReactivePlan
    project::ProjectFile
    sheets::Vector{SheetFile}
    topology::ProjectTopology
    cells::Dict{UUID,Cell}
    definitions::Dict{UUID,Set{Symbol}}
    changed::Set{UUID}
    affected::Set{UUID}
    blocked::Set{UUID}
    statuses::Dict{UUID,Symbol}
    outputs::Dict{UUID,Any}
    output_runs::Dict{UUID,Int}
    value_summaries::Dict{UUID,Vector{WorkspaceValue}}
    logs::Dict{UUID,Vector{CellLog}}
    diagnostics::Dict{UUID,Exception}
    runtimes::Dict{UUID,Float64}
    execution::ExecutionPlan
    stats::SessionStats
end

function changed_cell_ids(old_cells::Dict{UUID,Cell}, new_cells::Dict{UUID,Cell})
    changed = Set{UUID}()
    for (id, new_cell) in new_cells
        old_cell = get(old_cells, id, nothing)
        if old_cell === nothing ||
           old_cell.code != new_cell.code ||
           old_cell.layer != new_cell.layer ||
           old_cell.disabled != new_cell.disabled ||
           old_cell.sheet != new_cell.sheet
            push!(changed, id)
        end
    end
    for id in keys(old_cells)
        haskey(new_cells, id) || push!(changed, id)
    end
    return changed
end

function definers_by_symbol(definitions::Dict{UUID,Set{Symbol}})
    definers = Dict{Symbol,Set{UUID}}()
    for (id, names) in definitions, name in names
        push!(get!(definers, name, Set{UUID}()), id)
    end
    return definers
end

"""
    dependent_closure(topology, cells, seeds)

Add every cell that reads a value created by a seed cell, directly or through
another dependent cell.
"""
function dependent_closure(topology::ProjectTopology, cells::Dict{UUID,Cell},
    seeds::AbstractSet{UUID})
    affected = Set{UUID}(seeds)
    queue = UUID[id for id in seeds if haskey(cells, id)]
    while !isempty(queue)
        cell = cells[pop!(queue)]
        haskey(topology.topology.nodes, cell) || continue
        for dependent in PlutoDependencyExplorer.where_referenced(topology.topology, cell)
            dependent.id in affected && continue
            push!(affected, dependent.id)
            push!(queue, dependent.id)
        end
    end
    return affected
end

function has_global_import(topology::ProjectTopology, cell::Union{Cell,Nothing})
    cell === nothing && return false
    codes = topology.topology.codes
    haskey(codes, cell) || return false
    imports = codes[cell].module_usings_imports
    return any(imports.usings_isglobal) || any(imports.imports_isglobal)
end

"""
    block_downstream!(topology, statuses, cell)

Mark every transitive dependent of a failed cell as `:blocked`. The caller
already reran or skipped those cells in this action.
"""
function block_downstream!(topology::ProjectTopology, statuses::Dict{UUID,Symbol},
    cell::Cell)
    queue = Cell[cell]
    seen = Set{UUID}((cell.id,))
    while !isempty(queue)
        current = pop!(queue)
        haskey(topology.topology.nodes, current) || continue
        for dependent in PlutoDependencyExplorer.where_referenced(topology.topology, current)
            dependent.id in seen && continue
            push!(seen, dependent.id)
            get(statuses, dependent.id, :error) === :ok && (statuses[dependent.id] = :blocked)
            push!(queue, dependent)
        end
    end
    return statuses
end

function symbol_links_for(sheets::Vector{SheetFile},
    definitions::Dict{UUID,Set{Symbol}}, statuses::Dict{UUID,Symbol})
    links = Dict{Symbol,UUID}()
    for sheet in sheets, cell in sheet.cells
        for name in get(definitions, cell.id, Set{Symbol}())
            linked = get!(links, name, cell.id)
            if get(statuses, linked, :error) !== :ok &&
               get(statuses, cell.id, :error) === :ok
                links[name] = cell.id
            end
        end
    end
    return links
end

function cleared_symbols(definitions::Dict{UUID,Set{Symbol}}, affected::Set{UUID})
    symbols = Set{Symbol}()
    for (name, definers) in definers_by_symbol(definitions)
        issubset(definers, affected) && push!(symbols, name)
    end
    return symbols
end

"""
    plan_change(old_session; project, sheets, seeds, reimport)

Analyze a candidate project and decide which cells are stale, which bindings
and methods to remove, and which cells to rerun. This function reads the old
session state and does not touch its workspace or fields.
"""
function plan_change(s::Session;
    project::ProjectFile=s.project,
    sheets::Vector{SheetFile}=s.sheets,
    seeds::AbstractSet{UUID}=Set{UUID}(),
    reimport::Bool=false,
)
    old_cells = s.cells
    old_topology = s.topology
    old_statuses = copy(s.statuses)
    old_outputs = copy(s.outputs)
    old_output_runs = copy(s.output_runs)
    old_summaries = copy(s.value_summaries)
    old_logs = copy(s.logs)
    old_diagnostics = copy(s.diagnostics)
    old_runtimes = copy(s.runtimes)

    new_cells = index_project_cells(sheets)
    source = ProjectSource(s.root, project, sheets)
    topology_started = time_ns()
    new_topology = analyze(source; previous=old_topology)
    topology_time = (time_ns() - topology_started) / 1e9
    final_project = project_with(project; includes=new_topology.include_order)
    validate_project_order(final_project, "<session>")
    sheets_by_name = sheet_by_name_from(sheets)
    ordered = SheetFile[sheets_by_name[name] for name in new_topology.include_order]

    new_definitions = collect_definitions(ordered, new_topology)
    changed = changed_cell_ids(old_cells, new_cells)
    affected_seeds = Set{UUID}(seeds)
    for id in changed
        old_cell = get(old_cells, id, nothing)
        new_cell = get(new_cells, id, nothing)
        if old_cell !== nothing && new_cell !== nothing &&
           old_cell.layer == new_cell.layer &&
           old_cell.disabled == new_cell.disabled &&
           old_cell.sheet == new_cell.sheet &&
           same_code_semantics(old_cell.code, new_cell.code)
            continue
        end
        push!(affected_seeds, id)
    end

    # A cell that becomes runnable or blocked by a static rule needs a visit,
    # even when its own code did not change.
    for id in union(keys(old_topology.statuses), keys(new_topology.statuses))
        get(old_topology.statuses, id, nothing) == get(new_topology.statuses, id, nothing) ||
            push!(affected_seeds, id)
    end
    if !isempty(affected_seeds) && any(err -> err isa InterruptException, values(old_diagnostics))
        # An interrupt can skip runnable cells outside the failed cell's branch.
        for (id, status) in old_statuses
            if status === :blocked && old_topology.statuses[id] === :ok
                push!(affected_seeds, id)
            end
        end
    end

    affected = dependent_closure(old_topology, old_cells, affected_seeds)
    union!(affected, dependent_closure(new_topology, new_cells, affected_seeds))
    # A cell's imports can change names anywhere in the workspace.
    rebuild_workspace = reimport || any(affected) do id
        has_global_import(old_topology, get(old_cells, id, nothing)) ||
            has_global_import(new_topology, get(new_cells, id, nothing))
    end
    if rebuild_workspace
        union!(affected, keys(old_cells), keys(new_cells))
    end

    statuses = Dict{UUID,Symbol}()
    outputs = Dict{UUID,Any}()
    output_runs = Dict{UUID,Int}()
    value_summaries = Dict{UUID,Vector{WorkspaceValue}}()
    logs = Dict{UUID,Vector{CellLog}}()
    diagnostics = Dict{UUID,Exception}()
    runtimes = Dict{UUID,Float64}()
    for id in keys(new_cells)
        if haskey(new_topology.diagnostics, id)
            statuses[id] = :error
            diagnostics[id] = new_topology.diagnostics[id]
            logs[id] = CellLog[]
        elseif id in affected
            statuses[id] = new_topology.statuses[id]
            logs[id] = CellLog[]
        else
            statuses[id] = old_statuses[id]
            haskey(old_outputs, id) && (outputs[id] = old_outputs[id])
            haskey(old_output_runs, id) && (output_runs[id] = old_output_runs[id])
            haskey(old_summaries, id) && (value_summaries[id] = old_summaries[id])
            haskey(old_logs, id) && (logs[id] = old_logs[id])
            haskey(old_diagnostics, id) && (diagnostics[id] = old_diagnostics[id])
            haskey(old_runtimes, id) && (runtimes[id] = old_runtimes[id])
        end
    end

    existing_failures = Set(
        id for (id, status) in statuses
        if status === :error && !(id in affected)
    )
    blocked = dependent_closure(new_topology, new_cells, existing_failures)

    workspace = rebuild_workspace ? :replace : isempty(affected) ? :none : :reuse
    clear_symbols = rebuild_workspace ? Set{Symbol}() :
        cleared_symbols(s.definitions, affected)
    clear_docstrings = rebuild_workspace ? Set{UUID}() : copy(affected)
    rerun = Cell[
        cell for cell in new_topology.execution_order
        if cell.id in affected && get(statuses, cell.id, :error) === :ok
    ]
    execution = ExecutionPlan(
        workspace,
        clear_symbols,
        copy(affected),
        clear_docstrings,
        rerun,
    )
    stats = SessionStats(length(new_cells), 0, topology_time, 0.0)
    return ReactivePlan(
        final_project,
        ordered,
        new_topology,
        new_cells,
        new_definitions,
        changed,
        affected,
        blocked,
        statuses,
        outputs,
        output_runs,
        value_summaries,
        logs,
        diagnostics,
        runtimes,
        execution,
        stats,
    )
end
