const MAX_DIAGNOSTIC_CHARS = 8_000
const MAX_CATALOG_PREVIEW_BYTES = 120
const RESTART_WAIT_REPORT_SECONDS = 0.25
const OUTPUT_RENDERER_VERSION = 1
const MAX_PAYLOAD_CACHE_ENTRIES = 1024

struct RenderedOutputEntry
    run_id::Int
    key::Any
    value::Any
    output::Any
end

struct CatalogPreviewCacheEntry
    cell::UUID
    run_id::Int
    value::Any
    value_type::Any
    type_preview::Union{Nothing,String}
    preview::Union{Nothing,String}
end

"""
    PayloadCache(; max_entries=MAX_PAYLOAD_CACHE_ENTRIES)

Per-session memory cache for rendered outputs and catalog previews. Each map
holds at most `max_entries` entries. The cache never reaches the project files
or the saved payload.
"""
mutable struct PayloadCache
    const rendered::Dict{UUID,RenderedOutputEntry}
    const catalog::Dict{Symbol,CatalogPreviewCacheEntry}
    const max_entries::Int
end

function PayloadCache(; max_entries::Int=MAX_PAYLOAD_CACHE_ENTRIES)
    max_entries >= 0 || throw(ArgumentError("The payload cache bound cannot be negative."))
    return PayloadCache(Dict{UUID,RenderedOutputEntry}(),
        Dict{Symbol,CatalogPreviewCacheEntry}(), max_entries)
end

function Base.empty!(cache::PayloadCache)
    empty!(cache.rendered)
    empty!(cache.catalog)
    return cache
end

function cache_put!(dict::AbstractDict, key, value, limit::Int)
    limit <= 0 && return dict
    if !haskey(dict, key) && length(dict) >= limit
        delete!(dict, first(keys(dict)))
    end
    dict[key] = value
    return dict
end

function output_render_key(table_rows::Int)
    return (
        OUTPUT_RENDERER_VERSION,
        table_rows,
        MAX_OUTPUT_BYTES,
        TABLE_PAGE_ROWS,
        TABLE_PREVIEW_COLUMNS,
        TABLE_FIELD_BYTES,
        get(ENV, "LANG", nothing),
        get(ENV, "LC_ALL", nothing),
    )
end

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
    "move_sheet",
    "set_imports",
    "set_layout",
    "list_project_files",
    "read_text_file",
))

function truncate_text(text::AbstractString, limit::Int=MAX_DIAGNOSTIC_CHARS)
    length(text) <= limit && return String(text)
    return first(text, limit) * "\n… (truncated)"
end

"""
    suppresses_output(code)

Report whether a cell keeps its value but shows no output. Julia's parser drops
the trailing semicolon, so read the raw source instead of the parsed expression.
"""
suppresses_output(code::AbstractString) = REPL.ends_with_semicolon(code)

function diagnostic_cells(session::Session, cell::Cell, err)
    if err isa Union{CyclicReferenceError,MultipleDefinitionsError}
        return err.cells
    elseif err isa LayerError
        sources = PlutoDependencyExplorer.where_assigned(session.topology.topology, Set(err.symbols))
        return sorted_cells(filter(source -> source.layer === :summary, sources))
    end
    return [cell]
end

function blocking_cells(session::Session, cell::Cell)
    topology = session.topology.topology
    refs = topology.nodes[cell].references
    return sorted_cells(filter(PlutoDependencyExplorer.all_cells(topology)) do source
        source.id != cell.id && session.statuses[source.id] in (:error, :blocked) || return false
        node = topology.nodes[source]
        # Match the dependency edges that the evaluator uses to block cells.
        return !(isdisjoint(refs, node.definitions) && isdisjoint(refs, node.soft_definitions) &&
            isdisjoint(refs, node.funcdefs_without_signatures))
    end)
end

function cell_error_payload(session::Session, cell::Cell, status::Symbol)
    if haskey(session.diagnostics, cell.id)
        err = session.diagnostics[cell.id]
        message = try
            Base.invokelatest(sprint, showerror, err)
        catch
            string(typeof(err))
        end
        return Dict(
            "type" => string(nameof(typeof(err))),
            "message" => truncate_text(message),
            "cells" => [string(source.id) for source in diagnostic_cells(session, cell, err)],
        )
    elseif status === :blocked
        if session.import_error !== nothing
            return Dict(
                "type" => "ImportError",
                "message" => "Blocked by module import error.",
            )
        end
        return Dict(
            "type" => "Blocked",
            "message" => "Blocked by an upstream error.",
            "cells" => [string(source.id) for source in blocking_cells(session, cell)],
        )
    end
    return nothing
end

function sheet_status(session::Session, sheet::SheetFile)
    has_blocked = false
    for cell in sheet.cells
        status = get(session.statuses, cell.id, :error)
        status === :error && return "error"
        status === :blocked && (has_blocked = true)
    end
    return has_blocked ? "blocked" : "ok"
end

function ordered_sheets(session::Session)
    by_name = sheet_by_name(session)
    ordered = SheetFile[]
    for name in session.project.sheet_order
        sheet = get(by_name, name, nothing)
        sheet === nothing || push!(ordered, sheet)
    end
    return ordered
end

function visible_cell_output(session::Session, cell::Cell)
    get(session.statuses, cell.id, :error) === :ok || return nothing
    suppresses_output(cell.code) && return nothing
    return get(session.outputs, cell.id, nothing)
end

function rendered_cell_output(session::Session, cell::Cell,
    cache::Union{Nothing,PayloadCache}=nothing; table_rows::Int=TABLE_PAGE_ROWS,
)
    value = visible_cell_output(session, cell)
    value === nothing && return nothing
    cache === nothing && return render_cell_output(value; table_rows=table_rows)

    run_id = get(session.output_runs, cell.id, 0)
    key = output_render_key(table_rows)
    cached = get(cache.rendered, cell.id, nothing)
    if cached !== nothing && cached.run_id == run_id && cached.key == key &&
       cached.value === value
        return cached.output
    end

    rendered = render_cell_output(value; table_rows=table_rows)
    cache_put!(cache.rendered, cell.id,
        RenderedOutputEntry(run_id, key, value, rendered), cache.max_entries)
    return rendered
end

function cell_state_payload(session::Session, cell::Cell;
    include_output::Bool=true,
    cache::Union{Nothing,PayloadCache}=nothing,
)
    inspected = inspect(session, cell.id)
    runtime_ns = haskey(session.runtimes, cell.id) ? round(Int64, session.runtimes[cell.id] * 1e9) : nothing

    payload = Dict{String,Any}(
        "id" => string(cell.id),
        "sheet" => cell.sheet,
        "layer" => string(cell.layer),
        "code" => cell.code,
        "folded" => cell.folded,
        "disabled" => cell.disabled,
        "metadata" => copy(cell.metadata),
        "status" => string(inspected.status),
        "definitions" => [string(sym) for sym in inspected.definitions],
        "references" => [string(sym) for sym in inspected.references],
        "runtime_ns" => runtime_ns,
        "logs" => [
            Dict(
                "level" => string(log.level),
                "message" => log.message,
                "time" => log.time,
            )
            for log in get(session.logs, cell.id, CellLog[])
        ],
        "error" => cell_error_payload(session, cell, inspected.status),
    )
    if include_output
        payload["output"] = rendered_cell_output(session, cell, cache)
    end
    return payload
end

function catalog_preview(value)
    try
        preview = Base.invokelatest(compact_value_preview, value, MAX_CATALOG_PREVIEW_BYTES)
        return String(strip(replace(preview, r"\s+" => " ")))
    catch err
        err isa InterruptException && rethrow()
        return nothing
    end
end

function cached_catalog_preview(session::Session, entry::CatalogEntry,
    cache::PayloadCache,
)
    bound_value = value(session, entry.name)
    run_id = get(session.output_runs, entry.cell, 0)
    cached = get(cache.catalog, entry.name, nothing)
    if cached !== nothing && cached.cell == entry.cell && cached.run_id == run_id &&
       cached.value === bound_value && cached.value_type === entry.value_type
        return cached.type_preview, cached.preview
    end

    type_preview = catalog_preview(entry.value_type)
    preview = catalog_preview(bound_value)
    cache_put!(cache.catalog, entry.name,
        CatalogPreviewCacheEntry(entry.cell, run_id, bound_value, entry.value_type,
            type_preview, preview),
        cache.max_entries)
    return type_preview, preview
end

function catalog_state_payload(session::Session,
    cache::Union{Nothing,PayloadCache}=nothing,
)
    entries = catalog(session)
    payload = Dict{String,Any}[]
    seen = Set{Symbol}()
    for entry in entries
        type_preview = nothing
        preview = nothing
        if entry.value_type !== nothing
            push!(seen, entry.name)
            if cache === nothing
                type_preview = catalog_preview(entry.value_type)
                preview = catalog_preview(value(session, entry.name))
            else
                type_preview, preview = cached_catalog_preview(session, entry, cache)
            end
        end
        edit_check = visual_edit_check(session, entry)
        push!(payload, Dict(
            "name" => string(entry.name),
            "cell" => string(entry.cell),
            "sheet" => entry.sheet,
            "layer" => string(entry.layer),
            "status" => string(entry.status),
            "value_type" => type_preview,
            "preview" => preview,
            "visual_editor" => visual_editor_payload(entry.visual_editor),
            "editable" => edit_check.editable,
            "edit_reason" => edit_check.reason,
        ))
    end
    cache === nothing || filter!(pair -> pair.first in seen, cache.catalog)
    return payload
end

function prune_payload_cache!(cache::PayloadCache, session::Session)
    filter!(cache.rendered) do pair
        id, entry = pair
        haskey(session.cells, id) || return false
        entry.run_id == get(session.output_runs, id, 0) || return false
        return entry.value === get(session.outputs, id, nothing)
    end
    filter!(cache.catalog) do pair
        name, entry = pair
        cell_id = get(session.symbol_links, name, nothing)
        cell_id === nothing && return false
        cell_id == entry.cell || return false
        return entry.run_id == get(session.output_runs, cell_id, 0)
    end
    return cache
end

function session_sheets_payload(session::Session)
    return [
        Dict(
            "name" => sheet.name,
            "kind" => string(sheet.kind),
            "display_order" => [string(cell_id) for cell_id in sheet.display_order],
            "status" => sheet_status(session, sheet),
        )
        for sheet in ordered_sheets(session)
    ]
end

function session_stats_payload(session::Session)
    return Dict(
        "cells_analyzed" => session.stats.cells_analyzed,
        "cells_evaluated" => session.stats.cells_evaluated,
        "topology_time" => session.stats.topology_time,
        "evaluation_time" => session.stats.evaluation_time,
    )
end

function session_state_payload(id::UUID, session::Session;
    cache::Union{Nothing,PayloadCache}=nothing,
)
    import_error = if session.import_error === nothing
        nothing
    else
        truncate_text(Base.invokelatest(sprint, showerror, session.import_error))
    end
    cells = Dict{String,Any}(
        string(cell.id) => cell_state_payload(session, cell; cache=cache)
        for cell in ordered_cells(session)
    )
    catalog_payload = catalog_state_payload(session, cache)
    cache === nothing || prune_payload_cache!(cache, session)
    return Dict(
        "id" => string(id),
        "name" => session.project.name,
        "root" => session.root,
        "status" => string(project_status(session)),
        "imports" => copy(session.project.imports),
        "import_error" => import_error,
        "sheet_order" => copy(session.project.sheet_order),
        "include_order" => copy(session.project.includes),
        "sheets" => session_sheets_payload(session),
        "cells" => cells,
        "catalog" => catalog_payload,
        "stats" => session_stats_payload(session),
    )
end

"""
    session_state_payload(id, running)

Build a full serializable snapshot of one live session for the editor UI.
"""
session_state_payload(id::UUID, running::RunningSession) = lock(running.lock) do
    running.payload
end

function parse_uuid_value(raw, label::AbstractString)
    raw isa AbstractString || throw(ArgumentError("Invalid $label."))
    try
        return UUID(String(raw))
    catch
        throw(ArgumentError("Invalid $label."))
    end
end

function optional_string_field(payload::AbstractDict, key::AbstractString)
    haskey(payload, key) || return nothing
    value = payload[key]
    value === nothing && return nothing
    value isa AbstractString || throw(ArgumentError("The field $(repr(key)) must be a string."))
    return String(value)
end

function optional_bool_field(payload::AbstractDict, key::AbstractString)
    haskey(payload, key) || return nothing
    value = payload[key]
    value === nothing && return nothing
    value isa Bool || throw(ArgumentError("The field $(repr(key)) must be a boolean."))
    return value
end

function optional_int_field(payload::AbstractDict, key::AbstractString)
    haskey(payload, key) || return nothing
    value = payload[key]
    value === nothing && return nothing
    (value isa Integer && !(value isa Bool)) || throw(ArgumentError("The field $(repr(key)) must be an integer."))
    return Int(value)
end

function optional_dict_field(payload::AbstractDict, key::AbstractString)
    haskey(payload, key) || return nothing
    value = payload[key]
    value === nothing && return nothing
    value isa AbstractDict || throw(ArgumentError("The field $(repr(key)) must be a map."))
    return value
end

function required_bool_field(payload::AbstractDict, key::AbstractString)
    value = optional_bool_field(payload, key)
    value === nothing && throw(ArgumentError("Missing boolean field $(repr(key))."))
    return value
end

function required_int_field(payload::AbstractDict, key::AbstractString)
    value = optional_int_field(payload, key)
    value === nothing && throw(ArgumentError("Missing integer field $(repr(key))."))
    return value
end

function cell_restore_index(session::Session, sheet::String, position::AbstractDict)
    index = required_int_field(position, "index")
    index >= 1 || throw(ArgumentError("The restore index must be positive."))
    order = same_sheet_cells(session.sheets, sheet).display_order

    next_id = optional_string_field(position, "next_cell_id")
    if next_id !== nothing
        next_index = findfirst(==(parse_uuid_value(next_id, "next cell id")), order)
        next_index === nothing || return next_index
    end

    previous_id = optional_string_field(position, "previous_cell_id")
    if previous_id !== nothing
        previous_index = findfirst(==(parse_uuid_value(previous_id, "previous cell id")), order)
        previous_index === nothing || return previous_index + 1
    end

    return min(index, length(order) + 1)
end

function resolve_session_id(client::ClientConnection, data::AbstractDict)
    if haskey(data, "session_id") && data["session_id"] !== nothing
        return parse_uuid_value(data["session_id"], "session id")
    end
    client.session_id === nothing && throw(ArgumentError("No session is selected for this connection."))
    return client.session_id
end

function update_multiple_cells!(session::Session, updates; format_codes::Bool=false)
    updates isa AbstractVector || throw(ArgumentError("The field \"updates\" must be a list."))
    isempty(updates) && return session

    replacements = Dict{UUID,Cell}()
    seeds = Set{UUID}()
    for item in updates
        item isa AbstractDict || throw(ArgumentError("Each cell update must be a map."))
        id = parse_uuid_value(get(item, "cell_id", nothing), "cell id")
        code = optional_string_field(item, "code")
        code === nothing && throw(ArgumentError("Missing text field \"code\"."))
        if format_codes
            formatted = try_format_code(code)
            formatted === nothing || (code = formatted)
        end
        existing = get(replacements, id) do
            get_cell(session, id)
        end
        replacements[id] = copy_cell(existing; code=code)
        existing.disabled || push!(seeds, id)
    end

    sheets = SheetFile[
        SheetFile(file.name; version=file.version, kind=file.kind,
            cells=Cell[get(replacements, cell.id, cell) for cell in file.cells],
            display_order=copy(file.display_order))
        for file in session.sheets
    ]
    return apply_change!(session; sheets=sheets, seeds=seeds)
end

function with_request_id(payload::Dict{String,Any}, request_id)
    request_id === nothing || (payload["request_id"] = request_id)
    return payload
end

"""
    import_lines_field(data)

Read the `imports` field of one request as a list of strings.
"""
function import_lines_field(data::AbstractDict)
    raw = get(data, "imports", nothing)
    raw isa AbstractVector || throw(ArgumentError("The field \"imports\" must be a list."))
    lines = String[]
    for item in raw
        item isa AbstractString || throw(ArgumentError("Each import line must be a string."))
        trimmed = strip(String(item))
        isempty(trimmed) || push!(lines, trimmed)
    end
    return lines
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
    elseif err isa WorkerActionError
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

const SESSION_READ_ACTIONS = Set(("get_output_page", "complete", "docs", "visual_edit_data"))
const SESSION_WRITE_ACTIONS = Set((
    "add_cell",
    "update_cell",
    "format_cell",
    "update_visual_value",
    "run_multiple_cells",
    "delete_cell",
    "move_cell",
    "set_folded",
    "set_disabled",
    "add_sheet",
    "rename_sheet",
    "delete_sheet",
    "move_sheet",
    "set_imports",
    "restart_project",
))

"""
    session_action!(session, kind, data)

Apply one cell, sheet, or import action to a live session and return the extra
reply fields. The project worker calls this function. The server never touches
a session directly.
"""
function session_action!(session::Session, kind::AbstractString, data::AbstractDict)
    if kind == "add_cell"
        sheet = required_string(data, "sheet")
        code = something(optional_string_field(data, "code"), "")
        layer = optional_string_field(data, "layer")
        folded = optional_bool_field(data, "folded")
        disabled = something(optional_bool_field(data, "disabled"), false)
        metadata = optional_dict_field(data, "metadata")
        metadata === nothing || (metadata = validate_cell_metadata(metadata))
        index = optional_int_field(data, "index")
        restore_position = optional_dict_field(data, "restore_position")
        index !== nothing && restore_position !== nothing &&
            throw(ArgumentError("Set either index or restore_position, not both."))
        cell_id = haskey(data, "cell_id") && data["cell_id"] !== nothing ?
            parse_uuid_value(data["cell_id"], "cell id") : uuid4()

        insertion_index = restore_position === nothing ? index :
            cell_restore_index(session, sheet, restore_position)
        add_cell!(session, sheet, code; id=cell_id, layer=layer, folded=folded,
            disabled=disabled, metadata=something(metadata, Dict{String,Any}()),
            index=insertion_index)
        return Dict{String,Any}("cell_id" => string(cell_id))
    elseif kind == "update_cell"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        code = optional_string_field(data, "code")
        layer = optional_string_field(data, "layer")
        folded = optional_bool_field(data, "folded")
        disabled = optional_bool_field(data, "disabled")
        sheet = optional_string_field(data, "sheet")
        metadata = optional_dict_field(data, "metadata")
        metadata_patch = optional_dict_field(data, "metadata_patch")
        metadata !== nothing && metadata_patch !== nothing &&
            throw(ArgumentError("Set either metadata or metadata_patch, not both."))
        metadata === nothing || (metadata = validate_cell_metadata(metadata))
        metadata_patch === nothing || (metadata_patch = validate_cell_metadata(metadata_patch))
        force_run = something(optional_bool_field(data, "force_run"), false)
        format_save = something(optional_bool_field(data, "format"), false)

        existing = get_cell(session, cell_id)
        if format_save
            source = code === nothing ? existing.code : code
            formatted = try_format_code(source)
            formatted === nothing || (code = formatted)
        end
        next_metadata = metadata_patch === nothing ? metadata :
            merge(existing.metadata, metadata_patch)
        unchanged_code = code === nothing || code == existing.code
        unchanged_other = layer === nothing && folded === nothing &&
            disabled === nothing && sheet === nothing && next_metadata === nothing
        if force_run && unchanged_code && unchanged_other && !existing.disabled
            apply_change!(session; seeds=Set{UUID}((cell_id,)))
        else
            update_cell!(session, cell_id;
                code=code,
                layer=layer,
                folded=folded,
                disabled=disabled,
                metadata=next_metadata,
                sheet=sheet,
                force_run=force_run,
            )
        end
        return Dict{String,Any}()
    elseif kind == "format_cell"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        code = optional_string_field(data, "code")
        result = format_cell!(session, cell_id; code=code)
        return Dict{String,Any}(
            "cell_id" => string(cell_id),
            "code" => result.code,
            "changed" => result.changed,
        )
    elseif kind == "update_visual_value"
        name = Symbol(required_string(data, "name"))
        haskey(data, "value") || throw(ArgumentError("Missing field \"value\"."))
        cell_id = set_visual_value!(session, name, data["value"])
        return Dict{String,Any}("cell_id" => string(cell_id))
    elseif kind == "run_multiple_cells"
        updates = get(data, "updates", nothing)
        format_save = something(optional_bool_field(data, "format"), false)
        update_multiple_cells!(session, updates; format_codes=format_save)
        return Dict{String,Any}()
    elseif kind == "delete_cell"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        delete_cell!(session, cell_id)
        return Dict{String,Any}()
    elseif kind == "move_cell"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        index = required_int_field(data, "index")
        sheet = optional_string_field(data, "sheet")
        move_cell!(session, cell_id, index; sheet=sheet)
        return Dict{String,Any}()
    elseif kind == "set_folded"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        folded = required_bool_field(data, "folded")
        set_folded!(session, cell_id, folded)
        return Dict{String,Any}()
    elseif kind == "set_disabled"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        disabled = required_bool_field(data, "disabled")
        set_disabled!(session, cell_id, disabled)
        return Dict{String,Any}()
    elseif kind == "add_sheet"
        raw_name = required_string(data, "name")
        sheet_name = normalize_sheet_name(strip(raw_name))
        raw_kind = something(optional_string_field(data, "kind"), "calculation")
        index = optional_int_field(data, "index")
        add_sheet!(session, sheet_name; kind=Symbol(raw_kind), index=index)
        return Dict{String,Any}("sheet" => sheet_name)
    elseif kind == "rename_sheet"
        name = required_string(data, "name")
        sheet_name = normalize_sheet_name(strip(required_string(data, "new_name")))
        rename_sheet!(session, name, sheet_name)
        return Dict{String,Any}("sheet" => sheet_name)
    elseif kind == "delete_sheet"
        name = required_string(data, "name")
        delete_sheet!(session, name)
        return Dict{String,Any}()
    elseif kind == "move_sheet"
        name = required_string(data, "name")
        index = required_int_field(data, "index")
        move_sheet!(session, name, index)
        return Dict{String,Any}()
    elseif kind == "set_imports"
        lines = import_lines_field(data)
        environment_changed = something(optional_bool_field(data, "environment_changed"), false)
        if lines == session.project.imports && (environment_changed || session.import_error !== nothing)
            Base.invokelatest(restart!, session)
        else
            set_imports!(session, lines)
        end
        return Dict{String,Any}()
    elseif kind == "restart_project"
        Base.invokelatest(restart!, session)
        return Dict{String,Any}()
    end
    throw(ArgumentError("Unknown session action $(repr(kind))."))
end

"""
    session_read(session, kind, data)

Answer one read-only request against a live session.
"""
function session_read(session::Session, kind::AbstractString, data::AbstractDict)
    if kind == "get_output_page"
        cell_id = parse_uuid_value(get(data, "cell_id", nothing), "cell id")
        page = required_int_field(data, "page")
        0 <= page <= div(typemax(Int), TABLE_PAGE_ROWS) ||
            throw(ArgumentError("Invalid page index."))
        value = visible_cell_output(session, get_cell(session, cell_id))
        output = Base.invokelatest() do
            value !== nothing && Tables.istable(value) ||
                throw(ArgumentError("Cell has no table output."))
            return table_output(value, page)
        end
        return Dict{String,Any}("type" => "output_page", "output" => output)
    elseif kind == "complete"
        code = required_string(data, "code")
        offset = required_int_field(data, "pos")
        operators = something(optional_bool_field(data, "operators"), false)
        payload = Base.invokelatest(
            completions_payload, code, offset, session.workspace, session.root;
            operators=operators,
        )
        response = Dict{String,Any}("type" => "completions")
        merge!(response, payload)
        return response
    elseif kind == "docs"
        # An empty query is a no-op, so the pane can clear without an error.
        query = something(optional_string_field(data, "query"), "")
        payload = Base.invokelatest(docs_payload, session.workspace, query)
        response = Dict{String,Any}("type" => "docs")
        merge!(response, payload)
        return response
    elseif kind == "visual_edit_data"
        name = required_string(data, "name")
        return visual_edit_data(session, Symbol(name))
    elseif kind == "print_report"
        names = String[]
        raw_names = get(data, "sheets", nothing)
        if raw_names !== nothing
            raw_names isa AbstractVector || throw(ArgumentError("The field \"sheets\" must be a list."))
            for item in raw_names
                item isa AbstractString || throw(ArgumentError("Each sheet name must be a string."))
                push!(names, String(item))
            end
        end
        selected = [sheet for sheet in ordered_sheets(session) if sheet.kind === :summary]
        isempty(names) || filter!(sheet -> sheet.name in names, selected)
        return Dict{String,Any}(
            "type" => "print_report",
            "report" => Dict{String,Any}(
                "name" => session.project.name,
                "sheets" => [Dict{String,Any}(
                    "name" => sheet.name,
                    "cards" => [print_card_payload(session, cell_id)
                        for cell_id in sheet.display_order],
                ) for sheet in selected],
            ),
        )
    end
    throw(ArgumentError("Unknown session read $(repr(kind))."))
end

function worker_mutate!(state::ServerState, session_id::UUID, running::RunningSession,
    kind::AbstractString, data::AbstractDict; sender_id::Union{Nothing,UUID}=nothing,
    package_job::Union{Nothing,Int}=nothing,
)
    started = time_ns()
    frame, extra, error = lock(running.worker_lock) do
        waited = (time_ns() - started) / 1e9
        kind == "set_imports" && check_import_job(running, package_job)
        if kind == "restart_project" && !worker_alive(current_worker(running))
            return restart_worker!(running, session_id), Dict{String,Any}(), nothing
        end
        result = project_worker_call(running) do worker
            call_worker_apply(worker, kind, data)
        end
        error = result["ok"] ? nothing : WorkerActionError(result["error"])
        haskey(result, "snapshot") || throw(error)
        save_error = result["save_error"]
        frame = lock(running.lock) do
            running.closed && throw(ArgumentError("The project is closed."))
            if kind != "restart_project" || save_error !== nothing
                running.save_error = save_error
                save_error === nothing && (running.last_saved = timestamp())
            end
            return begin_revision!(session_id, running, running.payload, result["snapshot"])
        end
        extra = get(result, "extra", Dict{String,Any}())
        if kind == "restart_project" && waited >= RESTART_WAIT_REPORT_SECONDS
            extra["wait_seconds"] = round(waited; digits=2)
        end
        error === nothing && save_error !== nothing && (error = SaveFailedError(save_error))
        return frame, extra, error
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
