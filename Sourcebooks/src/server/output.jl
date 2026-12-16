const MAX_OUTPUT_BYTES = 8_000
const TABLE_MIME = "application/vnd.sourcebooks.table"
const TABLE_PAGE_ROWS = 10
const TABLE_PREVIEW_COLUMNS = 8
const TABLE_FIELD_BYTES = 80
const OUTPUT_MIMES = (MIME"text/html"(), MIME"image/svg+xml"(), MIME"image/png"(),
    MIME"text/markdown"(), MIME"text/plain"())

struct OutputLimitReached <: Exception end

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

function table_output(value, page::Int; max_rows::Int=TABLE_PAGE_ROWS)
    rows = Tables.rows(value)
    schema = Tables.schema(rows)
    names = isnothing(schema) ? nothing : schema.names
    data = Vector{String}[]
    has_more = false
    for row in Iterators.drop(rows, page * TABLE_PAGE_ROWS)
        if length(data) == max_rows
            has_more = true
            break
        end
        isnothing(names) && (names = Tables.columnnames(row))
        column_count = min(length(names), TABLE_PREVIEW_COLUMNS)
        push!(data, [compact_value_preview(Tables.getcolumn(row, col), TABLE_FIELD_BYTES) for col in 1:column_count])
    end
    names = something(names, ())
    columns = [compact_value_preview(string(names[col]), TABLE_FIELD_BYTES)
        for col in 1:min(length(names), TABLE_PREVIEW_COLUMNS)]
    return Dict("mime" => TABLE_MIME, "body" => Dict(
        "columns" => columns,
        "columns_truncated" => length(names) > TABLE_PREVIEW_COLUMNS,
        "rows" => data,
        "page" => page,
        "has_more" => has_more,
    ))
end

function render_mime(value, mime::MIME)
    name = string(mime)
    is_image = mime isa Union{MIME"image/svg+xml", MIME"image/png"}
    prefix = "data:$name;base64,"
    limit = is_image ? 3 * div(MAX_OUTPUT_BYTES - ncodeunits(prefix), 4) : MAX_OUTPUT_BYTES
    bytes, truncated = capture_preview(io -> show(io, mime, value), limit)
    mime isa MIME"text/plain" && return Dict("mime" => name, "body" => preview_text(bytes), "truncated" => truncated)
    truncated && return nothing
    is_image && return Dict("mime" => name, "body" => prefix * Base64.base64encode(bytes))

    text = preview_text(bytes)
    if mime isa MIME"text/markdown"
        markdown = Markdown.parse(text)
        markup = @htl("<div class='markdown'>$(markdown)</div>")
        bytes, truncated = capture_preview(io -> show(io, MIME"text/html"(), markup), MAX_OUTPUT_BYTES)
        truncated && return nothing
        text = preview_text(bytes)
    end
    return Dict("mime" => "text/html", "body" => text)
end

function render_cell_output(value; table_rows::Int=TABLE_PAGE_ROWS)
    value === nothing && return nothing
    return Base.invokelatest() do
        try
            Tables.istable(value) && return table_output(value, 0; max_rows=table_rows)
        catch err
            err isa InterruptException && rethrow()
        end

        rich_truncated = false
        for mime in OUTPUT_MIMES
            try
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

function render_show_failure(err)
    bytes, truncated = try
        capture_preview(MAX_OUTPUT_BYTES) do io
            print(io, "Error showing value: ")
            showerror(io, err)
        end
    catch display_err
        display_err isa InterruptException && rethrow()
        return Dict("mime" => "text/plain", "body" => "Error showing value ($(nameof(typeof(err)))).")
    end
    return Dict("mime" => "text/plain", "body" => preview_text(bytes), "truncated" => truncated)
end
