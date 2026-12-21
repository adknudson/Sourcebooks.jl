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
        "job" => job,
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
    finish_package_job!(state, session_id, running, job, process, io, restart, environment)

Wait for a package operation and publish its final state. A job that a newer
one replaced keeps no state, so a late reader cannot overwrite the pane. When
the job carries pending import lines, a successful run applies them through the
worker mutation path.
"""
function restore_package_environment!(environment)
    changes = filter(environment) do (path, contents)
        current = isfile(path) ? read(path) : nothing
        return current != contents
    end
    isempty(changes) || replace_files(changes)
    return nothing
end

function finish_package_job!(state::ServerState, session_id::UUID, running::RunningSession,
    job::Int, process::Base.Process, io::IO, restart::Bool, environment,
    registry_changed::Bool=false,
)
    read_package_output!(state, session_id, running, job, io)
    status = try
        wait(process)
        lock(running.lock) do
            running.pkg_job == job || return :stale
            running.pkg_status === :interrupted && return :interrupted
            return success(process) ? :ok : :error
        end
    catch err
        err isa InterruptException && rethrow()
        :error
    end
    status === :stale && return nothing

    pending = lock(running.lock) do
        running.pkg_job == job ? running.pending_imports : nothing
    end

    if status !== :ok
        try
            restore_package_environment!(environment)
        catch err
            err isa InterruptException && rethrow()
            status = :error
            record_package_line!(state, session_id, running, job,
                "Could not restore the package environment: $(sprint(showerror, err))")
        end
    elseif pending !== nothing
        try
            worker_mutate!(state, session_id, running, "set_imports",
                Dict{String,Any}("imports" => pending, "environment_changed" => true);
                package_job=job)
        catch err
            err isa InterruptException && rethrow()
            status = :error
            record_package_line!(state, session_id, running, job,
                "Could not apply the imports: $(sprint(showerror, err))")
        end
    elseif restart
        try
            frame = restart_worker!(running, session_id)
            broadcast_session!(state, session_id, frame)
            broadcast_home!(state)
        catch err
            err isa InterruptException && rethrow()
            status = :error
            record_package_line!(state, session_id, running, job,
                "Could not reload the package environment: $(sprint(showerror, err))")
        end
    end
    if status === :ok && registry_changed
        reset_registry_cache!()
    end
    label = lock(running.lock) do
        running.pkg_job == job || return nothing
        running.pkg_process = nothing
        running.pkg_status = status
        running.pending_imports = nothing
        return running.pkg_label
    end
    label === nothing && return nothing
    broadcast_package!(state, session_id, Dict(
        "type" => "pkg_done",
        "job" => job,
        "label" => label,
        "status" => string(status),
        "done" => true,
    ))
    return nothing
end

"""
    start_package_job!(state, session_id, running; label, cmd, restart, imports)

Start one package operation in a child process and stream its output. Only one
job runs per session, so the second request fails with an argument error. When
`imports` is set, a successful job applies those lines to the session.
"""
function package_environment_snapshot(root::AbstractString)
    env = Pkg.Types.EnvCache(joinpath(root, "Project.toml"))
    paths = String[env.project_file]
    for path in (env.manifest_file, joinpath(root, "Manifest.toml"))
        path in paths || push!(paths, path)
    end
    return map(path -> path => (isfile(path) ? read(path) : nothing), paths)
end

"""
    start_package_job!(state, session_id, running; label, cmd, restart, imports,
        environment, registry_changed)

Start one package operation in a child process and stream its output. Only one
job runs per session, so the second request fails with an argument error. Every
job snapshots `Project.toml` and `Manifest.toml` before it starts and restores
the previous bytes when it fails. Pass `environment` when the caller already
took the snapshot before writing a file. When `imports` is set, a successful job
applies those lines to the session.
"""
function start_package_job!(state::ServerState, session_id::UUID, running::RunningSession;

    label::AbstractString, cmd::Cmd, restart::Bool=false,
    imports::Union{Nothing,AbstractVector{<:AbstractString}}=nothing,
    environment=nothing, registry_changed::Bool=false,
)
    wait_for_session_active(running)
    job, process, pipe, snapshot = lock(running.worker_lock) do
        lock(running.lock) do
            running.closed && throw(ArgumentError("The project is closed."))
            check_import_job(running, nothing)
            snapshot = environment === nothing ?
                package_environment_snapshot(running.root) : environment
            pipe = Pipe()
            process = try
                Base.run(pipeline(cmd; stdout=pipe, stderr=pipe); wait=false)
            catch
                restore_package_environment!(snapshot)
                rethrow()
            end
            close(pipe.in)
            running.pkg_job += 1
            running.pkg_lines = String[]
            running.pkg_status = :running
            running.pkg_label = String(label)
            running.pending_imports = imports === nothing ? nothing : String.(imports)
            running.pkg_process = process
            return running.pkg_job, process, pipe, snapshot
        end
    end
    @async finish_package_job!(state, session_id, running, job, process, pipe.out, restart,
        snapshot, registry_changed)
    return job
end

"""
    import_sync_label(additions, removals)

The package output label for one import sync.
"""
function import_sync_label(additions, removals)
    parts = String[]
    isempty(additions) || push!(parts, "add " * join(additions, ", "))
    isempty(removals) || push!(parts, "remove " * join(removals, ", "))
    return isempty(parts) ? "apply imports" : join(parts, "; ")
end

"""
    start_import_sync!(state, session_id, running, lines; additions, removals, cmd)

Run one child process that fixes the package environment, then apply the
import lines on success. `cmd` lets a test replace the real Pkg command.
"""
function start_import_sync!(state::ServerState, session_id::UUID, running::RunningSession,
    lines::AbstractVector{<:AbstractString};
    additions, removals, cmd::Cmd,
)
    label = import_sync_label(additions, removals)
    job = start_package_job!(state, session_id, running; label, cmd, imports=lines)
    return job, label
end

"""
    start_project_text_job!(state, session_id, running, text; label, cmd, restart)

Snapshot the environment, write `Project.toml` atomically, then start a package
job that resolves and instantiates it. The snapshot is taken before the write so
a resolver failure restores the previous file bytes.
"""
function start_project_text_job!(state::ServerState, session_id::UUID,
    running::RunningSession, text::AbstractString;
    label::AbstractString, cmd::Cmd, restart::Bool=true,
)
    return lock(running.worker_lock) do
        lock(running.lock) do
            running.closed && throw(ArgumentError("The project is closed."))
            check_import_job(running, nothing)
        end
        snapshot = package_environment_snapshot(running.root)
        project_path = joinpath(running.root, "Project.toml")
        try
            replace_files([project_path => String(text)])
            job = start_package_job!(state, session_id, running; label, cmd, restart,
                environment=snapshot)
            return job
        catch
            try
                restore_package_environment!(snapshot)
            catch err
                err isa InterruptException && rethrow()
            end
            rethrow()
        end
    end
end

"""
    apply_project_toml(state, session_id, running, text; revision, command)

Validate and save a whole `Project.toml`, then resolve, instantiate, and restart
the worker. When `revision` is set, the write is refused unless the file on disk
still matches the revision the editor loaded.
"""
function apply_project_toml(state::ServerState, session_id::UUID,
    running::RunningSession, text::AbstractString;
    revision::Union{Nothing,AbstractString}=nothing,
    command::Union{Nothing,Cmd}=nothing,
)
    wait_for_session_active(running)
    return lock(running.worker_lock) do
        lock(running.lock) do
            running.closed && throw(ArgumentError("The project is closed."))
            check_import_job(running, nothing)
        end
        project_writable(running.root) ||
            throw(ArgumentError("The project files are read-only."))
        clean = validate_project_toml_text(text)
        if revision !== nothing
            current = read_text_file_payload(running.root, "Project.toml")
            current["revision"] == String(revision) || throw(ArgumentError(
                "Project.toml changed on disk since the editor opened it. Reload it before saving.",
            ))
        end
        cmd = command === nothing ? environment_apply_command(running.root) : command
        job = start_project_text_job!(state, session_id, running, clean;
            label="update Project.toml", cmd=cmd, restart=true)
        return job, "update Project.toml"
    end
end

"""
    apply_environment_text_file(state, session_id, running, relative, text; revision,
        overwrite, label, command)

Save raw `Project.toml` or `Manifest.toml` text, then resolve, instantiate, and
restart the worker. When the package job fails, the previous environment files
are restored.
"""
function apply_environment_text_file(state::ServerState, session_id::UUID,
    running::RunningSession, relative::AbstractString, text::AbstractString;
    revision::Union{Nothing,AbstractString}=nothing,
    overwrite::Bool=false,
    label::AbstractString,
    command::Union{Nothing,Cmd}=nothing,
)
    wait_for_session_active(running)
    return lock(running.worker_lock) do
        lock(running.lock) do
            running.closed && throw(ArgumentError("The project is closed."))
            check_import_job(running, nothing)
        end
        snapshot = package_environment_snapshot(running.root)
        try
            payload = write_text_file_payload(running.root, relative, text;
                revision=revision, overwrite=overwrite)
            cmd = command === nothing ? environment_apply_command(running.root) : command
            job = start_package_job!(state, session_id, running; label, cmd,
                restart=true, environment=snapshot)
            return job, String(label), payload
        catch
            try
                restore_package_environment!(snapshot)
            catch err
                err isa InterruptException && rethrow()
            end
            rethrow()
        end
    end
end

"""
    apply_package_compat(state, session_id, running, name, action; value, command)

Apply one version-picker choice to `Project.toml`, then resolve, instantiate,
and restart the worker. Validation happens before the file write.
"""
function apply_package_compat(state::ServerState, session_id::UUID,
    running::RunningSession, name::AbstractString, action::AbstractString;
    value::AbstractString="", command::Union{Nothing,Cmd}=nothing,
)
    wait_for_session_active(running)
    return lock(running.worker_lock) do
        lock(running.lock) do
            running.closed && throw(ArgumentError("The project is closed."))
            check_import_job(running, nothing)
        end
        project_writable(running.root) ||
            throw(ArgumentError("The project files are read-only."))
        project_path = joinpath(running.root, "Project.toml")
        isfile(project_path) || throw(ArgumentError("Project.toml not found."))
        original = read(project_path, String)
        updated = compat_choice_text(original, name, action; value=value)
        label = action == "version" ? "$(name) $(value)" : "$(name) $(action)"
        cmd = command === nothing ? environment_apply_command(running.root) : command
        job = start_project_text_job!(state, session_id, running, updated;
            label=label, cmd=cmd, restart=true)
        return job, label
    end
end

"""
    apply_imports(state, session_id, running, lines; command, sender_id)

Validate the import lines, remove unused dependencies, install missing ones,
then apply the lines. A direct apply returns the new frame. A sync job returns
`frame = nothing` and finishes in the background.
"""
function apply_imports(state::ServerState, session_id::UUID, running::RunningSession,
    lines;
    command::Union{Nothing,Cmd}=nothing,
    sender_id::Union{Nothing,UUID}=nothing,
)
    wait_for_session_active(running)
    return lock(running.worker_lock) do
        check_import_job(running, nothing)
        clean = normalize_import_lines(lines)
        statuses = import_status(running.root, clean)
        unknown = [entry["name"] for entry in statuses if entry["status"] == "unknown"]
        if !isempty(unknown)
            throw(ArgumentError("No registry lists the package $(join(repr.(unknown), ", "))."))
        end
        additions = [entry["name"] for entry in statuses if entry["status"] == "missing"]
        removals = unreferenced_dependencies(running.root, clean)
        if isempty(additions) && isempty(removals)
            frame, extra = worker_mutate!(state, session_id, running, "set_imports",
                Dict{String,Any}("imports" => clean); sender_id=sender_id)
            return (frame=frame, extra=extra, label="", job=nothing)
        end
        cmd = command === nothing ? import_sync_command(running.root, additions, removals) : command
        job, label = start_import_sync!(state, session_id, running, clean;
            additions=additions, removals=removals, cmd=cmd)
        return (frame=nothing, extra=Dict{String,Any}(), label=label, job=job)
    end
end

function check_import_job(running::RunningSession, job)
    lock(running.lock) do
        if running.pkg_process !== nothing && running.pkg_job != job
            throw(ArgumentError("A package operation is already running."))
        end
    end
    return nothing
end

"""
    stop_package_job!(running)

Kill the running package operation, if any. The reader task publishes the
`interrupted` state when the process exits.
"""
function stop_package_job!(running::RunningSession)
    process = lock(running.lock) do
        process = running.pkg_process
        (process === nothing || !Base.process_running(process)) && return nothing
        running.pkg_status = :interrupted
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
        status = running.pkg_process === nothing ? running.pkg_status : :running
        Dict{String,Any}(
            "type" => "pkg_state",
            "job" => running.pkg_job,
            "label" => running.pkg_label,
            "status" => string(status),
            "lines" => copy(running.pkg_lines),
        )
    end
end
