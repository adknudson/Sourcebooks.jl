"""
    WorkerActionError

A structured failure that the project worker reported for one action. The
server turns it back into the WebSocket error code the UI expects.
"""
struct WorkerActionError <: Exception
    code::String
    message::String
    extra::Dict{String,Any}
end

function WorkerActionError(error::AbstractDict)
    code = get(error, "kind", "internal")
    message = get(error, "message", "Action failed.")
    extra = Dict{String,Any}(error)
    delete!(extra, "kind")
    delete!(extra, "message")
    return WorkerActionError(String(code), String(message), extra)
end

"""
    WorkerLostError

The project worker is gone or unreachable. The session keeps its last payload
until the user restarts the project.
"""
struct WorkerLostError <: Exception
    message::String
end

struct SaveFailedError <: Exception
    message::String
end

function worker_call_error(err)
    err isa InterruptException && rethrow()
    if err isa Malt.TerminatedWorkerException || err isa Base.IOError
        return WorkerLostError("The project worker stopped. Restart the project.")
    end
    return err
end

function worker_alive(worker)
    return worker !== nothing && Malt.isrunning(worker)
end

"""
    start_project_worker()

Start one Malt worker in the server's boot environment. The worker loads
Sourcebooks there, then points itself at a workbook project.
"""
function start_project_worker()
    boot = Base.active_project()
    boot === nothing && throw(ArgumentError(
        "The server has no active project to boot a project worker from.",
    ))
    worker = Malt.Worker(exeflags=["--project=" * boot])
    try
        Malt.remote_eval_fetch(worker, :(using Sourcebooks))
    catch
        stop_project_worker(worker)
        rethrow()
    end
    return worker
end

"""
    stop_project_worker(worker)

Stop a worker, with a short grace period before a hard kill. A busy worker does
not answer a stop message, so the kill is the only way out of a tight loop.
"""
function stop_project_worker(worker)
    worker === nothing && return nothing
    task = @async try
        Malt.stop(worker)
    catch err
        err isa InterruptException || nothing
    end
    if timedwait(() -> istaskdone(task), 5.0; pollint=0.05) == :timed_out
        try
            Base.kill(worker.proc, Base.SIGKILL)
        catch
        end
    end
    return nothing
end

function call_worker_open(worker, id::UUID, root::AbstractString, opened::AbstractString)
    return Malt.remote_eval_fetch(
        worker,
        :(Sourcebooks.worker_open($(string(id)), $root, $opened)),
    )
end

function call_worker_apply(worker, kind::AbstractString, data::AbstractDict)
    return Malt.remote_eval_fetch(
        worker,
        :(Sourcebooks.worker_apply($(String(kind)), $data)),
    )
end

function call_worker_read(worker, kind::AbstractString, data::AbstractDict)
    return Malt.remote_eval_fetch(
        worker,
        :(Sourcebooks.worker_read($(String(kind)), $data)),
    )
end

function call_worker_ping(worker)
    return Malt.remote_eval_fetch(worker, :(Sourcebooks.worker_ping()))
end

function call_worker_snapshot(worker)
    return Malt.remote_eval_fetch(worker, :(Sourcebooks.worker_snapshot()))
end

function call_worker_restart(worker)
    return Malt.remote_eval_fetch(worker, :(Sourcebooks.worker_restart()))
end

"""
    worker_read(running, kind, data)

Forward one read-only request to the project worker.
"""
function worker_read(running::RunningSession, kind::AbstractString, data::AbstractDict)
    worker = running.worker
    worker === nothing && throw(WorkerLostError(
        "The project worker is not running. Restart the project.",
    ))
    result = try
        call_worker_read(worker, kind, data)
    catch err
        error = worker_call_error(err)
        error isa WorkerLostError && mark_worker_lost!(running, error)
        throw(error)
    end
    if get(result, "ok", false) !== true
        throw(WorkerActionError(dict_field(result, "error")))
    end
    return dict_field(result, "payload")
end

function mark_worker_lost!(running::RunningSession, err)
    worker = lock(running.lock) do
        running.crashed = sprint(showerror, err)
        worker = running.worker
        running.worker = nothing
        return worker
    end
    worker === nothing || @async stop_project_worker(worker)
    return nothing
end

"""
    recover_worker!(state, session_id, running; sender_id)

Start a fresh worker for a lost session, open the saved project, and publish a
structural frame. The open reruns the runnable cells.
"""
function recover_worker!(state::ServerState, session_id::UUID, running::RunningSession;
    sender_id::Union{Nothing,UUID}=nothing,
)
    # Boot and open outside the session lock, so a page that subscribes while
    # the project reloads is not blocked behind a slow start.
    worker = start_project_worker()
    snapshot = try
        call_worker_open(worker, session_id, running.root, running.opened_at)
    catch
        stop_project_worker(worker)
        rethrow()
    end
    frame = lock(running.lock) do
        old = running.worker
        old === nothing || @async stop_project_worker(old)
        running.worker = worker
        running.crashed = nothing
        running.save_error = nothing
        running.last_saved = timestamp()
        payload = Dict{String,Any}(snapshot)
        running.version += 1
        running.seq += 1
        payload["opened_at"] = running.opened_at
        payload["last_saved"] = running.last_saved
        payload["version"] = running.version
        payload["layout"] = running.layout
        payload["layout_version"] = running.layout_version
        running.payload = payload
        return SessionFrame("structural", running.seq, running.version, payload)
    end
    broadcast_session!(state, session_id, frame; exclude_client=sender_id)
    broadcast_home!(state)
    return frame
end

"""
    restart_worker!(running)

Stop the current worker and boot a new one without opening a project. Used by
the package sync path, which reopens the project after the environment changes.
"""
function restart_worker!(running::RunningSession, session_id::UUID)
    # Build the replacement first, so edits keep working on the old worker
    # until the new environment is ready.
    worker = start_project_worker()
    snapshot = try
        call_worker_open(worker, session_id, running.root, running.opened_at)
    catch
        stop_project_worker(worker)
        rethrow()
    end
    old, frame = lock(running.lock) do
        old = running.worker
        running.worker = worker
        running.crashed = nothing
        running.last_saved = timestamp()
        payload = Dict{String,Any}(snapshot)
        running.version += 1
        running.seq += 1
        payload["opened_at"] = running.opened_at
        payload["last_saved"] = running.last_saved
        payload["version"] = running.version
        payload["layout"] = running.layout
        payload["layout_version"] = running.layout_version
        running.payload = payload
        return old, SessionFrame("structural", running.seq, running.version, payload)
    end
    old === nothing || stop_project_worker(old)
    return frame
end
