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

Base.showerror(io::IO, err::WorkerActionError) = print(io, err.message)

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
`SourcebooksRunner` there, then serves typed runner requests.
"""
function start_project_worker()
    boot = Base.active_project()
    boot === nothing && throw(ArgumentError(
        "The server has no active project to boot a project worker from.",
    ))
    worker = Malt.Worker(exeflags=["--project=" * boot])
    try
        Malt.remote_eval_fetch(worker, :(using SourcebooksRunner))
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
    try
        Malt.stop(worker; exit_timeout=4, term_timeout=1)
    catch err
        err isa InterruptException && rethrow()
        # A broken transport can prevent Malt from sending the exit request.
        Malt.isrunning(worker) && kill(worker, Base.SIGKILL)
        wait(worker.proc)
    end
    return nothing
end

function stop_running_session!(running::RunningSession)
    workers = lock(running.lock) do
        running.closed = true
        workers = (running.worker, running.starting)
        running.worker = running.starting = nothing
        return workers
    end
    stop_package_job!(running)
    foreach(stop_project_worker, workers)
    # A worker still booting when close began must exit before close returns.
    lock(running.worker_lock) do
        nothing
    end
end

function current_worker(running::RunningSession)
    return lock(running.lock) do
        running.closed && throw(ArgumentError("The project is closed."))
        return running.worker
    end
end

function project_worker_call(f::Function, running::RunningSession)
    worker = current_worker(running)
    worker === nothing && throw(WorkerLostError("The project worker stopped. Restart the project."))
    try
        return f(worker)
    catch err
        error = worker_call_error(err)
        if error isa WorkerLostError
            mark_worker_lost!(running, worker)
            stop_project_worker(worker)
        end
        throw(error)
    end
end

function worker_read(running::RunningSession, kind::AbstractString, data::AbstractDict)
    wait_for_session_active(running)
    return lock(running.worker_lock) do
        session = running.session
        session === nothing &&
            throw(WorkerLostError("The project worker stopped. Restart the project."))
        return session_read(session, kind, data)
    end
end

"""
    restart_worker!(running, session_id)

Open a new worker workspace and hydrate it from the server session model. A
new project creates the server session first. An existing session keeps its
model and reruns it on the new worker.
"""
const HYDRATION_CHUNK_CELLS = 4

function restart_worker!(running::RunningSession, session_id::UUID;
    on_status::Union{Nothing,Function}=nothing,
    on_progress::Union{Nothing,Function}=nothing,
    chunk_size::Int=HYDRATION_CHUNK_CELLS,
)
    return lock(running.worker_lock) do
        old = current_worker(running)
        if worker_alive(old) && running.save_error !== nothing
            throw(ArgumentError("Save the project before reloading its environment. The last save failed."))
        end
        worker = start_project_worker()
        frame = nothing
        session = running.session
        try
            lock(running.lock) do
                running.closed && throw(ArgumentError("The project is closed."))
                running.starting = worker
                running.runner_status = :starting
            end
            backend = request -> runner_call(worker, request)
            session === nothing &&
                throw(ArgumentError("No server session is open."))
            old_backend = session.backend
            set_backend!(session, backend)
            update_runner_status!(running, :hydrating)
            on_status === nothing || on_status(:hydrating)
            try
                restart!(session; on_progress=on_progress, chunk_size=chunk_size)
            catch
                set_backend!(session, old_backend)
                rethrow()
            end
            payload = session_state_payload(session_id, session;
                cache=running.payload_cache)
            frame = lock(running.lock) do
                running.closed && throw(ArgumentError("The project is closed."))
                if !isempty(running.payload)
                    running.version += 1
                    running.seq += 1
                end
                running.runner_status = :ready
                install_payload!(running, payload)
                running.snapshot = snapshot_cells_from_payload(payload)
                running.worker = worker
                running.starting = nothing
                running.save_error = nothing
                return current_session_frame_unlocked(session_id, running)
            end
            persist_snapshot!(running, payload)
        catch
            closed = lock(running.lock) do
                running.starting = nothing
                if running.worker === nothing
                    mark_worker_lost!(running, nothing)
                else
                    running.runner_status = :ready
                end
                return running.closed
            end
            stop_project_worker(worker)
            closed && throw(ArgumentError("The project is closed."))
            rethrow()
        end
        set_backend!(session, session_backend(running))
        stop_project_worker(old)
        return frame
    end
end


"""
    hydrate_session!(state, session_id, running)

Start a project worker in the background and replace the initial server frame
with hydrated results when it is ready.
"""
function hydrate_session!(state::ServerState, session_id::UUID,
    running::RunningSession,
)
    try
        frame = restart_worker!(running, session_id;
            on_status=status -> begin
                lock(running.lock) do
                    running.closed && return
                    running.payload = stale_session_payload(running.payload, "hydrating",
                        running.stale_cells)
                end
                current = current_session_frame(session_id, running)
                broadcast_session!(state, session_id, current)
                broadcast_home!(state)
            end,
            on_progress=ids -> begin
                session = running.session
                session === nothing && return
                payload = session_state_payload(session_id, session;
                    cache=running.payload_cache)
                frame = lock(running.lock) do
                    running.closed && return nothing
                    for id in ids
                        delete!(running.stale_cells, id)
                    end
                    apply_snapshot!(payload, running.snapshot, running.stale_cells)
                    return begin_revision!(session_id, running, running.payload, payload)
                end
                frame === nothing && return
                broadcast_session!(state, session_id, frame)
                broadcast_home!(state)
            end)
        lock(running.lock) do
            running.closed && return
        end
        broadcast_session!(state, session_id, frame)
        broadcast_home!(state)
    catch err
        err isa InterruptException && rethrow()
        closed = lock(running.lock) do
            running.closed && return true
            running.runner_status = :lost
            if !isempty(running.payload)
                running.stale_cells = Set(
                    UUID(id) for id in keys(running.payload["cells"])
                )
                running.payload = stale_session_payload(running.payload, "lost",
                    running.stale_cells)
            end
            return false
        end
        closed && return nothing
        current = current_session_frame(session_id, running)
        broadcast_session!(state, session_id, current)
        broadcast_home!(state)
        @warn "Project hydration failed." session_id=running.root exception=(err, catch_backtrace())
    end
    return nothing
end

"""
    start_session!(state, session_id, running)

Start background hydration for a paused or lost session. The function returns
the current frame at once so the editor can show the starting state. A session
that already starts or runs returns its current frame unchanged.
"""
function start_session!(state::ServerState, session_id::UUID,
    running::RunningSession,
)
    started = Ref(false)
    frame = lock(running.lock) do
        running.closed && throw(ArgumentError("The project is closed."))
        if running.runner_status === :paused || running.runner_status === :lost
            running.runner_status = :starting
            if !isempty(running.payload)
                running.stale_cells = Set(
                    UUID(id) for id in keys(running.payload["cells"])
                )
                running.payload = stale_session_payload(running.payload,
                    "starting", running.stale_cells)
            end
            started[] = true
        end
        return current_session_frame_unlocked(session_id, running)
    end
    if started[]
        @async hydrate_session!(state, session_id, running)
    end
    return frame
end
