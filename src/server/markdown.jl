const MAX_MARKDOWN_PREVIEW_BYTES = 2 * 1_048_576

const MARKDOWN_LINE_STATE = :sourcebooks_markdown_line_state

mutable struct MarkdownSourceMap
    spans::IdDict{Any,Tuple{Int,Int}}
    row_lines::IdDict{Any,Vector{Int}}
end

MarkdownSourceMap() = MarkdownSourceMap(
    IdDict{Any,Tuple{Int,Int}}(),
    IdDict{Any,Vector{Int}}(),
)

struct MarkdownSourceState
    map::MarkdownSourceMap
    starts::Vector{Int}
    base_line::Int
    source::String
end

function markdown_line_starts(source::String)
    starts = Int[0]
    for (index, byte) in enumerate(codeunits(source))
        byte == 0x0a && push!(starts, index)
    end
    return starts
end

function markdown_line_at(state::MarkdownSourceState, byte_position::Integer)
    return state.base_line + searchsortedlast(state.starts, byte_position) - 1
end

function markdown_line_span(state::MarkdownSourceState, start_position::Integer,
    end_position::Integer)
    start_line = markdown_line_at(state, start_position)
    bytes = codeunits(state.source)
    limit = clamp(end_position, start_position, length(bytes))
    while limit > start_position && bytes[limit] in (0x0a, 0x0d, 0x20, 0x09)
        limit -= 1
    end
    end_line = limit <= start_position ? start_line :
               max(start_line, markdown_line_at(state, limit - 1))
    return (start_line, end_line)
end

function parse_markdown_blocks(source::String, base_line::Int, map::MarkdownSourceMap)
    markdown = Markdown.MD()
    markdown.meta[:config] = MARKDOWN_LINE_CONFIG
    state = MarkdownSourceState(
        map,
        markdown_line_starts(source),
        base_line,
        source,
    )
    markdown.meta[MARKDOWN_LINE_STATE] = state
    stream = IOBuffer(source)
    parsers = [MARKDOWN_LINE_CONFIG.breaking; MARKDOWN_LINE_CONFIG.regular]
    while true
        Markdown.skipblank(stream)
        eof(stream) && break
        parsed = false
        for parser in parsers
            if parser(stream, markdown)
                parsed = true
                break
            end
        end
        parsed || break
    end
    return markdown.content
end

function push_line_item!(list::Markdown.List, buffer::IOBuffer, start_line::Int,
    map::MarkdownSourceMap)
    text = Markdown.takestring!(buffer)
    content = parse_markdown_blocks(text, start_line, map)
    push!(list.items, content)
    bytes = codeunits(text)
    limit = length(bytes)
    while limit > 0 && bytes[limit] in (0x0a, 0x0d, 0x20, 0x09)
        limit -= 1
    end
    lines = count(==(0x0a), @view bytes[1:limit])
    map.spans[content] = (start_line, start_line + lines)
    return map
end

function line_aware_list(stream::IO, block::Markdown.MD)
    state = get(block.meta, MARKDOWN_LINE_STATE, nothing)
    state === nothing && return Markdown.list(stream, block)
    return Markdown.withstream(stream) do
        bullet = Markdown.startswith(stream, Markdown.NUM_OR_BULLETS; eat=false)
        indent = isempty(bullet) ? (return false) : length(bullet)
        initial, regex =
            if occursin(Markdown.BULLETS, bullet)
                -1, Markdown.BULLETS
            elseif occursin(r"^ {0,3}\d+(\.|\))( |$)", bullet)
                pattern = occursin(".", bullet) ? r"^ {0,3}(\d+)\.( |$)" :
                          r"^ {0,3}(\d+)\)( |$)"
                Base.parse(Int, (match(pattern, bullet)::AbstractMatch).captures[1]), pattern
            else
                return false
            end
        list = Markdown.List(initial)
        buffer = IOBuffer()
        newline = false
        count = 0
        item_line = markdown_line_at(state, position(stream))
        while !eof(stream)
            if Markdown.startswith(stream, "\n")
                if newline
                    push_line_item!(list, buffer, item_line, state.map)
                    break
                else
                    newline = true
                    println(buffer)
                end
            else
                if Markdown.startswith(stream, " "^indent)
                    newline && (list.loose = true)
                    print(buffer, readline(stream, keep=true))
                else
                    item_position = position(stream)
                    matched = Markdown.startswith(stream, regex)
                    if isempty(matched)
                        push_line_item!(list, buffer, item_line, state.map)
                        break
                    else
                        next_item_line = markdown_line_at(state, item_position)
                        newline && (list.loose = true)
                        count += 1
                        if count > 1
                            push_line_item!(list, buffer, item_line, state.map)
                        end
                        item_line = next_item_line
                        print(buffer, readline(stream, keep=true))
                    end
                end
                newline = false
            end
        end
        count == length(list.items) ||
            push_line_item!(list, buffer, item_line, state.map)
        push!(block, list)
        return true
    end
end

function line_aware_blockquote(stream::IO, block::Markdown.MD)
    state = get(block.meta, MARKDOWN_LINE_STATE, nothing)
    state === nothing && return Markdown.blockquote(stream, block)
    start_line = markdown_line_at(state, position(stream))
    return Markdown.withstream(stream) do
        buffer = IOBuffer()
        empty = true
        while Markdown.eatindent(stream) && Markdown.startswith(stream, '>')
            Markdown.startswith(stream, " ")
            write(buffer, readline(stream, keep=true))
            empty = false
        end
        empty && return false
        text = Markdown.takestring!(buffer)
        content = parse_markdown_blocks(text, start_line, state.map)
        push!(block, Markdown.BlockQuote(content))
        return true
    end
end

function line_aware_admonition(stream::IO, block::Markdown.MD)
    state = get(block.meta, MARKDOWN_LINE_STATE, nothing)
    state === nothing && return Markdown.admonition(stream, block)
    start_line = markdown_line_at(state, position(stream))
    return Markdown.withstream(stream) do
        Markdown.startswith(stream, "!!! ") || return false
        category, title =
            let untitled = r"^([a-z]+)$",
                titled = r"^([a-z]+) \"(.*)\"$",
                line = strip(readline(stream))
                if occursin(untitled, line)
                    m = match(untitled, line)::AbstractMatch
                    m.captures[1], uppercasefirst(m.captures[1])
                elseif occursin(titled, line)
                    m = match(titled, line)::AbstractMatch
                    m.captures[1], m.captures[2]
                else
                    return false
                end
            end
        buffer = IOBuffer()
        while !eof(stream)
            if Markdown.startswith(stream, "    ") || Markdown.startswith(stream, "\t")
                write(buffer, readline(stream, keep=true))
            elseif Markdown.blankline(stream)
                write(buffer, '\n')
            else
                break
            end
        end
        text = Markdown.takestring!(buffer)
        content = parse_markdown_blocks(text, start_line + 1, state.map)
        push!(block, Markdown.Admonition(category, title, content))
        return true
    end
end

function line_aware_footnote(stream::IO, block::Markdown.MD)
    state = get(block.meta, MARKDOWN_LINE_STATE, nothing)
    state === nothing && return Markdown.footnote(stream, block)
    start_line = markdown_line_at(state, position(stream))
    return Markdown.withstream(stream) do
        regex = r"^\[\^(\w+)\]:"
        matched = Markdown.startswith(stream, regex)
        isempty(matched) && return false
        ref = (match(regex, matched)::AbstractMatch).captures[1]
        buffer = IOBuffer()
        write(buffer, readline(stream, keep=true))
        while !eof(stream)
            if Markdown.startswith(stream, "    ") || Markdown.startswith(stream, "\t")
                write(buffer, readline(stream, keep=true))
            elseif Markdown.blankline(stream)
                write(buffer, '\n')
            else
                break
            end
        end
        text = Markdown.takestring!(buffer)
        content = parse_markdown_blocks(text, start_line, state.map)
        push!(block, Markdown.Footnote(ref, content))
        return true
    end
end

function line_aware_table(stream::IO, block::Markdown.MD)
    state = get(block.meta, MARKDOWN_LINE_STATE, nothing)
    state === nothing && return Markdown.github_table(stream, block)
    return Markdown.withstream(stream) do
        Markdown.skipblank(stream)
        rows = []
        row_lines = Int[]
        cols = 0
        align = nothing
        while true
            row_position = position(stream)
            row = Markdown.parserow(stream)
            row === nothing && break
            row_line = markdown_line_at(state, row_position)
            if length(rows) == 0
                cols = length(row)
            end
            if align === nothing && length(rows) == 1
                align = Markdown.parsealign(row)
                (align === nothing || length(align) != cols) && return false
            else
                push!(rows, map(x -> Markdown.parseinline(x, block), Markdown.rowlength!(row, cols)))
                push!(row_lines, row_line)
            end
        end
        length(rows) <= 1 && return false
        table = Markdown.Table(rows, align)
        state.map.row_lines[table] = row_lines
        push!(block, table)
        return true
    end
end

function wrap_markdown_parser(parser)
    return function (stream::IO, markdown::Markdown.MD)
        state = get(markdown.meta, MARKDOWN_LINE_STATE, nothing)
        state === nothing && return parser(stream, markdown)
        start_position = position(stream)
        before = length(markdown.content)
        result = parser(stream, markdown)
        result || return result
        end_position = position(stream)
        span = markdown_line_span(state, start_position, end_position)
        added = markdown.content[(before + 1):end]
        for (index, node) in enumerate(added)
            haskey(state.map.spans, node) && continue
            node_span = span
            for later in added[(index + 1):end]
                later_span = get(state.map.spans, later, nothing)
                later_span === nothing && continue
                later_start = later_span[1]
                if later_start > span[1]
                    node_span = (span[1], min(span[2], later_start - 1))
                    break
                end
            end
            state.map.spans[node] = node_span
        end
        return result
    end
end

function build_markdown_line_config()
    base = Markdown.julia
    replacements = IdDict{Any,Any}(
        Markdown.list => line_aware_list,
        Markdown.blockquote => line_aware_blockquote,
        Markdown.admonition => line_aware_admonition,
        Markdown.footnote => line_aware_footnote,
        Markdown.github_table => line_aware_table,
    )
    replace_parser(parser) = wrap_markdown_parser(get(replacements, parser, parser))
    breaking = map(replace_parser, base.breaking)
    regular = map(replace_parser, base.regular)
    return Markdown.Config(breaking, regular, base.inner)
end

const MARKDOWN_LINE_CONFIG = build_markdown_line_config()

function markdown_line_attrs(map::MarkdownSourceMap, node; include_end::Bool=true)
    attrs = Pair{Symbol,String}[]
    span = get(map.spans, node, nothing)
    span === nothing && return attrs
    start_line, end_line = span
    push!(attrs, Symbol("data-line") => string(start_line))
    if include_end && end_line > start_line
        push!(attrs, Symbol("data-line-end") => string(end_line))
    end
    return attrs
end

function render_markdown_inline(io::IO, content)
    Markdown.htmlinline(io, content)
end

function render_markdown_blocks(io::IO, content, map::MarkdownSourceMap)
    for node in content
        render_markdown_block(io, node, map)
        println(io)
    end
end

function render_markdown_block(io::IO, header::Markdown.Header{level},
    map::MarkdownSourceMap) where {level}
    attrs = markdown_line_attrs(map, header)
    Markdown.withtag(io, "h$level", attrs...) do
        render_markdown_inline(io, header.text)
    end
end

function render_markdown_block(io::IO, code_block::Markdown.Code,
    map::MarkdownSourceMap)
    code = code_block
    if code.language == "styled"
        code = Markdown.Code("", String(Markdown.styled(code_block.code)))
    end
    attrs = markdown_line_attrs(map, code_block)
    Markdown.withtag(io, :pre, attrs...) do
        language_attrs = isempty(code.language) ? Pair{Symbol,String}[] :
                         Pair{Symbol,String}[:class => "language-$(code.language)"]
        Markdown.withtag(io, :code, language_attrs...) do
            Markdown.htmlesc(io, code.code)
        end
    end
end

function render_markdown_block(io::IO, paragraph::Markdown.Paragraph,
    map::MarkdownSourceMap)
    attrs = markdown_line_attrs(map, paragraph)
    Markdown.withtag(io, :p, attrs...) do
        render_markdown_inline(io, paragraph.content)
    end
end

function render_markdown_block(io::IO, blockquote_node::Markdown.BlockQuote,
    map::MarkdownSourceMap)
    attrs = markdown_line_attrs(map, blockquote_node; include_end=false)
    Markdown.withtag(io, :blockquote, attrs...) do
        println(io)
        render_markdown_blocks(io, blockquote_node.content, map)
    end
end

function render_markdown_block(io::IO, footnote::Markdown.Footnote,
    map::MarkdownSourceMap)
    attrs = markdown_line_attrs(map, footnote; include_end=false)
    Markdown.withtag(io, :div, :class => "footnote", :id => "footnote-$(footnote.id)",
        attrs...) do
        Markdown.withtag(io, :p, :class => "footnote-title") do
            print(io, footnote.id)
        end
        render_markdown_blocks(io, footnote.text, map)
    end
end

function render_markdown_block(io::IO, admonition::Markdown.Admonition,
    map::MarkdownSourceMap)
    attrs = markdown_line_attrs(map, admonition; include_end=false)
    Markdown.withtag(io, :div, :class => "admonition $(admonition.category)",
        attrs...) do
        Markdown.withtag(io, :p, :class => "admonition-title") do
            print(io, admonition.title)
        end
        render_markdown_blocks(io, admonition.content, map)
    end
end

function render_markdown_block(io::IO, list::Markdown.List,
    map::MarkdownSourceMap)
    attrs = markdown_line_attrs(map, list; include_end=false)
    if Markdown.isordered(list) && list.ordered > 1
        push!(attrs, :start => string(list.ordered))
    end
    Markdown.withtag(io, Markdown.isordered(list) ? :ol : :ul, attrs...) do
        for item in list.items
            println(io)
            item_attrs = markdown_line_attrs(map, item; include_end=false)
            Markdown.withtag(io, :li, item_attrs...) do
                render_markdown_blocks(io, item, map)
            end
        end
        println(io)
    end
end

function render_markdown_block(io::IO, rule::Markdown.HorizontalRule,
    map::MarkdownSourceMap)
    attrs = markdown_line_attrs(map, rule)
    Markdown.tag(io, :hr, attrs...)
end

function render_markdown_block(io::IO, table::Markdown.Table,
    map::MarkdownSourceMap)
    attrs = markdown_line_attrs(map, table)
    row_lines = get(map.row_lines, table, Int[])
    Markdown.withtag(io, :table, attrs...) do
        for (row_index, row) in enumerate(table.rows)
            row_attrs = row_index <= length(row_lines) ?
                        Pair{Symbol,String}[Symbol("data-line") => string(row_lines[row_index])] :
                        Pair{Symbol,String}[]
            Markdown.withtag(io, :tr, row_attrs...) do
                for (column_index, cell) in enumerate(row)
                    alignment = table.align[column_index]
                    alignment = alignment === :l ? "left" :
                                alignment === :r ? "right" : "center"
                    Markdown.withtag(io, row_index == 1 ? :th : :td,
                        :align => alignment) do
                        render_markdown_inline(io, cell)
                    end
                end
            end
        end
    end
end

function render_markdown_block(io::IO, formula::Markdown.LaTeX,
    map::MarkdownSourceMap)
    attrs = markdown_line_attrs(map, formula)
    Markdown.withtag(io, :p, :class => "tex", attrs...) do
        print(io, '$', '$')
        Markdown.htmlesc(io, formula.formula)
        print(io, '$', '$')
    end
end

render_markdown_block(io::IO, node, map::MarkdownSourceMap) =
    Markdown.html(io, node)

"""
    markdown_preview_html(text)

Render one Markdown document to HTML for the file preview. Block elements carry
`data-line` source metadata for scroll synchronization. The browser sanitizes
the result before inserting it into the page.
"""
function markdown_preview_html(text::AbstractString)
    source = String(text)
    map = MarkdownSourceMap()
    content = parse_markdown_blocks(source, 1, map)
    html = sprint() do io
        Markdown.withtag(io, :div, :class => "markdown") do
            render_markdown_blocks(io, content, map)
        end
    end
    ncodeunits(html) <= MAX_MARKDOWN_PREVIEW_BYTES || throw(ArgumentError(
        "The rendered Markdown is larger than $(MAX_MARKDOWN_PREVIEW_BYTES) bytes.",
    ))
    return html
end
