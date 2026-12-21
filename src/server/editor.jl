const RESTART_WAIT_REPORT_SECONDS = 0.25

const EDITOR_MESSAGE_TYPES = Set((
    "subscribe",
    "get_output_page",
    "complete",
    "complete_symbols",
    "diagnostics",
    "docs",
    "list_packages",
    "package_versions",
    "import_status",
    "apply_imports",
    "set_package_compat",
    "read_project_toml",
    "write_project_toml",
    "add_registry",
    "package_operation",
    "cancel_pkg",
    "get_pkg_state",
    "start_project",
    "restart_project",
    "add_cell",
    "update_cell",
    "format_cell",
    "update_visual_value",
    "visual_edit_data",
    "run_multiple_cells",
    "delete_cell",
    "move_cell",
    "set_folded",
    "set_disabled",
    "add_sheet",
    "rename_sheet",
    "delete_sheet",
    "add_folder",
    "delete_folder",
    "delete_solution_items",
    "move_solution_items",
    "set_imports",
    "set_layout",
    "list_project_files",
    "read_text_file",
    "render_markdown",
))


"""
    session_state_payload(id, running)

Build a full serializable snapshot of one live session for the editor UI.
"""
session_state_payload(id::UUID, running::RunningSession) = lock(running.lock) do
    running.payload
end

function resolve_session_id(client::ClientConnection, data::AbstractDict)
    if haskey(data, "session_id") && data["session_id"] !== nothing
        return parse_uuid_value(data["session_id"], "session id")
    end
    client.session_id === nothing && throw(ArgumentError("No session is selected for this connection."))
    return client.session_id
end


function with_request_id(payload::Dict{String,Any}, request_id)
    request_id === nothing || (payload["request_id"] = request_id)
    return payload
end

function editor_error_message(err, request_id)
    if err isa SheetCycleError
        return with_request_id(Dict{String,Any}(
            "type" => "error",
            "code" => "sheet_cycle",
            "message" => sprint(showerror, err),
            "sheets" => copy(err.sheets),
            "symbols" => [string(sym) for sym in err.symbols],
            "cells" => [string(cell.id) for cell in err.cells],
        ), request_id)
    elseif err isa KeyError
        return with_request_id(Dict{String,Any}(
            "type" => "error",
            "code" => "not_found",
            "message" => "Requested session or cell was not found.",
        ), request_id)
    elseif err isa ArgumentError
        return with_request_id(Dict{String,Any}(
            "type" => "error",
            "code" => "invalid_argument",
            "message" => err.msg,
        ), request_id)
    elseif err isa CellFormatError
        return with_request_id(Dict{String,Any}(
            "type" => "error",
            "code" => "format_error",
            "message" => err.message,
            "diagnostics" => [copy(diagnostic) for diagnostic in err.diagnostics],
        ), request_id)
    elseif err isa WorkerActionError
        payload = Dict{String,Any}(
            "type" => "error",
            "code" => err.code,
            "message" => err.message,
        )
        merge!(payload, err.extra)
        return with_request_id(payload, request_id)
    elseif err isa SourcebooksRunner.RunnerError
        payload = Dict{String,Any}(
            "type" => "error",
            "code" => err.code,
            "message" => err.message,
        )
        merge!(payload, err.extra)
        return with_request_id(payload, request_id)
    elseif err isa WorkerLostError
        return with_request_id(Dict{String,Any}(
            "type" => "error",
            "code" => "worker_lost",
            "message" => err.message,
        ), request_id)
    elseif err isa ProjectPausedError
        return with_request_id(Dict{String,Any}(
            "type" => "error",
            "code" => "paused",
            "message" => err.message,
        ), request_id)
    elseif err isa SaveFailedError
        return with_request_id(Dict{String,Any}(
            "type" => "error",
            "code" => "save_failed",
            "message" => err.message,
        ), request_id)
    end
    @error "Editor WebSocket action failed." exception=(err, catch_backtrace())
    return with_request_id(Dict{String,Any}(
        "type" => "error",
        "code" => "internal",
        "message" => "Action failed.",
    ), request_id)
end


function worker_mutate!(state::ServerState, session_id::UUID, running::RunningSession,
    kind::AbstractString, data::AbstractDict; sender_id::Union{Nothing,UUID}=nothing,
    package_job::Union{Nothing,Int}=nothing,
)
    wait_for_session_active(running)
    started = time_ns()
    frame = nothing
    extra = Dict{String,Any}()
    error = nothing
    lock(running.worker_lock) do
        waited = (time_ns() - started) / 1e9
        kind == "set_imports" && check_import_job(running, package_job)
        if kind == "restart_project" && !worker_alive(current_worker(running))
            frame = restart_worker!(running, session_id)
            return
        end
        session = running.session
        session === nothing &&
            throw(WorkerLostError("The project worker stopped. Restart the project."))
        save_error = nothing
        try
            extra = session_action!(session, kind, data)
        catch err
            if err isa InterruptException
                message = "Evaluation was interrupted. The project was not saved."
                error = WorkerActionError(Dict(
                    "kind" => "interrupted",
                    "message" => message,
                ))
                save_error = message
            else
                rethrow()
            end
        end
        kind == "restart_project" && empty!(running.payload_cache)
        if save_error === nothing && kind != "restart_project"
            try
                save_project(session)
            catch err
                err isa InterruptException && rethrow()
                save_error = sprint(showerror, err)
            end
        end
        payload = session_state_payload(session_id, session;
            cache=running.payload_cache)
        frame = lock(running.lock) do
            running.closed && throw(ArgumentError("The project is closed."))
            if kind != "restart_project" || save_error !== nothing
                running.save_error = save_error
                save_error === nothing && (running.last_saved = timestamp())
            end
            return begin_revision!(session_id, running, running.payload, payload)
        end
        if save_error === nothing
            lock(running.lock) do
                running.snapshot = snapshot_cells_from_payload(payload)
            end
            persist_snapshot!(running, payload)
        end
        if kind == "restart_project" && waited >= RESTART_WAIT_REPORT_SECONDS
            extra["wait_seconds"] = round(waited; digits=2)
        end
        error === nothing && save_error !== nothing && (error = SaveFailedError(save_error))
    end
    broadcast_session!(state, session_id, frame; exclude_client=sender_id)
    broadcast_home!(state)
    error === nothing || throw(error)
    return frame, extra
end

function execute_editor_action(state::ServerState, client::ClientConnection, kind::String, data::AbstractDict, request_id)
    if kind == "subscribe"
        session_id = parse_uuid_value(get(data, "session_id", nothing), "session id")
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        set_client_session!(state, client, session_id)
        return session_reply(
            "session",
            current_session_frame(session_id, running);
            request_id=request_id,
        )
    end

    session_id = resolve_session_id(client, data)

    if kind == "start_project"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        frame = start_session!(state, session_id, running)
        broadcast_session!(state, session_id, frame; exclude_client=client.id)
        broadcast_home!(state)
        return session_reply("ack", frame; request_id=request_id)
    elseif kind == "restart_project"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        paused = lock(running.lock) do
            running.runner_status === :paused
        end
        if paused
            frame = start_session!(state, session_id, running)
            broadcast_session!(state, session_id, frame; exclude_client=client.id)
            broadcast_home!(state)
            return session_reply("ack", frame; request_id=request_id)
        end
    end

    if kind in SESSION_READ_ACTIONS
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        payload = worker_read(running, kind, data)
        return with_request_id(payload, request_id)
    elseif kind in SESSION_WRITE_ACTIONS
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        frame, extra = worker_mutate!(state, session_id, running, kind, data; sender_id=client.id)
        return session_reply("ack", frame; request_id=request_id,
            extra=isempty(extra) ? nothing : extra)
    elseif kind == "complete_symbols"
        return with_request_id(Dict{String,Any}(
            "type" => "symbols",
            "latex" => REPL.REPLCompletions.latex_symbols,
            "emoji" => REPL.REPLCompletions.emoji_symbols,
        ), request_id)
    elseif kind == "diagnostics"
        code = optional_string_field(data, "code")
        code === nothing && throw(ArgumentError("Missing text field \"code\"."))
        return with_request_id(Dict{String,Any}(
            "type" => "diagnostics",
            "diagnostics" => syntax_diagnostics(code),
        ), request_id)
    elseif kind == "list_packages"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        inventory = Base.invokelatest(package_inventory, running.root)
        response = Dict{String,Any}("type" => "packages")
        merge!(response, inventory)
        return with_request_id(response, request_id)
    elseif kind == "package_versions"
        name = required_string(data, "name")
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        payload = Base.invokelatest(package_versions_payload, running.root, name)
        response = Dict{String,Any}("type" => "package_versions")
        merge!(response, payload)
        return with_request_id(response, request_id)
    elseif kind == "import_status"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        entries = Base.invokelatest(import_status, running.root, import_lines_field(data))
        return with_request_id(Dict{String,Any}(
            "type" => "import_status",
            "entries" => entries,
        ), request_id)
    elseif kind == "set_package_compat"
        name = required_string(data, "name")
        action = required_string(data, "action")
        value = something(optional_string_field(data, "value"), "")
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        job, label = apply_package_compat(state, session_id, running, name, action; value=value)
        return with_request_id(Dict{String,Any}(
            "type" => "pkg_started",
            "job" => job,
            "label" => label,
            "status" => "running",
        ), request_id)
    elseif kind == "read_project_toml"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        payload = read_text_file_payload(canonical_path(running.root), "Project.toml")
        return with_request_id(Dict{String,Any}(
            "type" => "project_toml",
            "text" => payload["text"],
            "revision" => payload["revision"],
            "mtime" => payload["mtime"],
            "writable" => Base.invokelatest(project_writable, running.root),
        ), request_id)
    elseif kind == "write_project_toml"
        text = get(data, "text", nothing)
        text isa AbstractString || throw(ArgumentError("Missing text field \"text\"."))
        revision = optional_string_field(data, "revision")
        revision === nothing && throw(ArgumentError("Missing text field \"revision\"."))
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        job, label = apply_project_toml(state, session_id, running, text; revision=revision)
        return with_request_id(Dict{String,Any}(
            "type" => "pkg_started",
            "job" => job,
            "label" => label,
            "status" => "running",
        ), request_id)
    elseif kind == "add_registry"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        label = "add General registry"
        job = start_package_job!(state, session_id, running;
            label=label, cmd=registry_add_command(), restart=false, registry_changed=true)
        return with_request_id(Dict{String,Any}(
            "type" => "pkg_started",
            "job" => job,
            "label" => label,
            "status" => "running",
        ), request_id)
    elseif kind == "apply_imports"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        result = apply_imports(state, session_id, running, import_lines_field(data);
            sender_id=client.id)
        if result.frame === nothing
            return with_request_id(Dict{String,Any}(
                "type" => "pkg_started",
                "job" => result.job,
                "label" => result.label,
                "status" => "running",
            ), request_id)
        end
        return session_reply("ack", result.frame; request_id=request_id,
            extra=isempty(result.extra) ? nothing : result.extra)
    elseif kind == "package_operation"
        op = required_string(data, "op")
        names = String[]
        raw_names = get(data, "names", nothing)
        if raw_names !== nothing
            raw_names isa AbstractVector || throw(ArgumentError("The field \"names\" must be a list."))
            for item in raw_names
                item isa AbstractString || throw(ArgumentError("Each package name must be a string."))
                push!(names, String(item))
            end
        end
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        label = package_job_label(op, names)
        cmd = package_operation_command(running.root, op, names)
        job = start_package_job!(state, session_id, running; label, cmd, restart=true)
        return with_request_id(Dict{String,Any}(
            "type" => "pkg_started",
            "job" => job,
            "label" => label,
            "status" => "running",
        ), request_id)
    elseif kind == "cancel_pkg"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        cancelled = stop_package_job!(running)
        return with_request_id(Dict{String,Any}(
            "type" => "ack",
            "cancelled" => cancelled,
        ), request_id)
    elseif kind == "get_pkg_state"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        return with_request_id(package_state_payload(running), request_id)
    elseif kind == "list_project_files"
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        show_hidden = something(optional_bool_field(data, "show_hidden"), false)
        listing = project_file_tree(canonical_path(running.root); show_hidden=show_hidden)
        return with_request_id(Dict{String,Any}(
            "type" => "project_files",
            "tree" => listing["tree"],
            "truncated" => listing["truncated"],
        ), request_id)
    elseif kind == "read_text_file"
        relative = optional_string_field(data, "path")
        relative === nothing && throw(ArgumentError("Missing text field \"path\"."))
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))
        payload = read_text_file_payload(canonical_path(running.root), relative)
        response = Dict{String,Any}("type" => "text_file")
        merge!(response, payload)
        return with_request_id(response, request_id)
    elseif kind == "render_markdown"
        text = optional_string_field(data, "text")
        text === nothing && throw(ArgumentError("Missing text field \"text\"."))
        ncodeunits(text) <= 2 * MAX_TEXT_BYTES || throw(ArgumentError(
            "The Markdown text is larger than $(2 * MAX_TEXT_BYTES) bytes.",
        ))
        return with_request_id(Dict{String,Any}(
            "type" => "markdown_preview",
            "body" => markdown_preview_html(text),
        ), request_id)
    elseif kind == "set_layout"
        body = optional_string_field(data, "layout")
        body === nothing && throw(ArgumentError("Missing text field \"layout\"."))
        sizeof(body) <= MAX_LAYOUT_BYTES || throw(ArgumentError(
            "The layout is larger than $(MAX_LAYOUT_BYTES) bytes.",
        ))
        running = get_running_session(state, session_id)
        running === nothing && throw(KeyError(session_id))

        version = 0
        warning = nothing
        lock(running.lock) do
            running.layout = body
            running.layout_version += 1
            version = running.layout_version
            running.payload = merge(running.payload, Dict("layout" => body, "layout_version" => version))
            try
                write_layout(state.config_path, running.root, body)
            catch err
                warning = "The layout could not be saved: $(sprint(showerror, err))"
            end
        end
        broadcast_layout!(state, session_id, body, version; exclude_client=client.id)
        return with_request_id(Dict{String,Any}(
            "type" => "ack",
            "layout_version" => version,
            "warning" => warning,
        ), request_id)
    end

    throw(ArgumentError("Unknown editor action $(repr(kind))."))
end

function handle_editor_message!(state::ServerState, client::ClientConnection, data::AbstractDict)
    kind = get(data, "type", "")
    (kind isa AbstractString && kind in EDITOR_MESSAGE_TYPES) || return (false, true)

    request_id = get(data, "request_id", nothing)
    reply = try
        execute_editor_action(state, client, String(kind), data, request_id)
    catch err
        err isa InterruptException && rethrow()
        editor_error_message(err, request_id)
    end
    return (true, send_ws_msgpack(client, reply))
end
