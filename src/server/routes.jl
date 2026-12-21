const TOKEN_COOKIE = "sourcebooks_token"
const MAX_REQUEST_BODY_BYTES = 1_048_576
const WEBSOCKET_UPGRADE_KWARGS = (; check_origin=(request, origin) -> true)

const ASSET_EXTENSIONS = (
    ".css",
    ".html",
    ".js",
    ".json",
    ".map",
    ".md",
    ".png",
    ".svg",
    ".wasm",
    ".woff",
    ".woff2",
)

"""
    secure_equals(a, b)

Compare two tokens without returning early on the first different byte.
"""
function secure_equals(a::AbstractString, b::AbstractString)
    left = codeunits(a)
    right = codeunits(b)
    length(left) == length(right) || return false
    difference = UInt8(0)
    for (byte_a, byte_b) in zip(left, right)
        difference |= byte_a ⊻ byte_b
    end
    return iszero(difference)
end

function cookie_token(req::HTTP.Request)
    cookies = try
        HTTP.cookies(req)
    catch
        return nothing
    end
    for cookie in cookies
        cookie.name == TOKEN_COOKIE && return String(cookie.value)
    end
    return nothing
end

function request_token(req::HTTP.Request)
    token = try
        uri = HTTP.URI(req.target)
        get(HTTP.queryparams(uri), "token", nothing)
    catch
        nothing
    end
    token === nothing || return String(token)

    token = cookie_token(req)
    token === nothing || return token

    authorization = HTTP.header(req, "Authorization", "")
    startswith(authorization, "Bearer ") && return String(strip(authorization[8:end]))
    return nothing
end

function authorized(state::ServerState, req::HTTP.Request)
    token = request_token(req)
    token === nothing && return false
    return secure_equals(token, state.token)
end

function auth_required(req::HTTP.Request)
    path = try
        String(HTTP.URI(req.target).path)
    catch
        return true
    end
    return !(req.method == "GET" && path == "/ping")
end

function add_token_cookie!(state::ServerState, response::HTTP.Response)
    HTTP.setheader(
        response,
        "Set-Cookie" => "$TOKEN_COOKIE=$(state.token); Path=/; HttpOnly; SameSite=Strict",
    )
    return response
end

function text_response(status::Integer, body::AbstractString;
    content_type::AbstractString="text/plain; charset=utf-8",
    cache_control::AbstractString="no-store",
)
    return HTTP.Response(
        status,
        [
            "Content-Type" => String(content_type),
            "Cache-Control" => String(cache_control),
        ],
        String(body),
    )
end

function msgpack_response(status::Integer, payload)
    return HTTP.Response(
        status,
        [
            "Content-Type" => MSGPACK_CONTENT_TYPE,
            "Cache-Control" => "no-store",
        ],
        pack_msgpack(payload),
    )
end

function error_response(status::Integer, message::AbstractString)
    return msgpack_response(status, Dict("error" => String(message)))
end

function request_body_bytes(req::HTTP.Request)
    body = req.body
    body isa HTTP.EmptyBody && return UInt8[]
    body isa HTTP.BytesBody && return copy(body)
    body isa AbstractVector{UInt8} && return body
    return Vector{UInt8}(codeunits(String(body)))
end

function read_msgpack_body(req::HTTP.Request)
    bytes = request_body_bytes(req)
    isempty(bytes) && return Dict{String,Any}()
    value = try
        unpack_msgpack(bytes)
    catch err
        err isa ArgumentError && rethrow()
        throw(ArgumentError("The request body is not valid MessagePack."))
    end
    value isa AbstractDict || throw(ArgumentError("The request body must be a MessagePack map."))
    return value
end

function asset_file(state::ServerState, name::AbstractString)
    decoded = try
        HTTP.unescapeuri(String(name))
    catch
        return nothing
    end
    isempty(decoded) && return nothing
    (occursin('\0', decoded) || occursin('\\', decoded)) && return nothing
    isabspath(decoded) && return nothing
    any(part -> part == "..", splitpath(decoded)) && return nothing

    root = realpath(state.frontend_dir)
    candidate = joinpath(root, decoded)
    isfile(candidate) || return nothing
    resolved = try
        realpath(candidate)
    catch
        return nothing
    end
    # Ensure symlinks inside frontend_dir cannot point outside the asset root.
    prefix = endswith(root, Base.Filesystem.path_separator) ? root : root * Base.Filesystem.path_separator
    startswith(resolved, prefix) || return nothing
    return resolved
end

function serve_html_file(state::ServerState, filename::AbstractString, missing_message::AbstractString)
    path = joinpath(state.frontend_dir, filename)
    isfile(path) || return text_response(404, missing_message)
    return text_response(200, read(path, String);
        content_type="text/html; charset=utf-8",
        cache_control="no-store",
    )
end

serve_index(state::ServerState) = serve_html_file(state, "index.html", "Frontend index not found.")
serve_editor(state::ServerState) = serve_html_file(state, "editor.html", "Frontend editor not found.")

function html_escape(text::AbstractString)
    return replace(String(text),
        '&' => "&amp;",
        '<' => "&lt;",
        '>' => "&gt;",
        '"' => "&quot;",
    )
end

function select_print_sheets(running::RunningSession, requested_sheet::Union{Nothing,AbstractString})
    sheets, save_error = lock(running.lock) do
        running.payload["sheets"], running.save_error
    end
    selected = sheets
    if requested_sheet !== nothing && !isempty(requested_sheet)
        selected = filter(sheet -> sheet["name"] == requested_sheet, selected)
        isempty(selected) && return text_response(404, "Sheet not found.")
        only(selected)["kind"] == "summary" || return text_response(400, "Only summary sheets can print.")
    end
    names = String[sheet["name"] for sheet in selected if sheet["kind"] == "summary"]
    isempty(names) && return text_response(400, "This project has no summary sheets to print.")
    save_error === nothing ||
        return text_response(409, "Save the project before printing. The last save failed.")
    return names
end

"""
    serve_print_page(state, id, requested_sheet)

Serve the read-only print page for one live session. When `requested_sheet` is
set, it must name a summary sheet. Otherwise the page includes every summary
sheet in include order. The route reads the live session and never runs or saves
cells.
"""
function serve_print_page(
    state::ServerState,
    id::UUID,
    requested_sheet::Union{Nothing,AbstractString},
)
    running = get_running_session(state, id)
    running === nothing && return text_response(404, "Session not found.")

    path = joinpath(state.frontend_dir, "print.html")
    isfile(path) || return text_response(500, "Print page not found.")

    checked = select_print_sheets(running, requested_sheet)
    checked isa HTTP.Response && return checked

    report = lock(running.worker_lock) do
        names = select_print_sheets(running, requested_sheet)
        names isa HTTP.Response && return names
        try
            return worker_read(running, "print_report", Dict("sheets" => names))["report"]
        catch err
            err isa WorkerActionError && return text_response(400, err.message)
            err isa WorkerLostError && return text_response(503, err.message)
            err isa ProjectPausedError && return text_response(409, err.message)
            rethrow()
        end
    end
    report isa HTTP.Response && return report

    names = [sheet["name"] for sheet in report["sheets"]]
    report_title = get(report, "title", nothing)
    title = report_title isa AbstractString && !isempty(report_title) ?
            report_title : "$(report["name"]) — $(join(names, ", "))"
    # Base64 prevents report data from closing the HTML script element.
    html = replace(read(path, String),
        "{{SOURCEBOOKS_PRINT_TITLE}}" => html_escape(title),
        "{{SOURCEBOOKS_PRINT_REPORT}}" => Base64.base64encode(pack_msgpack(report)))
    return text_response(200, html;
        content_type="text/html; charset=utf-8",
        cache_control="no-store",
    )
end

"""
    asset_content_type(path)

Return the `Content-Type` value for a frontend asset. The extension must be in
the asset allowlist, so the server never guesses a type for an arbitrary file.
"""
function asset_content_type(path::AbstractString)
    extension = lowercase(splitext(path)[2])
    extension in ASSET_EXTENSIONS || return nothing
    mime = MIMEs.mime_from_path(path)
    mime === nothing && return nothing
    return MIMEs.contenttype_from_mime(mime)
end

function serve_asset(state::ServerState, name::AbstractString)
    path = asset_file(state, name)
    path === nothing && return text_response(404, "Asset not found.")
    content_type = asset_content_type(path)
    content_type === nothing && return text_response(404, "Asset type not supported.")
    body = read(path)
    return HTTP.Response(
        200,
        [
            "Content-Type" => content_type,
            "Cache-Control" => "no-cache",
        ],
        body,
    )
end

function api_home(state::ServerState)
    return msgpack_response(200, home_payload(state))
end

function api_clear_recent(state::ServerState)
    lock(state.load_lock) do
        clear_recent!(config_path=state.config_path)
    end
    broadcast_home!(state)
    return msgpack_response(200, Dict("home" => home_payload(state)))
end

function api_forget_recent(state::ServerState, req::HTTP.Request)
    payload = read_msgpack_body(req)
    root = required_string(payload, "root")
    lock(state.load_lock) do
        forget_recent!(root; config_path=state.config_path)
    end
    broadcast_home!(state)
    return msgpack_response(200, Dict("home" => home_payload(state)))
end

function api_theme(state::ServerState)
    return msgpack_response(200, theme_payload(state))
end

function api_set_theme(state::ServerState, req::HTTP.Request)
    payload = read_msgpack_body(req)
    set_theme!(state, required_string(payload, "theme"))
    return msgpack_response(200, theme_payload(state))
end

function api_import_theme(state::ServerState, req::HTTP.Request)
    payload = read_msgpack_body(req)
    import_theme!(state, required_string(payload, "name"), required_string(payload, "content"))
    return msgpack_response(200, theme_payload(state))
end

function api_paths(req::HTTP.Request)
    query = get(HTTP.queryparams(HTTP.URI(req.target)), "path", "")
    return msgpack_response(200, Dict("matches" => path_suggestions(String(query))))
end

function api_open(state::ServerState, req::HTTP.Request)
    payload = read_msgpack_body(req)
    path = required_string(payload, "path")
    id, running = open_session!(state, path)
    return msgpack_response(200, Dict(
        "session" => session_payload(id, running),
        "home" => home_payload(state),
    ))
end

function api_new(state::ServerState, req::HTTP.Request)
    payload = read_msgpack_body(req)
    haskey(payload, "sheets") && throw(ArgumentError(
        "A new project starts with one sheet. The \"sheets\" field is not supported.",
    ))
    folder = required_string(payload, "folder")
    root = required_string(payload, "root")
    module_name = get(payload, "module", "")
    module_name isa AbstractString || throw(ArgumentError("The module name must be text."))
    id, running = create_session!(state; folder=folder, module_name=module_name,
        root=root)
    return msgpack_response(201, Dict(
        "session" => session_payload(id, running),
        "home" => home_payload(state),
    ))
end

function api_session(state::ServerState, id::UUID)
    running = get_running_session(state, id)
    running === nothing && return error_response(404, "Session not found.")
    return msgpack_response(200, session_state_payload(id, running))
end

function serve_session_image(state::ServerState, id::UUID, req::HTTP.Request)
    running = get_running_session(state, id)
    running === nothing && return error_response(404, "Session not found.")
    relative = request_query_param(req, "path")
    relative === nothing && throw(ArgumentError("Missing text field \"path\"."))
    image = project_image_file(running.root, relative)
    return HTTP.Response(
        200,
        [
            "Content-Type" => image["content_type"],
            "Cache-Control" => "no-cache",
            "Content-Security-Policy" => "default-src 'none'",
        ],
        image["bytes"],
    )
end

function api_close(state::ServerState, id::UUID)
    close_session!(state, id) || return error_response(404, "Session not found.")
    return msgpack_response(200, Dict(
        "closed" => string(id),
        "home" => home_payload(state),
    ))
end

function parse_route_uuid(raw_id::AbstractString)
    id_text = try
        HTTP.unescapeuri(raw_id)
    catch
        return nothing
    end
    try
        return UUID(id_text)
    catch
        return nothing
    end
end

function default_404_response(req::HTTP.Request)
    path = try
        String(HTTP.URI(req.target).path)
    catch
        req.target
    end
    return error_response(404, "Not found: $path")
end

function default_405_response(req::HTTP.Request)
    return error_response(405, "Method not allowed: $(req.method)")
end

function http_router(state::ServerState)
    router = HTTP.Router(default_404_response, default_405_response)
    HTTP.register!(router, "GET", "/ping", _ -> text_response(200, "OK!"))
    HTTP.register!(router, "GET", "/", _ -> serve_index(state))
    HTTP.register!(router, "GET", "/edit", _ -> serve_editor(state))
    HTTP.register!(router, "GET", "/print/{id}", function (req::HTTP.Request)
        id = parse_route_uuid(HTTP.getparams(req)["id"])
        id === nothing && return text_response(400, "Invalid session id.")
        return serve_print_page(state, id, request_query_param(req, "sheet"))
    end)
    HTTP.register!(router, "GET", "/favicon.ico", _ -> HTTP.Response(204))
    HTTP.register!(router, "GET", "/assets/**", function (req::HTTP.Request)
        path = String(HTTP.URI(req.target).path)
        return serve_asset(state, chopprefix(path, "/assets/"))
    end)
    HTTP.register!(router, "GET", "/api/home", _ -> api_home(state))
    HTTP.register!(router, "POST", "/api/recent/clear", _ -> api_clear_recent(state))
    HTTP.register!(router, "POST", "/api/recent/forget", req -> api_forget_recent(state, req))
    HTTP.register!(router, "GET", "/api/theme", _ -> api_theme(state))
    HTTP.register!(router, "POST", "/api/theme", req -> api_set_theme(state, req))
    HTTP.register!(router, "POST", "/api/theme/import", req -> api_import_theme(state, req))
    HTTP.register!(router, "GET", "/api/paths", req -> api_paths(req))
    HTTP.register!(router, "POST", "/api/open", req -> api_open(state, req))
    HTTP.register!(router, "POST", "/api/new", req -> api_new(state, req))
    HTTP.register!(router, "GET", "/api/sessions/{id}", function (req::HTTP.Request)
        id = parse_route_uuid(HTTP.getparams(req)["id"])
        id === nothing && return error_response(400, "Invalid session id.")
        return api_session(state, id)
    end)
    HTTP.register!(router, "GET", "/api/sessions/{id}/file", function (req::HTTP.Request)
        id = parse_route_uuid(HTTP.getparams(req)["id"])
        id === nothing && return error_response(400, "Invalid session id.")
        return serve_session_image(state, id, req)
    end)
    HTTP.register!(router, "POST", "/api/sessions/{id}/close", function (req::HTTP.Request)
        id = parse_route_uuid(HTTP.getparams(req)["id"])
        id === nothing && return error_response(400, "Invalid session id.")
        return api_close(state, id)
    end)
    return router
end

function create_auth_middleware(state::ServerState)
    return function (handler)
        return function (req::HTTP.Request)
            required = auth_required(req)
            if required && !authorized(state, req)
                return text_response(403, "Invalid or missing session token.")
            end
            response = handler(req)
            required && add_token_cookie!(state, response)
            return response
        end
    end
end

function error_middleware(handler)
    return function (req::HTTP.Request)
        try
            return handler(req)
        catch err
            err isa InterruptException && rethrow()
            if err isa ArgumentError
                return error_response(400, err.msg)
            elseif err isa KeyError
                return error_response(404, "Not found.")
            elseif err isa WorkerActionError
                return error_response(err.code == "not_found" ? 404 : 400, err.message)
            elseif err isa WorkerLostError
                return error_response(503, err.message)
            elseif err isa ProjectPausedError
                return error_response(409, err.message)
            end
            @error "Failed to handle request." method=req.method target=req.target exception=(err, catch_backtrace())
            return error_response(500, "Internal server error.")
        end
    end
end

function default_headers_middleware(handler)
    return function (req::HTTP.Request)
        response = handler(req)
        HTTP.setheader(response, "Referrer-Policy" => "same-origin")
        HTTP.setheader(response, "X-Content-Type-Options" => "nosniff")
        HTTP.setheader(response, "Server" => "Sourcebooks.jl/$(SOURCEBOOKS_VERSION) Julia/$(VERSION)")
        return response
    end
end

function build_http_handler(state::ServerState)
    app = http_router(state) |>
        create_auth_middleware(state) |>
        error_middleware |>
        default_headers_middleware
    return HTTP.streamhandler(app; max_body_bytes=MAX_REQUEST_BODY_BYTES)
end

function write_stream_error(stream, status::Integer, message::AbstractString)
    try
        HTTP.setstatus(stream, status)
        HTTP.setheader(stream, "Content-Type" => "text/plain; charset=utf-8")
        HTTP.setheader(stream, "Cache-Control" => "no-store")
        HTTP.startwrite(stream)
        write(stream, message)
        HTTP.closewrite(stream)
    catch err
        is_disconnection_exception(err) || rethrow()
    end
    return nothing
end

function request_query_param(req::HTTP.Request, key::AbstractString)
    return try
        uri = HTTP.URI(req.target)
        value = get(HTTP.queryparams(uri), key, nothing)
        value === nothing ? nothing : String(value)
    catch
        nothing
    end
end

function request_query_int(req::HTTP.Request, key::AbstractString)
    raw = request_query_param(req, key)
    raw === nothing && return nothing
    return tryparse(Int, raw)
end

function initial_session_reply(req::HTTP.Request, id::UUID, running::RunningSession)
    since_version = request_query_int(req, "since_version")
    since_seq = request_query_int(req, "since_seq")
    return lock(running.lock) do
        if since_version == running.version && since_seq == running.seq
            return Dict{String,Any}(
                "type" => "session_synced",
                "seq" => running.seq,
                "version" => running.version,
                "session_id" => string(id),
                "layout" => running.layout,
                "layout_version" => running.layout_version,
            )
        end
        return session_reply("session", current_session_frame_unlocked(id, running))
    end
end

function handle_websocket(state::ServerState, stream)
    req = stream.message
    if !authorized(state, req)
        return write_stream_error(stream, 403, "Invalid or missing session token.")
    end

    requested_session = request_query_param(req, "session_id")

    upgraded = Ref(false)
    try
        HTTP.WebSockets.upgrade(stream; WEBSOCKET_UPGRADE_KWARGS...) do ws
            upgraded[] = true
            HTTP.WebSockets.isclosed(ws) && return
            client = register_client!(state, ws)
            try
                send_ws_msgpack(client, Dict(
                    "type" => "hello",
                    "version" => string(SOURCEBOOKS_VERSION),
                    "sessions" => sessions_payload(state),
                )) || return

                if requested_session !== nothing && !isempty(requested_session)
                    # Send the initial reply before any broadcast for this subscription.
                    ok = lock(client.send_lock) do
                        reply = try
                            session_id = parse_uuid_value(requested_session, "session id")
                            running = get_running_session(state, session_id)
                            running === nothing && throw(KeyError(session_id))
                            set_client_session!(state, client, session_id)
                            initial_session_reply(req, session_id, running)
                        catch err
                            err isa InterruptException && rethrow()
                            editor_error_message(err, nothing)
                        end
                        return send_ws_msgpack(client, reply)
                    end
                    ok || return
                end

                for message in ws
                    data = try
                        unpack_msgpack(message)
                    catch
                        nothing
                    end
                    if !(data isa AbstractDict)
                        send_ws_msgpack(client, Dict(
                            "type" => "error",
                            "message" => "Expected a MessagePack map.",
                        )) || break
                        continue
                    end
                    kind = get(data, "type", "")
                    if kind == "ping"
                        send_ws_msgpack(client, Dict("type" => "pong")) || break
                    elseif kind == "refresh"
                        send_ws_msgpack(client, Dict(
                            "type" => "home",
                            "home" => home_payload(state),
                        )) || break
                    else
                        handled, ok = handle_editor_message!(state, client, data)
                        if handled
                            ok || break
                        else
                            send_ws_msgpack(client, Dict(
                                "type" => "error",
                                "message" => "Unknown message type.",
                            )) || break
                        end
                    end
                end
            catch err
                if !(err isa InterruptException || is_disconnection_exception(err))
                    @warn "WebSocket client stream failed." client_id=client.id exception=(err, catch_backtrace())
                end
            finally
                unregister_client!(state, client.id)
            end
        end
    catch err
        if !(err isa InterruptException || is_disconnection_exception(err))
            @warn "WebSocket upgrade failed." exception=(err, catch_backtrace())
        end
    finally
        if !upgraded[] && isopen(stream)
            write_stream_error(stream, 400, "WebSocket upgrade failed.")
        end
    end
    return nothing
end

"""
    handle_stream(state, streamed_app, stream)

Answer one HTTP request or upgrade one WebSocket connection.
"""
function handle_stream(state::ServerState, streamed_app, stream)
    if HTTP.WebSockets.isupgrade(stream.message)
        return handle_websocket(state, stream)
    end
    try
        streamed_app(stream)
    catch err
        is_disconnection_exception(err) || rethrow()
    end
    return nothing
end
