"""
    RunningSession

A live `Session` and the time the launcher opened it.
"""
struct RunningSession
    session::Session
    opened_at::String
end

"""
    ServerState

Everything one local server owns: the bound address, the session token, the
recent projects file, and the live sessions. `lock` serializes session edits
because HTTP handlers run in separate tasks.
"""
mutable struct ServerState
    host::String
    port::Int
    token::String
    config_path::String
    frontend_dir::String
    sessions::Dict{UUID,RunningSession}
    lock::ReentrantLock
    http::Union{Nothing,HTTP.Server}
end

random_token() = Random.randstring(32)

timestamp(now::Dates.DateTime=Dates.now()) = Dates.format(now, TIMESTAMP_FORMAT)

"""
    default_frontend_dir()

The `frontend/` directory shipped next to the package source.
"""
default_frontend_dir() = normpath(joinpath(@__DIR__, "..", "..", "frontend"))

"""
    start_server(; host="127.0.0.1", port=1234, token=random_token(),
        config_path=default_config_path(), frontend_dir=default_frontend_dir())

Bind the local HTTP and WebSocket server in the background and return its
state. A port of `0` asks the operating system for a free port.
"""
function start_server(;
    host::AbstractString="127.0.0.1",
    port::Integer=1234,
    token::AbstractString=random_token(),
    config_path::AbstractString=default_config_path(),
    frontend_dir::AbstractString=default_frontend_dir(),
)
    root = abspath(String(frontend_dir))
    isdir(root) || throw(ArgumentError("Frontend directory not found at $root."))
    isempty(token) && throw(ArgumentError("The session token cannot be empty."))

    state = ServerState(
        String(host),
        Int(port),
        String(token),
        abspath(String(config_path)),
        root,
        Dict{UUID,RunningSession}(),
        ReentrantLock(),
        nothing,
    )
    # Keep the server handle so `stop_server!` can close it.
    state.http = HTTP.listen!(stream -> handle_request(state, stream), state.host, state.port)
    state.port = state.http.bound_port
    return state
end

"""
    stop_server!(state)

Stop the HTTP server, close open connections, and forget the running sessions.
"""
function stop_server!(state::ServerState)
    server = state.http
    state.http = nothing
    server === nothing || HTTP.forceclose(server)
    lock(state.lock) do
        empty!(state.sessions)
    end
    return state
end

"""
    server_url(state; token=true)

The launcher URL, with the session token by default.
"""
function server_url(state::ServerState; token::Bool=true)
    host = state.host in ("0.0.0.0", "::", "[::]") ? "127.0.0.1" : state.host
    host = occursin(':', host) && !startswith(host, "[") ? "[$host]" : host
    url = "http://$host:$(state.port)/"
    token && return url * "?token=" * state.token
    return url
end

function session_json(id::UUID, running::RunningSession)
    session = running.session
    return Dict(
        "id" => string(id),
        "name" => session.project.name,
        "root" => session.root,
        "status" => string(project_status(session)),
        "opened_at" => running.opened_at,
        "cells" => length(session.cells),
        "sheets" => length(session.sheets),
    )
end

function sorted_sessions(state::ServerState)
    entries = [(id, running) for (id, running) in state.sessions]
    sort!(entries; by=entry -> entry[2].opened_at, rev=true)
    return entries
end

function sessions_json(state::ServerState)
    return lock(state.lock) do
        [session_json(id, running) for (id, running) in sorted_sessions(state)]
    end
end

"""
    home_payload(state)

The launcher state: recent projects, running sessions, and server details.
"""
function home_payload(state::ServerState)
    recent = read_recent(state.config_path)
    return Dict(
        "version" => string(SOURCEBOOKS_VERSION),
        "recent" => [recent_json(entry) for entry in recent],
        "sessions" => sessions_json(state),
        "default_root" => pwd(),
    )
end

function register_session!(state::ServerState, session::Session)
    return lock(state.lock) do
        id = uuid4()
        running = RunningSession(session, timestamp())
        state.sessions[id] = running
        record_recent!(session.root;
            name=session.project.name,
            config_path=state.config_path,
        )
        return id, running
    end
end

"""
    open_session!(state, root)

Open a project and register it. Opening a project that is already live returns
the existing session.
"""
function open_session!(state::ServerState, root::AbstractString)
    path = abspath(expanduser(String(root)))
    isdir(path) || throw(ArgumentError("Project directory not found: $path."))

    return lock(state.lock) do
        for (id, running) in state.sessions
            normpath(running.session.root) == normpath(path) && return id, running
        end
        session = open_project(path)
        register_session!(state, session)
    end
end

"""
    create_session!(state; name, root, sheets)

Create a new project, open it, and register it. `sheets` holds `SheetFile`
values in tab order.
"""
function create_session!(state::ServerState;
    name::AbstractString,
    root::AbstractString,
    sheets::Vector{SheetFile},
)
    path = abspath(expanduser(String(root)))
    isempty(strip(name)) && throw(ArgumentError("Enter a project name."))
    isempty(sheets) && throw(ArgumentError("Add at least one sheet."))

    return lock(state.lock) do
        session = new_project(path; name=name, sheets=sheets)
        register_session!(state, session)
    end
end

"""
    close_session!(state, id)

Forget one running session. Return `true` when the session existed.
"""
function close_session!(state::ServerState, id::UUID)
    return lock(state.lock) do
        haskey(state.sessions, id) || return false
        delete!(state.sessions, id)
        return true
    end
end

"""
    path_suggestions(query)

List project directories that start with the typed path. A directory that
already exists is listed by its children.
"""
function path_suggestions(query::AbstractString)
    typed = strip(String(query))
    raw = isempty(typed) ? homedir() * "/" : expanduser(typed)
    directory, prefix = isdir(raw) ? (raw, "") : (dirname(raw), basename(raw))
    isdir(directory) || return String[]

    matches = String[]
    for entry in sort(readdir(directory))
        startswith(entry, prefix) || continue
        full = joinpath(directory, entry)
        isdir(full) || continue
        push!(matches, full * "/")
    end
    return matches
end
