struct RemoteImportError <: Exception
    message::String
end

Base.showerror(io::IO, err::RemoteImportError) = print(io, err.message)

struct RemoteCellError <: Exception
    kind::String
    message::String
    error_type::String
end

Base.showerror(io::IO, err::RemoteCellError) = print(io, err.message)

function set_backend!(s::Session, backend)
    s.backend = backend
    return s
end

function runner_call_or_error(s::Session, request::SourcebooksRunner.RunnerRequest)
    response = s.backend(request)
    response isa SourcebooksRunner.ErrorResponse && throw(response.error)
    return response
end

function remote_cell_spec(s::Session, plan::ReactivePlan, cell::Cell)
    node = plan.topology.topology.nodes[cell]
    method_paths = Vector{Symbol}[
        Symbol[Symbol(part) for part in signature.name.parts]
        for signature in node.funcdefs_with_signatures
    ]
    symbols = sorted_symbols(get(plan.definitions, cell.id, Set{Symbol}()))
    sheet = something(cell.sheet, plan.project.name * ".jl")
    path = joinpath(s.root, "src", sheet)
    return SourcebooksRunner.CellSpec(
        cell.id,
        cell.code,
        path,
        method_paths,
        symbols;
        suppressed=suppresses_output(cell.code),
    )
end

function commit_remote_session!(s::Session, plan::ReactivePlan,
    statuses, outputs, output_runs, summaries, logs, diagnostics, runtimes,
    import_error, stats,
)
    s.project = plan.project
    s.sheets = plan.sheets
    s.topology = plan.topology
    s.workspace = nothing
    s.cells = plan.cells
    s.statuses = statuses
    s.outputs = outputs
    s.output_runs = output_runs
    s.value_summaries = summaries
    s.logs = logs
    s.diagnostics = diagnostics
    s.definitions = plan.definitions
    s.methods_by_cell = Dict{UUID,Set{Method}}()
    s.runtimes = runtimes
    s.symbol_links = symbol_links_for(plan.sheets, plan.definitions, statuses)
    s.import_error = import_error
    s.stats = stats
    return s
end

function apply_remote_change!(s::Session, plan::ReactivePlan;
    on_progress::Union{Nothing,Function}=nothing,
    chunk_size::Int=typemax(Int),
)
    execution = plan.execution
    stats = plan.stats
    evaluation_started = time_ns()
    import_error = s.import_error
    if execution.workspace === :replace
        response = s.backend(SourcebooksRunner.OpenWorkspace(
            s.root, plan.project.name, plan.project.imports,
        ))
        if response isa SourcebooksRunner.ErrorResponse
            import_error = RemoteImportError(response.error.message)
        else
            import_error = nothing
        end
    elseif execution.workspace === :reuse
        cells = Set{UUID}(execution.clear_methods)
        union!(cells, execution.clear_docstrings)
        symbols = collect(Symbol, execution.clear_symbols)
        if !isempty(cells) || !isempty(symbols)
            runner_call_or_error(s, SourcebooksRunner.ClearWorkspace(;
                symbols=symbols,
                cells=collect(UUID, cells),
            ))
        end
    end

    statuses = plan.statuses
    outputs = plan.outputs
    output_runs = plan.output_runs
    summaries = plan.value_summaries
    logs = plan.logs
    diagnostics = plan.diagnostics
    runtimes = plan.runtimes
    blocked = copy(plan.blocked)
    interrupted = nothing
    failed_runs = Set{UUID}()
    if import_error !== nothing
        for id in keys(plan.cells)
            if get(statuses, id, :error) in (:ok, :blocked)
                statuses[id] = :blocked
                delete!(outputs, id)
                delete!(output_runs, id)
                delete!(summaries, id)
                delete!(runtimes, id)
            end
        end
    else
        remaining = copy(execution.rerun)
        chunk_size = max(1, chunk_size)
        while !isempty(remaining)
            processed = UUID[]
            next_cells = Cell[]
            for cell in remaining
                id = cell.id
                status = get(statuses, id, :error)
                if id in blocked || status !== :ok
                    if status === :ok
                        statuses[id] = :blocked
                    end
                    delete!(outputs, id)
                    delete!(output_runs, id)
                    delete!(summaries, id)
                    delete!(runtimes, id)
                    push!(processed, id)
                else
                    push!(next_cells, cell)
                end
            end
            remaining = next_cells
            if on_progress !== nothing && !isempty(processed)
                stats.evaluation_time = (time_ns() - evaluation_started) / 1e9
                commit_remote_session!(s, plan, statuses, outputs, output_runs,
                    summaries, logs, diagnostics, runtimes, import_error, stats)
                on_progress(processed)
            end
            isempty(remaining) && break
            batch = remaining[1:min(chunk_size, length(remaining))]
            specs = SourcebooksRunner.CellSpec[
                remote_cell_spec(s, plan, cell) for cell in batch
            ]
            response = runner_call_or_error(s, SourcebooksRunner.RunCells(specs))
            response isa SourcebooksRunner.RunResponse ||
                error("Runner returned an unexpected run response.")
            results = response.results
            isempty(results) && error("Runner returned no cell results.")
            consumed = 0
            executed = UUID[]
            for (index, result) in enumerate(results)
                cell = batch[index]
                id = cell.id
                consumed = index
                stats.cells_evaluated += 1
                logs[id] = result.logs
                runtimes[id] = result.runtime
                if result.status === :ok
                    statuses[id] = :ok
                    outputs[id] = result.output
                    output_runs[id] = (s.run_counter += 1)
                    summaries[id] = result.values
                else
                    statuses[id] = :error
                    error = result.error
                    message = error === nothing ? "Cell evaluation failed." : error.message
                    kind = error === nothing ? "evaluation_error" : error.code
                    error_type = error === nothing ? "ErrorException" :
                        String(get(error.extra, "type", "ErrorException"))
                    diagnostics[id] = RemoteCellError(kind, message, error_type)
                    push!(failed_runs, id)
                    block_downstream!(plan.topology, statuses, cell)
                    error_type == "InterruptException" && (interrupted = InterruptException())
                end
                push!(executed, id)
            end
            remaining = remaining[(consumed + 1):end]
            if on_progress !== nothing && !isempty(executed)
                stats.evaluation_time = (time_ns() - evaluation_started) / 1e9
                commit_remote_session!(s, plan, statuses, outputs, output_runs,
                    summaries, logs, diagnostics, runtimes, import_error, stats)
                on_progress(executed)
            end
        end
        for id in plan.affected
            if get(statuses, id, :error) === :blocked && haskey(outputs, id)
                delete!(outputs, id)
                delete!(output_runs, id)
                delete!(summaries, id)
                delete!(runtimes, id)
                push!(failed_runs, id)
            end
        end
        if !isempty(failed_runs)
            for id in failed_runs
                delete!(summaries, id)
            end
            failed_symbols = cleared_symbols(plan.definitions, failed_runs)
            if !isempty(failed_symbols) || !isempty(failed_runs)
                runner_call_or_error(s, SourcebooksRunner.ClearWorkspace(;
                    symbols=collect(Symbol, failed_symbols),
                    cells=collect(UUID, failed_runs),
                ))
            end
        end
    end
    stats.evaluation_time = (time_ns() - evaluation_started) / 1e9
    commit_remote_session!(s, plan, statuses, outputs, output_runs, summaries,
        logs, diagnostics, runtimes, import_error, stats)

    interrupted === nothing || throw(interrupted)
    return s
end

"""
    prepare_remote_session(root)

Read and analyze a project on the server and build its session model without
starting a worker or running cells.
"""
function prepare_remote_session(root::AbstractString)
    directory = abspath(String(root))
    isfile(joinpath(directory, "Project.toml")) || throw(ArgumentError(
        "No Project.toml in $(repr(directory)).",
    ))
    source = read_project_files(directory)
    cells = index_project_cells(source.sheets)
    topology_started = time_ns()
    topology = analyze(source)
    topology_time = (time_ns() - topology_started) / 1e9
    stats = SessionStats(length(cells), 0, topology_time, 0.0)
    session = Session(
        source.root,
        source.project,
        source.sheets,
        topology,
        nothing,
        cells,
        copy(topology.statuses),
        Dict{UUID,Any}(),
        Dict{UUID,Vector{CellLog}}(),
        copy(topology.diagnostics),
        Dict{UUID,Set{Symbol}}(),
        Dict{UUID,Set{Method}}(),
        Dict{UUID,Float64}(),
        Dict{Symbol,UUID}(),
        nothing,
        stats,
        Set(source.project.includes),
        0,
        Dict{UUID,Int}(),
        nothing,
        Dict{UUID,Vector{WorkspaceValue}}(),
    )
    record_definitions!(session)
    return session
end

"""
    open_remote_project(root, backend)

Build the server-side session model for a project and run it through a remote
runner backend. The backend is a callable that takes one typed runner request
and returns one typed runner response.
"""
function open_remote_project(root::AbstractString, backend)
    session = prepare_remote_session(root)
    session.backend = backend
    response = backend(SourcebooksRunner.OpenWorkspace(
        session.root, session.project.name, session.project.imports,
    ))
    if response isa SourcebooksRunner.ErrorResponse
        session.import_error = RemoteImportError(response.error.message)
        for (id, status) in session.topology.statuses
            status === :ok && (session.statuses[id] = :blocked)
        end
        record_definitions!(session)
        return session
    end
    response isa SourcebooksRunner.WorkspaceOpened ||
        error("Runner returned an unexpected open response.")
    apply_change!(session; sheets=session.sheets, seeds=Set(keys(session.cells)))
    record_definitions!(session)
    return session
end
