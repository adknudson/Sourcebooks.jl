const TOKEN_COOKIE = "sourcebooks_token"
const JSON_HEADERS = ["Content-Type" => "application/json; charset=utf-8"]

"""
    secure_equals(a, b)

Compare two tokens without returning early on the first different byte.
"""
function secure_equals(a::AbstractString, b::AbstractString)
    length(a) == length(b) || return false
    difference = UInt8(0)
    for (left, right) in zip(codeunits(a), codeunits(b))
        difference |= left ⊻ right
    end
    return iszero(difference)
end

function cookie_token(req::HTTP.Request)
    header = HTTP.header(req, "Cookie", "")
    isempty(header) && return nothing
    for part in split(header, ';')
        pair = split(strip(part), '='; limit=2)
        length(pair) == 2 || continue
        key, value = pair
        key == TOKEN_COOKIE && return String(value)
    end
    return nothing
end

function request_token(req::HTTP.Request)
    uri = HTTP.URI(req.target)
    token = get(HTTP.queryparams(uri), "token", nothing)
    token === nothing || return String(token)

    token = cookie_token(req)
    token === nothing || return token

    authorization = HTTP.header(req, "Authorization", "")
    startswith(authorization, "Bearer ") && return strip(authorization[8:end])
    return nothing
end

function authorized(state::ServerState, req::HTTP.Request)
    token = request_token(req)
    token === nothing && return false
    return secure_equals(token, state.token)
end

function send_text(stream, status::Integer, body::AbstractString;
    headers=Pair{String,String}[],
    content_type::AbstractString="text/plain; charset=utf-8",
)
    HTTP.setstatus(stream, status)
    HTTP.setheader(stream, "Content-Type" => content_type)
    HTTP.setheader(stream, "Cache-Control" => "no-store")
    for (key, value) in headers
        HTTP.setheader(stream, key => value)
    end
    HTTP.setheader(stream, "Content-Length" => string(ncodeunits(body)))
    HTTP.startwrite(stream)
    write(stream, body)
    return nothing
end

function send_json(stream, status::Integer, payload)
    body = JSON3.write(payload)
    HTTP.setstatus(stream, status)
    for (key, value) in JSON_HEADERS
        HTTP.setheader(stream, key => value)
    end
    HTTP.setheader(stream, "Cache-Control" => "no-store")
    HTTP.setheader(stream, "Content-Length" => string(ncodeunits(body)))
    HTTP.startwrite(stream)
    write(stream, body)
    return nothing
end

function send_error(stream, status::Integer, message::AbstractString)
    return send_json(stream, status, Dict("error" => String(message)))
end

const ASSET_TYPES = Dict(
    ".css" => "text/css; charset=utf-8",
    ".html" => "text/html; charset=utf-8",
    ".js" => "text/javascript; charset=utf-8",
    ".json" => "application/json; charset=utf-8",
    ".png" => "image/png",
    ".svg" => "image/svg+xml",
    ".woff" => "font/woff",
    ".woff2" => "font/woff2",
)

function render_index(state::ServerState)
    text = read(joinpath(state.frontend_dir, "index.html"), String)
    text = replace(text, "__SOURCEBOOKS_TOKEN__" => state.token)
    return replace(text, "__SOURCEBOOKS_VERSION__" => SOURCEBOOKS_VERSION)
end

function asset_file(state::ServerState, name::AbstractString)
    root = abspath(state.frontend_dir)
    path = abspath(joinpath(root, String(name)))
    relative = relpath(path, root)
    startswith(relative, "..") && return nothing
    isfile(path) || return nothing
    return path
end

function serve_asset(state::ServerState, stream, name::AbstractString)
    path = asset_file(state, name)
    path === nothing && return send_text(stream, 404, "Asset not found.")
    body = read(path)
    content_type = get(ASSET_TYPES, lowercase(splitext(path)[2]), "application/octet-stream")
    HTTP.setstatus(stream, 200)
    HTTP.setheader(stream, "Content-Type" => content_type)
    HTTP.setheader(stream, "Cache-Control" => "no-cache")
    HTTP.setheader(stream, "Content-Length" => string(length(body)))
    HTTP.startwrite(stream)
    write(stream, body)
    return nothing
end

function read_json_body(stream)
    body = String(read(stream))
    isempty(strip(body)) && return Dict{String,Any}()
    value = try
        JSON3.read(body)
    catch
        throw(ArgumentError("The request body is not valid JSON."))
    end
    value isa AbstractDict || throw(ArgumentError("The request body must be a JSON object."))
    return value
end

function required_string(payload, key::AbstractString)
    value = get(payload, key, nothing)
    value isa AbstractString || throw(ArgumentError("Missing text field $(repr(key))."))
    isempty(strip(value)) && throw(ArgumentError("The field $(repr(key)) cannot be empty."))
    return String(value)
end

function sheet_specs(payload)
    value = get(payload, "sheets", nothing)
    value === nothing && return [SheetFile("main.jl")]

    value isa AbstractVector || throw(ArgumentError("The field \"sheets\" must be a list."))
    isempty(value) && return [SheetFile("main.jl")]

    sheets = SheetFile[]
    for item in value
        if item isa AbstractString
            push!(sheets, SheetFile(normalize_sheet_name(item)))
        elseif item isa AbstractDict
            name = required_string(item, "name")
            kind = Symbol(get(item, "kind", "calculation"))
            push!(sheets, SheetFile(normalize_sheet_name(name); kind=kind))
        else
            throw(ArgumentError("Each sheet must be a name or an object with a name."))
        end
    end
    return sheets
end

function api_home(state::ServerState, stream)
    return send_json(stream, 200, home_payload(state))
end

function api_paths(state::ServerState, stream, req::HTTP.Request)
    query = get(HTTP.queryparams(HTTP.URI(req.target)), "path", "")
    return send_json(stream, 200, Dict("matches" => path_suggestions(String(query))))
end

function api_open(state::ServerState, stream)
    payload = read_json_body(stream)
    path = required_string(payload, "path")
    id, running = open_session!(state, path)
    return send_json(stream, 200, Dict(
        "session" => session_json(id, running),
        "home" => home_payload(state),
    ))
end

function api_new(state::ServerState, stream)
    payload = read_json_body(stream)
    name = required_string(payload, "name")
    root = required_string(payload, "root")
    sheets = sheet_specs(payload)
    id, running = create_session!(state; name=name, root=root, sheets=sheets)
    return send_json(stream, 201, Dict(
        "session" => session_json(id, running),
        "home" => home_payload(state),
    ))
end

function api_close(state::ServerState, stream, id::UUID)
    close_session!(state, id) || return send_error(stream, 404, "Session not found.")
    return send_json(stream, 200, Dict("closed" => string(id)))
end

function handle_websocket(state::ServerState, stream)
    req = stream.message
    if !authorized(state, req)
        return send_text(stream, 403, "Invalid or missing session token.")
    end

    HTTP.WebSockets.upgrade(stream) do ws
        HTTP.WebSockets.send(ws, JSON3.write(Dict(
            "type" => "hello",
            "version" => string(SOURCEBOOKS_VERSION),
            "sessions" => sessions_json(state),
        )))
        for message in ws
            data = try
                JSON3.read(String(message))
            catch
                nothing
            end
            if !(data isa AbstractDict)
                HTTP.WebSockets.send(ws, JSON3.write(Dict(
                    "type" => "error",
                    "message" => "Expected a JSON object.",
                )))
                continue
            end
            kind = get(data, "type", "")
            if kind == "ping"
                HTTP.WebSockets.send(ws, JSON3.write(Dict("type" => "pong")))
            elseif kind == "refresh"
                HTTP.WebSockets.send(ws, JSON3.write(Dict(
                    "type" => "home",
                    "home" => home_payload(state),
                )))
            else
                HTTP.WebSockets.send(ws, JSON3.write(Dict(
                    "type" => "error",
                    "message" => "Unknown message type.",
                )))
            end
        end
    end
    return nothing
end

"""
    handle_request(state, stream)

Answer one HTTP request or upgrade one WebSocket connection.
"""
function handle_request(state::ServerState, stream)
    req = stream.message
    if HTTP.WebSockets.isupgrade(req)
        return handle_websocket(state, stream)
    end

    req = HTTP.startread(stream)
    uri = HTTP.URI(req.target)
    path = String(uri.path)
    isempty(path) && (path = "/")

    try
        authorized(state, req) ||
            return send_text(stream, 403, "Invalid or missing session token.")

        if req.method == "GET" && path == "/"
            body = render_index(state)
            return send_text(stream, 200, body;
                headers=["Set-Cookie" => "$TOKEN_COOKIE=$(state.token); Path=/; HttpOnly; SameSite=Strict"],
                content_type="text/html; charset=utf-8",
            )
        elseif req.method == "GET" && path == "/favicon.ico"
            return send_text(stream, 204, "")
        elseif req.method == "GET" && startswith(path, "/assets/")
            return serve_asset(state, stream, path[9:end])
        elseif req.method == "GET" && path == "/api/home"
            return api_home(state, stream)
        elseif req.method == "GET" && path == "/api/paths"
            return api_paths(state, stream, req)
        elseif req.method == "POST" && path == "/api/open"
            return api_open(state, stream)
        elseif req.method == "POST" && path == "/api/new"
            return api_new(state, stream)
        elseif req.method == "POST" && startswith(path, "/api/sessions/") && endswith(path, "/close")
            id_text = path[15:(end - 6)]
            id = try
                UUID(id_text)
            catch
                return send_error(stream, 400, "Invalid session id.")
            end
            return api_close(state, stream, id)
        end
        return send_error(stream, 404, "Not found: $path")
    catch err
        err isa InterruptException && rethrow()
        status = err isa ArgumentError ? 400 : err isa KeyError ? 404 : 500
        message = status == 500 ? sprint(showerror, err) : err isa ArgumentError ? err.msg : "Not found."
        return send_error(stream, status, message)
    end
end
