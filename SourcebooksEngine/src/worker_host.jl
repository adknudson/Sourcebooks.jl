"""
    WorkerSession

The live engine session and its ID. `payload_cache` caches rendered outputs and
catalog previews between snapshots, and `lock` serializes engine calls.
"""
struct WorkerSession
    session::Session
    id::UUID
    payload_cache::PayloadCache
    lock::ReentrantLock
end

const WORKER_STATE = Ref{Union{Nothing,WorkerSession}}(nothing)
const BOOT_PROJECT = Ref{Union{Nothing,String}}(nothing)

"""
    worker_boot_project()

The project that loaded SourcebooksEngine in this process. The worker keeps it
on `LOAD_PATH` behind the workbook project, so the engine dependencies stay
loadable after the switch.
"""
function worker_boot_project()
    if BOOT_PROJECT[] === nothing
        # SourcebooksEngine is already loaded, so its project cannot change under us.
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

"""
    worker_open(id, root)

Open a workbook project in this worker and return its session payload.
"""
function worker_open(id::AbstractString, root::AbstractString)
    try
        worker_set_project(root)
        session = open_project(root)
        WORKER_STATE[] = WorkerSession(session, UUID(id), PayloadCache(), ReentrantLock())
        return Dict("ok" => true, "snapshot" => worker_snapshot())
    catch err
        err isa InterruptException && rethrow()
        result = worker_error_result(err)
        result === nothing && rethrow()
        return result
    end
end

"""
    worker_snapshot()

Return the current session payload without changing the project.
"""
function worker_snapshot()
    running = WORKER_STATE[]
    running === nothing && throw(ArgumentError("No project is open in this worker."))
    return lock(running.lock) do
        session_state_payload(running.id, running.session; cache=running.payload_cache)
    end
end

function worker_error_payload(err)
    if err isa SheetCycleError
        return Dict{String,Any}(
            "kind" => "sheet_cycle",
            "message" => sprint(showerror, err),
            "sheets" => copy(err.sheets),
            "symbols" => [string(sym) for sym in err.symbols],
            "cells" => [string(cell.id) for cell in err.cells],
        )
    elseif err isa KeyError
        return Dict{String,Any}(
            "kind" => "not_found",
            "message" => "Requested session or cell was not found.",
        )
    elseif err isa ArgumentError
        return Dict{String,Any}(
            "kind" => "invalid_argument",
            "message" => err.msg,
        )
    elseif err isa CellFormatError
        return Dict{String,Any}(
            "kind" => "format_error",
            "message" => err.message,
            "diagnostics" => [copy(diagnostic) for diagnostic in err.diagnostics],
        )
    end
    return nothing
end

function worker_error_result(err)
    error = worker_error_payload(err)
    error === nothing && return nothing
    return Dict{String,Any}("ok" => false, "error" => error)
end

"""
    worker_apply(kind, data)

Apply one mutation to the open session, save the project, and return the new
payload. Expected failures return an error envelope instead of throwing, so the
server keeps the error kind.
"""
function worker_apply(kind::AbstractString, data::AbstractDict)
    running = WORKER_STATE[]
    running === nothing && return Dict{String,Any}(
        "ok" => false,
        "error" => Dict{String,Any}("kind" => "not_found",
            "message" => "No project is open in this worker."),
    )
    return lock(running.lock) do
        extra = try
            session_action!(running.session, kind, data)
        catch err
            if err isa InterruptException
                # The engine can commit the new cell text before it reports the interrupt.
                message = "Evaluation was interrupted. The project was not saved."
                return Dict("ok" => false, "error" => Dict("kind" => "interrupted", "message" => message),
                    "snapshot" => worker_snapshot(), "save_error" => message)
            end
            result = worker_error_result(err)
            result === nothing && rethrow()
            return result
        end
        kind == "restart_project" && empty!(running.payload_cache)
        save_error = nothing
        if kind != "restart_project"
            try
                save_project(running.session)
            catch err
                err isa InterruptException && rethrow()
                save_error = sprint(showerror, err)
            end
        end
        return Dict{String,Any}(
            "ok" => true,
            "snapshot" => worker_snapshot(),
            "extra" => extra,
            "save_error" => save_error,
        )
    end
end

"""
    worker_read(kind, data)

Answer one read-only request against the open session.
"""
function worker_read(kind::AbstractString, data::AbstractDict)
    running = WORKER_STATE[]
    running === nothing && return Dict{String,Any}(
        "ok" => false,
        "error" => Dict{String,Any}("kind" => "not_found",
            "message" => "No project is open in this worker."),
    )
    return lock(running.lock) do
        try
            payload = session_read(running.session, kind, data)
            return Dict{String,Any}("ok" => true, "payload" => payload)
        catch err
            err isa InterruptException && rethrow()
            result = worker_error_result(err)
            result === nothing && rethrow()
            return result
        end
    end
end

"""
    worker_ping()

A cheap liveness answer for the server.
"""
worker_ping() = getpid()
