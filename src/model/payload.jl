const MAX_DIAGNOSTIC_CHARS = 8_000
const MAX_CATALOG_PREVIEW_BYTES = 120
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

function output_render_key(table_rows::Union{Nothing,Int}, mode::Symbol=:preview)
    return (
        OUTPUT_RENDERER_VERSION,
        mode,
        table_rows,
        MAX_OUTPUT_BYTES,
        MAX_REPORT_OUTPUT_BYTES,
        REPORT_TABLE_ROWS,
        TABLE_PAGE_ROWS,
        TABLE_PREVIEW_COLUMNS,
        TABLE_FIELD_BYTES,
        get(ENV, "LANG", nothing),
        get(ENV, "LC_ALL", nothing),
    )
end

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

runtime_error_type(err::RemoteCellError) = err.error_type
runtime_error_type(err) = string(nameof(typeof(err)))

function cell_error_payload(session::Session, cell::Cell, status::Symbol)
    if haskey(session.diagnostics, cell.id)
        err = session.diagnostics[cell.id]
        message = try
            Base.invokelatest(sprint, showerror, err)
        catch
            string(typeof(err))
        end
        return Dict(
            "type" => runtime_error_type(err),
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
    sheet_disabled(session, sheet) && return "disabled"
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
    for name in ordered_sheet_names(session)
        sheet = get(by_name, name, nothing)
        sheet === nothing || push!(ordered, sheet)
    end
    return ordered
end

function visible_cell_output(session::Session, cell::Cell)
    get(session.statuses, cell.id, :error) === :ok || return nothing
    is_remote(session) && return get(session.outputs, cell.id, nothing)
    suppresses_output(cell.code) && return nothing
    return get(session.outputs, cell.id, nothing)
end

function cell_defines_function(session::Session, cell::Cell)
    nodes = session.topology.topology.nodes
    haskey(nodes, cell) || return false
    node = nodes[cell]
    return !isempty(node.funcdefs_with_signatures) ||
        !isempty(node.funcdefs_without_signatures)
end

function render_cell_value(session::Session, cell::Cell, value;
    table_rows::Union{Nothing,Int}=nothing, mode::Symbol=:preview,
)
    if value isa Function && cell_defines_function(session, cell)
        return Base.invokelatest(function_output, value)
    end
    return render_cell_output(value; table_rows=table_rows, mode=mode)
end

function rendered_cell_output(session::Session, cell::Cell,
    cache::Union{Nothing,PayloadCache}=nothing;
    table_rows::Union{Nothing,Int}=nothing, mode::Symbol=:preview,
)
    is_remote(session) && return visible_cell_output(session, cell)
    value = visible_cell_output(session, cell)
    value === nothing && return nothing
    cache === nothing && return render_cell_value(session, cell, value;
        table_rows=table_rows, mode=mode)

    run_id = get(session.output_runs, cell.id, 0)
    key = output_render_key(table_rows, mode)
    cached = get(cache.rendered, cell.id, nothing)
    if cached !== nothing && cached.run_id == run_id && cached.key == key &&
       cached.value === value
        return cached.output
    end

    rendered = render_cell_value(session, cell, value;
        table_rows=table_rows, mode=mode)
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
        if is_remote(session)
            summary = find_value_summary(session, entry.cell, entry.name)
            if summary !== nothing
                push!(seen, entry.name)
                type_preview = summary.type_preview
                preview = summary.preview
            end
        elseif entry.value_type !== nothing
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
    is_remote(session) && return cache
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
            "disabled" => sheet_disabled(session, sheet),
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
        "include_order" => copy(session.topology.include_order),
        "folders" => copy(session.project.folders),
        "sheets" => session_sheets_payload(session),
        "cells" => cells,
        "catalog" => catalog_payload,
        "stats" => session_stats_payload(session),
    )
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

function required_string(payload, key::AbstractString)
    value = get(payload, key, nothing)
    value isa AbstractString || throw(ArgumentError("Missing text field $(repr(key))."))
    isempty(strip(value)) && throw(ArgumentError("The field $(repr(key)) cannot be empty."))
    return String(value)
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
            ensure_cell_enabled(session, id)
        end
        replacements[id] = copy_cell(existing; code=code)
        existing.disabled || push!(seeds, id)
    end

    sheets = SheetFile[
        SheetFile(file.name; version=file.version, kind=file.kind,
            metadata=file.metadata,
            cells=Cell[get(replacements, cell.id, cell) for cell in file.cells],
            display_order=copy(file.display_order))
        for file in session.sheets
    ]
    return apply_change!(session; sheets=sheets, seeds=seeds)
end

"""
    string_list_field(data, key)

Read an optional list of strings from one request field.
"""
function string_list_field(data::AbstractDict, key::AbstractString)
    raw = get(data, key, nothing)
    raw === nothing && return String[]
    raw isa AbstractVector || throw(ArgumentError("The field $(repr(key)) must be a list."))
    values = String[]
    for item in raw
        item isa AbstractString ||
            throw(ArgumentError("Each entry in $(repr(key)) must be a string."))
        push!(values, String(item))
    end
    return values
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


function print_cell_payload(session::Session, id::UUID)
    cell = get_cell(session, id)
    status = get(session.statuses, id, :error)
    # Report outputs exist only in the print response, so large figures never enter snapshots.
    output = if status === :ok && !suppresses_output(cell.code)
        is_remote(session) ?
            runner_call_or_error(session,
                SourcebooksRunner.FormatCellRequest(id, REPORT_TABLE_ROWS; mode=:report)).output :
            rendered_cell_output(session, cell;
                table_rows=REPORT_TABLE_ROWS, mode=:report)
    else
        nothing
    end
    return Dict(
        "id" => string(id),
        "output" => output,
        "error" => cell_error_payload(session, cell, status),
    )
end
