"""
    RunningSession

A live `Session`, when the launcher opened it, when it last saved, and a lock
that serializes edits and snapshots for this session. `layout` caches the
opaque browser layout string, and `layout_version` lets clients ignore an older
snapshot after a newer layout message. `version` advances when the structure of
the session changes, and `seq` advances with every revision frame. The package
job fields hold the newest terminal lines, the job state, its label, the child
process, and a job number that marks a reader as current.
"""
mutable struct RunningSession
    const session::Session
    const opened_at::String
    last_saved::String
    has_unsaved_changes::Bool
    layout::Union{Nothing,String}
    layout_version::Int
    version::Int
    seq::Int
    const lock::ReentrantLock
    pkg_lines::Vector{String}
    pkg_status::Symbol
    pkg_label::String
    pkg_process::Union{Nothing,Base.Process}
    pkg_job::Int
end

RunningSession(session::Session, opened_at::String, layout::Union{Nothing,String}=nothing) =
    RunningSession(session, opened_at, opened_at, false, layout, 0, 0, 0, ReentrantLock(),
        String[], :idle, "", nothing, 0)

"""
    ClientConnection

One connected WebSocket client. `send_lock` serializes writes so concurrent
updates never interleave frames on the same socket. `session_id` tracks the
session that this socket watches, if any.
"""
mutable struct ClientConnection
    const id::UUID
    const ws::Any
    const send_lock::ReentrantLock
    session_id::Union{Nothing,UUID}
end

"""
    ServerState

Everything one local server owns: the resolved options, the bound port, the
session token, the recent projects file, live sessions, and connected WebSocket
clients. `lock` protects `sessions` and `clients`. `load_lock` serializes project
opens and creates without blocking status reads.
"""
mutable struct ServerState
    options::SourcebooksOptions
    port::Int
    token::String
    config_path::String
    frontend_dir::String
    sessions::Dict{UUID,RunningSession}
    clients::Dict{UUID,ClientConnection}
    lock::ReentrantLock
    load_lock::ReentrantLock
    http::Union{Nothing,HTTP.Server}
end

random_token() = Random.randstring(32)

timestamp(now::Dates.DateTime=Dates.now()) = Dates.format(now, TIMESTAMP_FORMAT)

const FRONTEND_DIR = @path joinpath(@__DIR__, "..", "..", "frontend")

"""
    default_frontend_dir()

The `frontend/` directory shipped next to the package source. `@path` records
the location so assets still resolve inside a sysimage or a moved depot.
"""
default_frontend_dir() = FRONTEND_DIR

function is_disconnection_exception(err)
    return err isa Base.IOError ||
        err isa Base.SystemError ||
        err isa EOFError ||
        err isa HTTP.WebSockets.WebSocketError ||
        (err isa ArgumentError && occursin("closed", err.msg))
end

function listen_server(handler, host::String, port::Union{Nothing,Integer}, port_hint::Integer)
    if port !== nothing
        return HTTP.listen!(handler, host, Int(port))
    end

    candidate = Int(port_hint)
    while true
        try
            return HTTP.listen!(handler, host, candidate)
        catch err
            (err isa HTTP.AddressInUseError && candidate < typemax(UInt16)) || rethrow()
            candidate += 1
        end
    end
end

"""
    start_server(; options=SourcebooksOptions(), port=nothing,
        token=random_token(), config_path=default_config_path(),
        frontend_dir=default_frontend_dir())

Bind the local HTTP and WebSocket server in the background and return its
state. The listen address comes from `options.host`. When `port` is `nothing`,
the server uses `options.port` as an exact port if it is set. Otherwise it
scans upward from `options.port_hint` until it finds a free port. A `port` of
`0` asks the operating system for a free port.
"""
function start_server(;
    options::SourcebooksOptions=SourcebooksOptions(),
    port::Union{Nothing,Integer}=nothing,
    token::AbstractString=random_token(),
    config_path::AbstractString=default_config_path(),
    frontend_dir::AbstractString=default_frontend_dir(),
)
    root = abspath(String(frontend_dir))
    isdir(root) || throw(ArgumentError("Frontend directory not found at $root."))
    isempty(token) && throw(ArgumentError("The session token cannot be empty."))

    exact_port = port === nothing ? options.port : Int(port)
    state = ServerState(
        options,
        exact_port === nothing ? options.port_hint : exact_port,
        String(token),
        abspath(String(config_path)),
        root,
        Dict{UUID,RunningSession}(),
        Dict{UUID,ClientConnection}(),
        ReentrantLock(),
        ReentrantLock(),
        nothing,
    )
    streamed_app = build_http_handler(state)
    # Keep the server handle so `stop_server!` can close it.
    state.http = listen_server(
        stream -> handle_stream(state, streamed_app, stream),
        state.options.host,
        exact_port,
        options.port_hint,
    )
    state.port = state.http.bound_port
    return state
end

"""
    stop_server!(state)

Close connected WebSocket clients, stop the HTTP server, and forget the running
sessions.
"""
function stop_server!(state::ServerState)
    clients = lock(state.lock) do
        snapshot = collect(values(state.clients))
        empty!(state.clients)
        return snapshot
    end
    for client in clients
        try
            close(client.ws)
        catch err
            is_disconnection_exception(err) || @debug "Failed to close WebSocket client" exception=err
        end
    end

    server = state.http
    state.http = nothing
    server === nothing || HTTP.forceclose(server)
    sessions = lock(state.lock) do
        snapshot = collect(values(state.sessions))
        empty!(state.sessions)
        return snapshot
    end
    for running in sessions
        stop_package_job!(running)
    end
    return state
end

function register_client!(state::ServerState, ws; session_id::Union{Nothing,UUID}=nothing)
    client = ClientConnection(uuid4(), ws, ReentrantLock(), session_id)
    lock(state.lock) do
        state.clients[client.id] = client
    end
    return client
end

function set_client_session!(state::ServerState, client::ClientConnection, session_id::Union{Nothing,UUID})
    lock(state.lock) do
        client.session_id = session_id
    end
    return client
end

function unregister_client!(state::ServerState, id::UUID)
    lock(state.lock) do
        delete!(state.clients, id)
    end
    return nothing
end

function get_running_session(state::ServerState, id::UUID)
    return lock(state.lock) do
        get(state.sessions, id, nothing)
    end
end

function send_ws_msgpack(client::ClientConnection, payload)
    bytes = pack_msgpack(payload)
    return lock(client.send_lock) do
        try
            HTTP.WebSockets.isclosed(client.ws) && return false
            HTTP.WebSockets.send(client.ws, bytes)
            return true
        catch err
            is_disconnection_exception(err) || @warn "Failed to write to WebSocket client." client_id=client.id exception=(err, catch_backtrace())
            return false
        end
    end
end

function broadcast_clients!(state::ServerState, clients::Vector{ClientConnection}, message)
    isempty(clients) && return nothing
    disconnected = UUID[]
    for client in clients
        send_ws_msgpack(client, message) || push!(disconnected, client.id)
    end
    if !isempty(disconnected)
        lock(state.lock) do
            for id in disconnected
                delete!(state.clients, id)
            end
        end
    end
    return nothing
end

function broadcast_home!(state::ServerState)
    clients = lock(state.lock) do
        collect(values(state.clients))
    end
    isempty(clients) && return nothing
    return broadcast_clients!(state, clients, Dict("type" => "home", "home" => home_payload(state)))
end

function broadcast_session!(state::ServerState, session_id::UUID, frame;
    exclude_client::Union{Nothing,UUID}=nothing,
)
    clients = lock(state.lock) do
        ClientConnection[
            client for client in values(state.clients)
            if client.session_id == session_id && client.id != exclude_client
        ]
    end
    isempty(clients) && return nothing
    return broadcast_clients!(state, clients, session_reply("session", frame))
end

function broadcast_layout!(state::ServerState, session_id::UUID, layout::AbstractString, version::Integer;
    exclude_client::Union{Nothing,UUID}=nothing,
)
    clients = lock(state.lock) do
        ClientConnection[
            client for client in values(state.clients)
            if client.session_id == session_id && client.id != exclude_client
        ]
    end
    isempty(clients) && return nothing
    return broadcast_clients!(state, clients, Dict(
        "type" => "layout",
        "layout" => String(layout),
        "layout_version" => Int(version),
    ))
end

function broadcast_session_closed!(state::ServerState, session_id::UUID)
    clients = lock(state.lock) do
        matched = ClientConnection[]
        for client in values(state.clients)
            if client.session_id == session_id
                client.session_id = nothing
                push!(matched, client)
            end
        end
        return matched
    end
    isempty(clients) && return nothing
    return broadcast_clients!(state, clients, Dict(
        "type" => "session_closed",
        "session_id" => string(session_id),
    ))
end

"""
    server_url(state; token=true)

The launcher URL, with the session token by default.
"""
function server_url(state::ServerState; token::Bool=true)
    host = state.options.host in ("0.0.0.0", "::", "[::]") ? "127.0.0.1" : state.options.host
    host = occursin(':', host) && !startswith(host, "[") ? "[$host]" : host
    url = "http://$host:$(state.port)/"
    token && return url * "?token=" * state.token
    return url
end

function session_payload(id::UUID, running::RunningSession)
    return lock(running.lock) do
        session = running.session
        return Dict(
            "id" => string(id),
            "name" => session.project.name,
            "root" => session.root,
            "status" => string(project_status(session)),
            "opened_at" => running.opened_at,
            "last_saved" => running.last_saved,
            "cells" => length(session.cells),
            "sheets" => length(session.sheets),
        )
    end
end

function sorted_sessions(state::ServerState)
    entries = [(id, running) for (id, running) in state.sessions]
    sort!(entries; by=entry -> entry[2].opened_at, rev=true)
    return entries
end

function sessions_payload(state::ServerState)
    # Snapshot session handles before acquiring per-session locks to prevent lock inversion.
    entries = lock(state.lock) do
        sorted_sessions(state)
    end
    return [session_payload(id, running) for (id, running) in entries]
end

"""
    home_payload(state)

The launcher state: recent projects, running sessions, and server details.
"""
function home_payload(state::ServerState)
    recent = read_recent(state.config_path)
    return Dict(
        "version" => string(SOURCEBOOKS_VERSION),
        "recent" => [recent_payload(entry) for entry in recent],
        "sessions" => sessions_payload(state),
        "default_root" => pwd(),
    )
end

function register_session!(state::ServerState, session::Session)
    id = uuid4()
    running = RunningSession(session, timestamp(), read_layout(state.config_path, session.root))
    lock(state.lock) do
        state.sessions[id] = running
    end
    record_recent!(session.root;
        name=session.project.name,
        config_path=state.config_path,
        limit=state.options.recent_limit,
    )
    return id, running
end

"""
    open_session!(state, root)

Open a project and register it. Opening a project that is already live returns
the existing session.
"""
function open_session!(state::ServerState, root::AbstractString)
    path = canonical_path(root)
    isdir(path) || throw(ArgumentError("Project directory not found: $path."))

    result = lock(state.load_lock) do
        existing = lock(state.lock) do
            for (id, running) in state.sessions
                same_path(running.session.root, path) && return (id, running)
            end
            return nothing
        end
        if existing !== nothing
            id, running = existing
            record_recent!(running.session.root;
                name=running.session.project.name,
                config_path=state.config_path,
                limit=state.options.recent_limit,
            )
            return id, running
        end

        session = open_project(path)
        return register_session!(state, session)
    end
    broadcast_home!(state)
    return result
end

"""
    validate_project_folder(folder)

Clean a project folder name. Reject an empty name, any name with a path
separator, and the folder names `.` and `..` so the project stays inside the
parent directory. Return the trimmed name with the user's spelling kept.
"""
function validate_project_folder(folder::AbstractString)
    text = String(strip(folder))
    isempty(text) && throw(ArgumentError("Enter a project folder name."))
    any(sep -> occursin(sep, text), ('/', '\\')) && throw(ArgumentError(
        "The project folder name cannot contain a path separator.",
    ))
    text in (".", "..") && throw(ArgumentError(
        "The project folder name cannot be $(repr(text)).",
    ))
    return text
end

"""
    create_session!(state; folder, module_name, root)

Create a new project in a folder inside the parent directory `root`, then open
it. `folder` keeps the user's spelling. `module_name` names the Julia module;
when it is empty, the backend builds one from `folder` with
`normalize_module_name`. A new project starts with one calculation sheet,
`sheet1.jl`. An existing folder is reused only when it is empty.
"""
function create_session!(state::ServerState;
    folder::AbstractString,
    module_name::AbstractString = "",
    root::AbstractString,
)
    clean_folder = validate_project_folder(folder)

    parent = canonical_path(root)
    isdir(parent) || throw(ArgumentError("Parent directory not found: $parent."))

    path = joinpath(parent, clean_folder)
    clean_module = strip(module_name)
    module_name = isempty(clean_module) ? normalize_module_name(clean_folder) : clean_module

    result = lock(state.load_lock) do
        # Keep the empty-folder check and the write together, so two requests
        # cannot claim the same folder.
        if ispath(path)
            isdir(path) || throw(ArgumentError("$(repr(clean_folder)) is not a directory."))
            isempty(readdir(path)) || throw(ArgumentError(
                "The project folder $(repr(clean_folder)) is not empty.",
            ))
        end
        session = new_project(path; name=module_name)
        return register_session!(state, session)
    end
    broadcast_home!(state)
    return result
end

"""
    close_session!(state, id)

Forget one running session. Return `true` when the session existed.
"""
function close_session!(state::ServerState, id::UUID)
    running = lock(state.lock) do
        get(state.sessions, id, nothing)
    end
    running === nothing || stop_package_job!(running)
    removed = lock(state.lock) do
        haskey(state.sessions, id) || return false
        delete!(state.sessions, id)
        return true
    end
    if removed
        broadcast_session_closed!(state, id)
        broadcast_home!(state)
    end
    return removed
end

"""
    path_suggestions(query)

List project directories that start with the typed path. A directory that
already exists is listed by its children.
"""
function path_suggestions(query::AbstractString)
    typed = strip(String(query))
    raw = isempty(typed) ? homedir() * "/" : expanduser(typed)
    directory, prefix = if isdir(raw)
        (raw, "")
    else
        dir = dirname(raw)
        (isempty(dir) ? pwd() : dir, basename(raw))
    end
    isdir(directory) || return String[]

    entries = try
        sort(readdir(directory))
    catch
        return String[]
    end

    matches = String[]
    for entry in entries
        startswith(entry, prefix) || continue
        full = joinpath(directory, entry)
        isdir(full) || continue
        push!(matches, full * "/")
    end
    return matches
end
