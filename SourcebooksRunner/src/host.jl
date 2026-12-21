const BOOT_PROJECT = Ref{Union{Nothing,String}}(nothing)

"""
    worker_boot_project()

Return the project that loaded SourcebooksRunner in this process. The worker
keeps it on `LOAD_PATH` behind the workbook project, so runner dependencies
stay loadable after the project switch.
"""
function worker_boot_project()
    if BOOT_PROJECT[] === nothing
        # SourcebooksRunner is already loaded, so its project cannot change under us.
        BOOT_PROJECT[] = Base.active_project()
    end
    return BOOT_PROJECT[]
end

"""
    worker_set_project(root)

Point this worker at a workbook project. The workbook environment wins for
shared names, and the boot project stays behind it as a fallback.
"""
function worker_set_project(root::AbstractString)
    directory = abspath(String(root))
    project = joinpath(directory, "Project.toml")
    isfile(project) || throw(ArgumentError("No Project.toml in $(repr(directory))."))
    boot = worker_boot_project()
    boot === nothing && throw(ArgumentError("The worker has no boot project."))

    Base.ACTIVE_PROJECT[] = project
    empty!(LOAD_PATH)
    push!(LOAD_PATH, "@")
    push!(LOAD_PATH, boot)
    push!(LOAD_PATH, "@stdlib")
    return nothing
end

mutable struct RunnerState
    workspace::Union{Nothing,Workspace}
    lock::ReentrantLock
end

const RUNNER_STATE = RunnerState(nothing, ReentrantLock())

function require_workspace()
    workspace = RUNNER_STATE.workspace
    workspace === nothing && throw(KeyError(:workspace))
    return workspace
end

function workspace_import_path(workspace::Workspace, module_name::String)
    return joinpath(workspace.root, "src", module_name * ".jl")
end

function formatted_cell_output(result::CellRunResult)
    result.status === :ok || return nothing
    value = result.output
    value === nothing && return nothing
    value isa Function && !isempty(result.methods) && return function_output(value)
    return render_cell_output(value)
end

function open_workspace!(request::OpenWorkspace)
    worker_set_project(request.root)
    workspace = Workspace(request.module_name; root=request.root)
    failure = evaluate_import_lines(workspace.mod, request.imports,
        workspace_import_path(workspace, workspace.name))
    if failure !== nothing
        RUNNER_STATE.workspace = nothing
        return ErrorResponse(RunnerError(
            "import_error",
            sprint(showerror, failure),
        ))
    end
    RUNNER_STATE.workspace = workspace
    return WorkspaceOpened()
end

function reset_workspace!(request::ResetWorkspace)
    workspace = require_workspace()
    reset_workspace!(workspace; name=request.module_name)
    failure = evaluate_import_lines(workspace.mod, request.imports,
        workspace_import_path(workspace, workspace.name))
    failure === nothing && return WorkspaceReset()
    return ErrorResponse(RunnerError(
        "import_error",
        sprint(showerror, failure),
    ))
end

function run_cells!(request::RunCells)
    workspace = require_workspace()
    results = CellResult[]
    for spec in request.cells
        result = evaluate_cell!(workspace, spec.cell_id, spec.code, spec.path,
            spec.method_paths)
        error = result.failure === nothing ? nothing : RunnerError(
            "evaluation_error",
            sprint(showerror, result.failure),
            Dict{String,Any}("type" => string(nameof(typeof(result.failure)))),
        )
        push!(results, CellResult(
            spec.cell_id,
            result.status,
            formatted_cell_output(result),
            error,
            result.logs,
            result.runtime,
        ))
        result.status === :ok || break
    end
    return RunResponse(results)
end

function complete!(request::CompleteRequest)
    workspace = require_workspace()
    payload = completions_payload(request.code, request.offset, workspace.mod,
        workspace.root; operators=request.operators)
    return CompleteResponse(payload)
end

function docs!(request::DocsRequest)
    workspace = require_workspace()
    return DocsResponse(docs_payload(workspace.mod, request.query))
end

function output_page!(request::OutputPageRequest)
    workspace = require_workspace()
    return OutputPageResponse(output_page(workspace, request.cell_id, request.page))
end

dispatch_request(request::OpenWorkspace) = open_workspace!(request)
dispatch_request(request::ResetWorkspace) = reset_workspace!(request)
dispatch_request(request::RunCells) = run_cells!(request)
dispatch_request(request::CompleteRequest) = complete!(request)
dispatch_request(request::DocsRequest) = docs!(request)
dispatch_request(request::OutputPageRequest) = output_page!(request)
dispatch_request(request::ClearWorkspace) = begin
    clear_workspace!(require_workspace();
        symbols=Set{Symbol}(request.symbols),
        cells=Set{UUID}(request.cells))
    WorkspaceCleared()
end
dispatch_request(::CloseWorkspace) = begin
    RUNNER_STATE.workspace = nothing
    WorkspaceClosed()
end
dispatch_request(::Ping) = Pong(getpid())

function runner_error_response(err)
    if err isa KeyError
        return ErrorResponse(RunnerError(
            "not_found",
            "No workspace is open in this worker.",
        ))
    elseif err isa ArgumentError
        return ErrorResponse(RunnerError("invalid_argument", err.msg))
    end
    return nothing
end

"""
    handle_request(request)

Handle one typed runner request. Expected failures return an
[`ErrorResponse`](@ref); unexpected failures throw so the server can report a
worker failure.
"""
function handle_request(request::RunnerRequest)
    return lock(RUNNER_STATE.lock) do
        try
            return dispatch_request(request)
        catch err
            err isa InterruptException && rethrow()
            response = runner_error_response(err)
            response === nothing && rethrow()
            return response
        end
    end
end
