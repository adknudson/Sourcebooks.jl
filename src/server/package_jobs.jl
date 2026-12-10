const PKG_OUTPUT_LIMIT = 2000
const PKG_LINE_CHARS = 4000
const PACKAGE_NAME_PATTERN = r"^[A-Za-z][A-Za-z0-9_]*$"
const PACKAGE_OPERATIONS = ("instantiate", "resolve", "add", "update")

"""
    package_operation_command(root, op, names)

Build the `julia` command for one package operation on a project. The child
process activates the project, so the server process never changes its own
environment. `--color=yes` keeps Pkg's ANSI colors on a pipe.
"""
function package_operation_command(root::AbstractString, op::AbstractString,
    names::AbstractVector{<:AbstractString}=String[],
)
    op in PACKAGE_OPERATIONS || throw(ArgumentError("Unknown package operation $(repr(op))."))
    clean = String[]
    for name in names
        occursin(PACKAGE_NAME_PATTERN, name) ||
            throw(ArgumentError("Invalid package name $(repr(name))."))
        push!(clean, String(name))
    end
    if op == "add" && isempty(clean)
        throw(ArgumentError("Add needs at least one package name."))
    end

    names_expr = "[" * join(repr.(clean), ", ") * "]"
    expression = if op == "instantiate"
        "using Pkg; Pkg.instantiate()"
    elseif op == "resolve"
        "using Pkg; Pkg.resolve()"
    elseif op == "add"
        "using Pkg; Pkg.add([Pkg.PackageSpec(name = name) for name in $names_expr])"
    else
        isempty(clean) ? "using Pkg; Pkg.update()" : "using Pkg; Pkg.update($names_expr)"
    end

    return `$(Base.julia_cmd()) --startup-file=no --color=yes --project=$(String(root)) -e $expression`
end

package_job_label(op::AbstractString, names::AbstractVector{<:AbstractString}) =
    isempty(names) ? String(op) : op * " " * join(names, ", ")

function package_clients(state::ServerState, session_id::UUID)
    return lock(state.lock) do
        ClientConnection[
            client for client in values(state.clients)
            if client.session_id == session_id
        ]
    end
end

function broadcast_package!(state::ServerState, session_id::UUID, message)
    clients = package_clients(state, session_id)
    isempty(clients) && return nothing
    return broadcast_clients!(state, clients, message)
end

function record_package_line!(state::ServerState, session_id::UUID, running::RunningSession,
    job::Int, line::AbstractString,
)
    text = length(line) > PKG_LINE_CHARS ? first(line, PKG_LINE_CHARS) * "…" : String(line)
    label = lock(running.lock) do
        running.pkg_job == job || return nothing
        push!(running.pkg_lines, text)
        length(running.pkg_lines) > PKG_OUTPUT_LIMIT && popfirst!(running.pkg_lines)
        return running.pkg_label
    end
    label === nothing && return nothing
    return broadcast_package!(state, session_id, Dict(
        "type" => "pkg_output",
        "label" => label,
        "line" => text,
        "done" => false,
    ))
end

"""
    read_package_output!(state, session_id, running, job, io)

Forward every line that the child process writes. A package server redraws
progress with a carriage return, so both `\\r` and `\\n` end a line.
"""
function read_package_output!(state::ServerState, session_id::UUID, running::RunningSession,
    job::Int, io::IO,
)
    buffer = IOBuffer()
    while !eof(io)
        chunk = try
            readavailable(io)
        catch err
            err isa InterruptException && rethrow()
            break
        end
        if isempty(chunk)
            yield()
            continue
        end
        for byte in chunk
            if byte == 0x0a || byte == 0x0d
                record_package_line!(state, session_id, running, job, String(take!(buffer)))
            else
                write(buffer, byte)
            end
        end
    end
    leftover = String(take!(buffer))
    isempty(leftover) || record_package_line!(state, session_id, running, job, leftover)
    return nothing
end

"""
    finish_package_job!(state, session_id, running, job, process, io)

Wait for a package operation and publish its final state. A job that a newer
one replaced keeps no state, so a late reader cannot overwrite the pane.
"""
function finish_package_job!(state::ServerState, session_id::UUID, running::RunningSession,
    job::Int, process::Base.Process, io::IO,
)
    read_package_output!(state, session_id, running, job, io)
    status = try
        wait(process)
        lock(running.lock) do
            running.pkg_job == job || return :stale
            running.pkg_process = nothing
            running.pkg_status === :interrupted && return :interrupted
            running.pkg_status = success(process) ? :ok : :error
            return running.pkg_status
        end
    catch err
        err isa InterruptException && rethrow()
        :error
    end
    status === :stale && return nothing

    label, restart = lock(running.lock) do
        return (running.pkg_label, running.pkg_restart)
    end
    broadcast_package!(state, session_id, Dict(
        "type" => "pkg_done",
        "label" => label,
        "status" => string(status),
        "done" => true,
    ))

    # The environment changed, so the running worker would keep the old one.
    # Reopen the project in a fresh worker and publish the new session.
    if restart && status === :ok
        lock(running.lock) do
            running.pkg_restart = false
        end
        try
            frame = restart_worker!(running, session_id)
            broadcast_session!(state, session_id, frame)
            broadcast_home!(state)
        catch err
            err isa InterruptException && rethrow()
            @warn "The project worker could not restart after a package change." exception=(err, catch_backtrace())
            mark_worker_lost!(running, err)
        end
    end
    return nothing
end

"""
    start_package_job!(state, session_id, running; label, cmd)

Start one package operation in a child process and stream its output. Only one
job runs per session, so the second request fails with an argument error.
"""
function start_package_job!(state::ServerState, session_id::UUID, running::RunningSession;
    label::AbstractString, cmd::Cmd, restart::Bool=false,
)
    job, process, pipe = lock(running.lock) do
        running.pkg_process === nothing ||
            throw(ArgumentError("A package operation is already running."))
        running.pkg_job += 1
        running.pkg_lines = String[]
        running.pkg_status = :running
        running.pkg_label = String(label)
        running.pkg_restart = restart
        pipe = Pipe()
        # `run` names the launcher in this module, so the process call is explicit.
        process = Base.run(pipeline(cmd; stdout=pipe, stderr=pipe); wait=false)
        close(pipe.in)
        running.pkg_process = process
        return running.pkg_job, process, pipe
    end
    @async finish_package_job!(state, session_id, running, job, process, pipe.out)
    return job
end

"""
    stop_package_job!(running)

Kill the running package operation, if any. The reader task publishes the
`interrupted` state when the process exits.
"""
function stop_package_job!(running::RunningSession)
    process = lock(running.lock) do
        running.pkg_status === :running && (running.pkg_status = :interrupted)
        process = running.pkg_process
        running.pkg_process = nothing
        return process
    end
    process === nothing && return false
    try
        Base.process_running(process) && kill(process)
    catch err
        err isa Base.ProcessFailedException || rethrow()
    end
    return true
end

function package_state_payload(running::RunningSession)
    return lock(running.lock) do
        Dict{String,Any}(
            "type" => "pkg_state",
            "label" => running.pkg_label,
            "status" => string(running.pkg_status),
            "lines" => copy(running.pkg_lines),
        )
    end
end
