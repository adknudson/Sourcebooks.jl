const MAX_OUTPUT_BYTES = 8_000
const MAX_REPORT_OUTPUT_BYTES = 4 * 1024 * 1024
const TABLE_MIME = "application/vnd.sourcebooks.table"
const TABLE_PAGE_ROWS = 10
const REPORT_TABLE_ROWS = 5_000
const TABLE_PREVIEW_COLUMNS = 8
const TABLE_FIELD_BYTES = 80
const TREE_MIME = "application/vnd.sourcebooks.tree"
const TREE_DISPLAY_LIMIT = 30
const TREE_MAX_DEPTH = 3
const TREE_FIELD_BYTES = 120
const MAX_FUNCTION_METHODS = 30
const OUTPUT_MIMES = (MIME"text/html"(), MIME"image/svg+xml"(), MIME"image/png"(),
    MIME"text/markdown"(), MIME"text/plain"())

struct OutputLimitReached <: Exception end
struct TreeViewerProbe end
const TREE_VIEWER_SHOW = which(show, (IO, TreeViewerProbe))
const TREE_VIEWER_SHOW_MIME = which(show, (IO, MIME"text/plain", TreeViewerProbe))

struct OutputPreviewIO <: IO
    buffer::IOBuffer
    limit::Int
end

Base.isopen(io::OutputPreviewIO) = isopen(io.buffer)
Base.iswritable(io::OutputPreviewIO) = isopen(io)
Base.position(io::OutputPreviewIO) = position(io.buffer)

function Base.write(io::OutputPreviewIO, byte::UInt8)
    position(io) < io.limit || throw(OutputLimitReached())
    return write(io.buffer, byte)
end

function Base.unsafe_write(io::OutputPreviewIO, ptr::Ptr{UInt8}, count::UInt)
    available = UInt(io.limit - position(io))
    written = Base.unsafe_write(io.buffer, ptr, min(count, available))
    count <= available || throw(OutputLimitReached())
    return written
end

function capture_preview(write_value, limit::Int)
    buffer = IOBuffer()
    io = IOContext(OutputPreviewIO(buffer, limit), :limit => true, :compact => true,
        :displaysize => (24, 80), :color => false)
    truncated = false
    try
        write_value(io)
    catch err
        err isa OutputLimitReached || rethrow()
        truncated = true
    end
    return take!(buffer), truncated
end

function preview_text(bytes::Vector{UInt8})
    text = String(bytes)
    # The byte limit can end within a UTF-8 character.
    return isvalid(text) ? text : join(isvalid(c) ? c : '?' for c in text)
end

function compact_value_preview(value, limit::Int)
    bytes, truncated = capture_preview(limit) do io
        value isa AbstractString ? print(io, value) : show(io, value)
    end
    text = preview_text(bytes)
    return truncated ? text * "…" : text
end

function report_value_text(value)
    try
        return value isa AbstractString ? String(value) : sprint(show, value)
    catch err
        err isa InterruptException && rethrow()
        return "Error showing value: $(sprint(showerror, err))"
    end
end

function table_output(value, page::Int; max_rows::Int=TABLE_PAGE_ROWS, report::Bool=false)
    rows = Tables.rows(value)
    schema = Tables.schema(rows)
    names = isnothing(schema) ? nothing : schema.names
    data = Vector{String}[]
    has_more = false
    column_limit = report ? typemax(Int) : TABLE_PREVIEW_COLUMNS
    cell_text = report ?
        report_value_text :
        (item -> compact_value_preview(item, TABLE_FIELD_BYTES))
    for row in Iterators.drop(rows, page * TABLE_PAGE_ROWS)
        if length(data) == max_rows
            has_more = true
            break
        end
        isnothing(names) && (names = Tables.columnnames(row))
        column_count = min(length(names), column_limit)
        push!(data, [cell_text(Tables.getcolumn(row, col)) for col in 1:column_count])
    end
    names = something(names, ())
    columns = [report ? report_value_text(string(names[col])) :
               compact_value_preview(string(names[col]), TABLE_FIELD_BYTES)
        for col in 1:min(length(names), column_limit)]
    return Dict("mime" => TABLE_MIME, "body" => Dict(
        "columns" => columns,
        "columns_truncated" => length(names) > column_limit,
        "rows" => data,
        "page" => page,
        "has_more" => has_more,
    ))
end

function tree_eligible(value)
    return use_tree_viewer_for_struct(value)
end

tree_eligible(::AbstractRange) = false
function tree_eligible(value::AbstractVector)
    return try
        eltype(eachindex(value)) === Int
    catch
        false
    end
end
tree_eligible(::AbstractSet) = true
tree_eligible(::AbstractDict) = true
tree_eligible(::Tuple) = true
tree_eligible(::NamedTuple) = true
tree_eligible(::Pair) = true

function use_tree_viewer_for_struct(value)
    t = typeof(value)
    isstruct = try
        t isa DataType &&
            which(show, (IO, MIME"text/plain", t)) === TREE_VIEWER_SHOW_MIME &&
            which(show, (IO, t)) === TREE_VIEWER_SHOW
    catch
        false
    end
    isstruct || return false
    return nfields(value) != 0 || sizeof(value) == 0
end

tree_short_type_name(value) = try
    string(nameof(typeof(value)))
catch
    ""
end

tree_array_prefix(value::Vector) = string(eltype(value))
function tree_array_prefix(value)
    original = try
        sprint(Base.showarg, value, false; context=(:limit => true))
    catch
        string(typeof(value))
    end
    return string(lstrip(original, ':'))
end

function tree_text_output(value, limit::Int=TREE_FIELD_BYTES)
    bytes, truncated = try
        capture_preview(io -> show(io, MIME"text/plain"(), value), limit)
    catch err
        err isa InterruptException && rethrow()
        return try
            error_bytes, error_truncated = capture_preview(MAX_OUTPUT_BYTES) do io
                print(io, "Error showing value: ")
                showerror(io, err)
            end
            text = preview_text(error_bytes)
            Dict("mime" => "text/plain", "body" => error_truncated ? text * "…" : text)
        catch display_err
            display_err isa InterruptException && rethrow()
            Dict("mime" => "text/plain", "body" => "Error showing value.")
        end
    end
    text = preview_text(bytes)
    return Dict("mime" => "text/plain", "body" => truncated ? text * "…" : text)
end

function tree_limit(depth::Int)
    return depth < 3 ? TREE_DISPLAY_LIMIT ÷ (1 + 2 * depth) : 0
end

function collect_tree_elements(make_element, items, limit::Int)
    elements = Any[]
    has_more = false
    for item in items
        if length(elements) < limit
            push!(elements, make_element(item))
        else
            has_more = true
            break
        end
    end
    has_more && push!(elements, "more")
    return elements
end

function tree_value(value, seen::Vector{Any}, depth::Int)
    if depth < TREE_MAX_DEPTH && tree_eligible(value)
        if any(item -> item === value, seen)
            return Dict("mime" => TREE_MIME, "body" => Dict("type" => "circular"))
        end
        return Dict("mime" => TREE_MIME, "body" => tree_data(value, seen, depth))
    end
    return tree_text_output(value)
end

function tree_array_element(value, index, seen::Vector{Any}, depth::Int)
    assigned = try
        isassigned(value, index)
    catch
        true
    end
    assigned || return Any[index, Dict("mime" => "text/plain", "body" => Base.undef_ref_str)]
    return Any[index, tree_value(value[index], seen, depth + 1)]
end

function tree_data(value::AbstractVector, seen::Vector{Any}, depth::Int)
    push!(seen, value)
    try
        limit = tree_limit(depth)
        elements = collect_tree_elements(eachindex(value), limit) do index
            tree_array_element(value, index, seen, depth)
        end
        prefix = tree_array_prefix(value)
        prefix_short = value isa Vector ? "" : prefix
        return Dict{String,Any}(
            "type" => "Array",
            "prefix" => prefix,
            "prefix_short" => prefix_short,
            "elements" => elements,
        )
    finally
        pop!(seen)
    end
end

function tree_data(value::AbstractSet, seen::Vector{Any}, depth::Int)
    push!(seen, value)
    try
        limit = tree_limit(depth)
        elements = Any[]
        index = 0
        has_more = false
        for item in value
            if index < limit
                index += 1
                push!(elements, Any[index, tree_value(item, seen, depth + 1)])
            else
                has_more = true
                break
            end
        end
        has_more && push!(elements, "more")
        return Dict{String,Any}(
            "type" => "Set",
            "prefix" => string(typeof(value)),
            "prefix_short" => tree_short_type_name(value),
            "elements" => elements,
        )
    finally
        pop!(seen)
    end
end

function tree_data(value::NamedTuple, seen::Vector{Any}, depth::Int)
    limit = tree_limit(depth)
    elements = collect_tree_elements(keys(value), limit) do key
        Any[string(key), tree_value(getfield(value, key), seen, depth + 1)]
    end
    return Dict{String,Any}(
        "type" => "NamedTuple",
        "prefix" => "",
        "prefix_short" => "",
        "elements" => elements,
    )
end

function tree_data(value::Tuple, seen::Vector{Any}, depth::Int)
    limit = tree_limit(depth)
    elements = collect_tree_elements(enumerate(value), limit) do item
        index, entry = item
        Any[index, tree_value(entry, seen, depth + 1)]
    end
    return Dict{String,Any}(
        "type" => "Tuple",
        "prefix" => "",
        "prefix_short" => "",
        "elements" => elements,
    )
end

function tree_data(value::AbstractDict, seen::Vector{Any}, depth::Int)
    push!(seen, value)
    try
        limit = tree_limit(depth)
        elements = collect_tree_elements(value, limit) do entry
            key, item = entry
            Any[tree_value(key, seen, depth + 1), tree_value(item, seen, depth + 1)]
        end
        return Dict{String,Any}(
            "type" => "Dict",
            "prefix" => string(typeof(value)),
            "prefix_short" => tree_short_type_name(value),
            "elements" => elements,
        )
    finally
        pop!(seen)
    end
end

function tree_data(value::Pair, seen::Vector{Any}, depth::Int)
    return Dict{String,Any}(
        "type" => "Pair",
        "key_value" => Any[tree_value(first(value), seen, depth + 1),
            tree_value(last(value), seen, depth + 1)],
    )
end

function tree_data(value, seen::Vector{Any}, depth::Int)
    push!(seen, value)
    try
        t = typeof(value)
        limit = tree_limit(depth)
        elements = collect_tree_elements(1:nfields(value), limit) do index
            field = fieldname(t, index)
            defined = try
                isdefined(value, field)
            catch
                false
            end
            item = defined ?
                tree_value(getfield(value, index), seen, depth + 1) :
                Dict("mime" => "text/plain", "body" => Base.undef_ref_str)
            return Any[string(field), item]
        end
        return Dict{String,Any}(
            "type" => "Struct",
            "prefix" => string(t),
            "prefix_short" => tree_short_type_name(value),
            "elements" => elements,
        )
    finally
        pop!(seen)
    end
end

tree_output(value) = Dict(
    "mime" => TREE_MIME,
    "body" => tree_data(value, Any[], 0),
)

function render_mime(value, mime::MIME; max_bytes::Int=MAX_OUTPUT_BYTES)
    name = string(mime)
    is_image = mime isa Union{MIME"image/svg+xml", MIME"image/png"}
    prefix = "data:$name;base64,"
    limit = is_image ? 3 * div(max_bytes - ncodeunits(prefix), 4) : max_bytes
    bytes, truncated = capture_preview(io -> show(io, mime, value), limit)
    mime isa MIME"text/plain" && return Dict{String,Any}("mime" => name, "body" => preview_text(bytes), "truncated" => truncated)
    truncated && return nothing
    is_image && return Dict{String,Any}("mime" => name, "body" => prefix * Base64.base64encode(bytes))

    text = preview_text(bytes)
    if mime isa MIME"text/markdown"
        markdown = Markdown.parse(text)
        markup = @htl("<div class='markdown'>$(markdown)</div>")
        bytes, truncated = capture_preview(io -> show(io, MIME"text/html"(), markup), max_bytes)
        truncated && return nothing
        text = preview_text(bytes)
        return Dict{String,Any}("mime" => "text/html", "body" => text, "markdown" => true)
    end
    return Dict{String,Any}("mime" => "text/html", "body" => text)
end

function render_cell_output(value::CellDocstring; table_rows::Union{Nothing,Int}=nothing,
    mode::Symbol=:preview,
)
    return doc_binding_output(value)
end

function method_signature(method::Method)
    return try
        sprint(io -> show(IOContext(io, :print_method_signature_only => true),
            MIME"text/plain"(), method))
    catch err
        err isa InterruptException && rethrow()
        string(method.name)
    end
end

function function_output(value::Function)
    summary = try
        sprint(show, MIME"text/plain"(), value)
    catch err
        err isa InterruptException && rethrow()
        string(value)
    end
    signatures = sort!(String[method_signature(method) for method in methods(value)])
    shown = signatures[1:min(length(signatures), MAX_FUNCTION_METHODS)]
    markup = "<div class=\"sb-function-output\"><div class=\"sb-function-summary\">" *
        html_text(summary) * "</div>"
    if !isempty(shown)
        markup *= "<ul class=\"sb-function-methods\">" *
            join(("<li><code>" * html_text(signature) * "</code></li>" for signature in shown)) *
            "</ul>"
    end
    hidden = length(signatures) - length(shown)
    hidden > 0 && (markup *= "<p class=\"sb-output-note\">$(hidden) more method" *
        (hidden == 1 ? "" : "s") * " omitted.</p>")
    markup *= "</div>"
    return Dict("mime" => "text/html", "body" => markup, "function_output" => true)
end

const REPORT_OUTPUT_MIMES = (MIME"image/svg+xml"(), MIME"image/png"(),
    MIME"text/html"(), MIME"text/markdown"())

function report_output_too_large(mime::MIME, max_bytes::Int)
    return Dict(
        "mime" => "text/plain",
        "body" => "Report output is too large. The $(string(mime)) representation exceeds the $(max_bytes)-byte report limit.",
        "report_error" => true,
    )
end

function render_report_cell_output(value; table_rows::Int=REPORT_TABLE_ROWS)
    value === nothing && return nothing
    return Base.invokelatest() do
        oversized = nothing
        for mime in REPORT_OUTPUT_MIMES
            try
                showable(mime, value) || continue
                output = render_mime(value, mime; max_bytes=MAX_REPORT_OUTPUT_BYTES)
                if output === nothing
                    oversized === nothing && (oversized = mime)
                    continue
                end
                if value isa Markdown.MD && mime isa MIME"text/html"
                    output["markdown"] = true
                end
                return output
            catch err
                err isa InterruptException && rethrow()
            end
        end
        oversized === nothing || return report_output_too_large(oversized, MAX_REPORT_OUTPUT_BYTES)
        if Tables.istable(value)
            return table_output(value, 0; max_rows=table_rows, report=true)
        end
        mime = MIME"text/plain"()
        try
            showable(mime, value) || return nothing
            output = render_mime(value, mime; max_bytes=MAX_REPORT_OUTPUT_BYTES)
            return output !== nothing && !get(output, "truncated", false) ?
                   output : report_output_too_large(mime, MAX_REPORT_OUTPUT_BYTES)
        catch err
            err isa InterruptException && rethrow()
            return render_show_failure(err; max_bytes=MAX_REPORT_OUTPUT_BYTES)
        end
    end
end

function render_cell_output(value; table_rows::Union{Nothing,Int}=nothing,
    mode::Symbol=:preview,
)
    mode in (:preview, :report) || throw(ArgumentError(
        "Output mode must be :preview or :report, got $(repr(mode)).",
    ))
    rows = table_rows === nothing ?
           (mode === :report ? REPORT_TABLE_ROWS : TABLE_PAGE_ROWS) : table_rows
    mode === :report && return render_report_cell_output(value; table_rows=rows)
    value === nothing && return nothing
    return Base.invokelatest() do
        try
            Tables.istable(value) && return table_output(value, 0; max_rows=rows)
        catch err
            err isa InterruptException && rethrow()
        end

        rich_truncated = false
        for mime in OUTPUT_MIMES
            try
                if mime isa MIME"text/plain" && !rich_truncated && tree_eligible(value)
                    tree = try
                        tree_output(value)
                    catch err
                        err isa InterruptException && rethrow()
                        nothing
                    end
                    tree === nothing || return tree
                end
                showable(mime, value) || continue
                output = render_mime(value, mime)
                if output === nothing
                    rich_truncated = true
                    continue
                end
                if rich_truncated && mime isa MIME"text/plain"
                    output["truncated"] = true
                end
                return output
            catch err
                err isa InterruptException && rethrow()
                mime isa MIME"text/plain" && return render_show_failure(err)
            end
        end
        return nothing
    end
end

function render_show_failure(err; max_bytes::Int=MAX_OUTPUT_BYTES)
    bytes, truncated = try
        capture_preview(max_bytes) do io
            print(io, "Error showing value: ")
            showerror(io, err)
        end
    catch display_err
        display_err isa InterruptException && rethrow()
        return Dict("mime" => "text/plain", "body" => "Error showing value ($(nameof(typeof(err)))).")
    end
    return Dict("mime" => "text/plain", "body" => preview_text(bytes), "truncated" => truncated)
end
