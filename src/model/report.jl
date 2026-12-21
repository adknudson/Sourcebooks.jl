const REPORT_LABEL_PREFIXES = ("fig", "tbl", "sec", "eq")
const REPORT_LABEL_RE = r"^(fig|tbl|sec|eq)-[A-Za-z0-9][A-Za-z0-9-]*$"
const REPORT_REFERENCE_RE = r"@(fig|tbl|sec|eq)-([A-Za-z0-9][A-Za-z0-9-]*)"

mutable struct ReportAssembly
    labels::Dict{String,Dict{String,Any}}
    duplicate_labels::Set{String}
    errors::Vector{Dict{String,Any}}
    toc::Vector{Dict{String,Any}}
    section_counters::Vector{Int}
    figure_count::Int
    table_count::Int
    equation_count::Int
    used_anchors::Set{String}
    reported_references::Set{Tuple{String,String}}
end

function ReportAssembly()
    return ReportAssembly(
        Dict{String,Dict{String,Any}}(),
        Set{String}(),
        Dict{String,Any}[],
        Dict{String,Any}[],
        zeros(Int, 6),
        0,
        0,
        0,
        Set{String}(),
        Set{Tuple{String,String}}(),
    )
end

function add_report_error!(report::ReportAssembly, kind::AbstractString,
    message::AbstractString; cell_id=nothing, sheet=nothing,
)
    entry = Dict{String,Any}("type" => String(kind), "message" => String(message))
    cell_id === nothing || (entry["cell_id"] = string(cell_id))
    sheet === nothing || (entry["sheet"] = String(sheet))
    push!(report.errors, entry)
    return entry
end

function report_label_prefix(label::AbstractString)
    matched = match(REPORT_LABEL_RE, label)
    return matched === nothing ? nothing : String(matched.captures[1])
end

function register_report_label!(report::ReportAssembly, label::AbstractString,
    info::Dict{String,Any}; cell_id=nothing, sheet=nothing,
)
    if haskey(report.labels, label) || label in report.duplicate_labels
        push!(report.duplicate_labels, label)
        add_report_error!(report, "duplicate_label",
            "Duplicate report label $(repr(label))."; cell_id=cell_id, sheet=sheet)
        return false
    end
    report.labels[label] = info
    return true
end

function unique_report_anchor!(report::ReportAssembly, base::AbstractString)
    candidate = String(base)
    suffix = 2
    while candidate in report.used_anchors
        candidate = "$(base)-$(suffix)"
        suffix += 1
    end
    push!(report.used_anchors, candidate)
    return candidate
end

function sort_report_sheets(sheets::Vector{SheetFile})
    indexed = collect(enumerate(sheets))
    sort!(indexed; by = item -> begin
        index, sheet = item
        if haskey(sheet.metadata, "report_order")
            return (0, Int(sheet.metadata["report_order"]), index)
        end
        return (1, 0, index)
    end)
    return SheetFile[sheet for (_, sheet) in indexed]
end

function report_metadata_text(metadata::AbstractDict, key::AbstractString)
    value = get(metadata, key, nothing)
    value isa AbstractString && !isempty(value) ? String(value) : nothing
end

function report_cell_text(report::ReportAssembly, metadata::AbstractDict,
    key::AbstractString, cell_id::UUID, sheet::AbstractString;
    allow_empty::Bool=false,
)
    raw = get(metadata, key, nothing)
    raw === nothing && return nothing
    raw isa AbstractString || begin
        add_report_error!(report, "invalid_metadata",
            "Cell metadata $(key) must be text."; cell_id=cell_id, sheet=sheet)
        return nothing
    end
    text = String(raw)
    if isempty(text)
        allow_empty && return ""
        return nothing
    end
    return text
end

function report_output_kind(output)
    output isa AbstractDict || return :none
    mime = get(output, "mime", nothing)
    mime isa AbstractString || return :none
    get(output, "markdown", false) && return :markdown
    mime in ("image/svg+xml", "image/png") && return :figure
    mime == TABLE_MIME && return :table
    if mime == "text/html"
        body = get(output, "body", "")
        body isa AbstractString && occursin(r"<table\b"i, body) && return :table
        return :figure
    end
    return :other
end

function report_label_requirement(prefix::AbstractString)
    prefix == "fig" && return "an image or HTML figure output"
    prefix == "tbl" && return "a table output"
    prefix == "sec" && return "a Markdown heading"
    return "a Markdown display equation"
end

function report_label_mismatch!(report::ReportAssembly, label::AbstractString,
    prefix::AbstractString, cell_id::UUID, sheet::AbstractString,
)
    add_report_error!(report, "label_type_mismatch",
        "Label $(repr(label)) requires $(report_label_requirement(prefix)).";
        cell_id=cell_id, sheet=sheet)
    return
end

function plain_report_html_text(html::AbstractString)
    text = replace(html, r"<[^>]*>" => "")
    text = replace(text, "&amp;" => "&", "&lt;" => "<", "&gt;" => ">",
        "&quot;" => "\"", "&#39;" => "'")
    return strip(replace(text, r"\s+" => " "))
end

function next_report_section_number!(report::ReportAssembly, level::Int)
    report.section_counters[level] += 1
    for deeper in (level + 1):length(report.section_counters)
        report.section_counters[deeper] = 0
    end
    first_nonzero = findfirst(>(0), @view report.section_counters[1:level])
    first_nonzero === nothing && return "0"
    return join(report.section_counters[first_nonzero:level], ".")
end

function annotate_report_markdown!(html::AbstractString, report::ReportAssembly,
    label::Union{Nothing,AbstractString}, cell_id::UUID, sheet::AbstractString,
)
    section_label = label !== nothing && startswith(label, "sec-") ? label : nothing
    equation_label = label !== nothing && startswith(label, "eq-") ? label : nothing
    section_used = false
    equation_used = false

    heading_pattern = r"<h([1-6])>(.*?)</h\1>"s
    html = replace(html, heading_pattern => encoded -> begin
        matched = match(heading_pattern, encoded)
        matched === nothing && return encoded
        level = parse(Int, matched.captures[1])
        inner = matched.captures[2]
        number = next_report_section_number!(report, level)
        anchor = nothing
        if section_label !== nothing && !section_used
            section_used = true
            info = Dict{String,Any}(
                "type" => "sec",
                "number" => number,
                "display" => "Section $(number)",
                "anchor" => section_label,
            )
            if register_report_label!(report, section_label, info;
                cell_id=cell_id, sheet=sheet)
                anchor = section_label
                push!(report.used_anchors, anchor)
            end
        end
        if anchor === nothing
            anchor = unique_report_anchor!(report,
                "sb-section-" * replace(number, "." => "-"))
        end
        title = plain_report_html_text(inner)
        push!(report.toc, Dict{String,Any}(
            "level" => level,
            "number" => number,
            "title" => title,
            "anchor" => anchor,
        ))
        return "<h$(level) id=\"$(anchor)\"><span class=\"section-number\">$(number)</span> $(inner)</h$(level)>"
    end)

    equation_pattern = r"<p class=\"tex\">(\$\$.*?\$\$)</p>"s
    html = replace(html, equation_pattern => encoded -> begin
        matched = match(equation_pattern, encoded)
        matched === nothing && return encoded
        equation = matched.captures[1]
        report.equation_count += 1
        number = report.equation_count
        anchor = nothing
        if equation_label !== nothing && !equation_used
            equation_used = true
            info = Dict{String,Any}(
                "type" => "eq",
                "number" => number,
                "display" => "($(number))",
                "anchor" => equation_label,
            )
            if register_report_label!(report, equation_label, info;
                cell_id=cell_id, sheet=sheet)
                anchor = equation_label
                push!(report.used_anchors, anchor)
            end
        end
        if anchor === nothing
            anchor = unique_report_anchor!(report, "sb-equation-$(number)")
        end
        return "<div class=\"equation\" id=\"$(anchor)\"><div class=\"equation-body\"><p class=\"tex\">$(equation)</p></div><div class=\"equation-number\">($(number))</div></div>"
    end)

    if section_label !== nothing && !section_used
        add_report_error!(report, "missing_target",
            "Label $(repr(section_label)) requires a Markdown heading.";
            cell_id=cell_id, sheet=sheet)
    end
    if equation_label !== nothing && !equation_used
        add_report_error!(report, "missing_target",
            "Label $(repr(equation_label)) requires a Markdown display equation.";
            cell_id=cell_id, sheet=sheet)
    end
    return html
end

function report_reference_display(report::ReportAssembly, label::AbstractString)
    if label in report.duplicate_labels
        return nothing, "ambiguous_reference",
        "Reference $(repr("@" * label)) is ambiguous because its label is duplicated."
    end
    info = get(report.labels, label, nothing)
    info === nothing && return nothing, "missing_reference",
        "Reference $(repr("@" * label)) has no matching label."
    return info["display"], nothing, nothing
end

function note_report_reference!(report::ReportAssembly, kind::AbstractString,
    message::AbstractString, label::AbstractString, cell_id::AbstractString,
    sheet::AbstractString,
)
    key = (String(cell_id), String(label))
    key in report.reported_references && return
    push!(report.reported_references, key)
    add_report_error!(report, kind, message; cell_id=cell_id, sheet=sheet)
    return
end

function resolve_report_text(text::AbstractString, report::ReportAssembly,
    cell_id::AbstractString, sheet::AbstractString; html::Bool=false,
)
    return replace(text, REPORT_REFERENCE_RE => encoded -> begin
        matched = match(REPORT_REFERENCE_RE, encoded)
        matched === nothing && return encoded
        label = "$(matched.captures[1])-$(matched.captures[2])"
        display, kind, message = report_reference_display(report, label)
        if display !== nothing
            return display
        end
        note_report_reference!(report, kind, message, label, cell_id, sheet)
        return html ? "<span class=\"report-reference-error\">$(encoded)</span>" :
               "[missing reference $(encoded)]"
    end)
end

function resolve_report_references_html(html::AbstractString, report::ReportAssembly,
    cell_id::AbstractString, sheet::AbstractString,
)
    out = IOBuffer()
    skip_depth = 0
    for matched in eachmatch(r"<[^>]*>|[^<]+|<", String(html))
        token = matched.match
        if startswith(token, "<")
            write(out, token)
            tag = match(r"^<\s*(/?)\s*([A-Za-z0-9]+)", token)
            if tag !== nothing
                closing = tag.captures[1] == "/"
                name = lowercase(tag.captures[2])
                if name in ("code", "pre")
                    if closing
                        skip_depth = max(0, skip_depth - 1)
                    elseif !endswith(token, "/>")
                        skip_depth += 1
                    end
                end
            end
        elseif skip_depth == 0
            write(out, resolve_report_text(token, report, cell_id, sheet; html=true))
        else
            write(out, token)
        end
    end
    return String(take!(out))
end

function report_figure_or_table!(report::ReportAssembly,
    cell_payload::Dict{String,Any}, kind::Symbol, label::Union{Nothing,AbstractString},
    caption::Union{Nothing,AbstractString}, alt::Union{Nothing,AbstractString},
    cell_id::UUID, sheet::AbstractString,
)
    should_number = caption !== nothing || label !== nothing
    should_number || return
    if kind === :figure
        report.figure_count += 1
        number = report.figure_count
        display = "Figure $(number)"
        label_type = "fig"
    else
        report.table_count += 1
        number = report.table_count
        display = "Table $(number)"
        label_type = "tbl"
    end
    anchor = nothing
    if label !== nothing
        info = Dict{String,Any}(
            "type" => label_type,
            "number" => number,
            "display" => display,
            "anchor" => label,
        )
        if register_report_label!(report, label, info;
            cell_id=cell_id, sheet=sheet)
            anchor = label
            push!(report.used_anchors, anchor)
        end
    end
    cell_payload["report"] = Dict{String,Any}(
        "kind" => kind === :figure ? "figure" : "table",
        "number" => display,
        "caption" => something(caption, ""),
        "alt" => alt,
        "id" => anchor,
    )
    return
end

"""
    build_report_payload(session, sheets)

Build the print report payload for the selected summary sheets in resolved
print order. Numbering, labels, references, contents, captions, and alt text
are presentation data and never change cell status or values.
"""
function build_report_payload(session::Session, sheets::Vector{SheetFile})
    ordered = sort_report_sheets(sheets)
    report = ReportAssembly()
    front = isempty(ordered) ? Dict{String,Any}() : ordered[1].metadata
    payload = Dict{String,Any}(
        "name" => session.project.name,
        "title" => report_metadata_text(front, "title"),
        "authors" => get(front, "authors", String[]),
        "date" => report_metadata_text(front, "date"),
        "contents" => get(front, "contents", false),
        "errors" => report.errors,
        "toc" => report.toc,
        "sheets" => Any[],
    )
    markdown_cells = Tuple{Dict{String,Any},String,String}[]

    for sheet in ordered
        sheet_payload = Dict{String,Any}("name" => sheet.name, "cells" => Any[])
        for id in sheet.display_order
            cell = get_cell(session, id)
            cell_payload = print_cell_payload(session, id)
            metadata = cell.metadata
            label = report_cell_text(report, metadata, "label", id, sheet.name;
                allow_empty=true)
            if label !== nothing && isempty(label)
                add_report_error!(report, "invalid_label", "Report label cannot be empty.";
                    cell_id=id, sheet=sheet.name)
                label = nothing
            end
            caption = report_cell_text(report, metadata, "caption", id, sheet.name)
            alt = report_cell_text(report, metadata, "alt", id, sheet.name)
            prefix = label === nothing ? nothing : report_label_prefix(label)
            if label !== nothing && prefix === nothing
                add_report_error!(report, "invalid_label",
                    "Label $(repr(label)) must start with fig-, tbl-, sec-, or eq- and use letters, digits, or hyphens.";
                    cell_id=id, sheet=sheet.name)
                label = nothing
            end
            output = cell_payload["output"]
            kind = report_output_kind(output)
            if kind === :markdown
                active_label = label
                if prefix in ("fig", "tbl")
                    report_label_mismatch!(report, label, prefix, id, sheet.name)
                    active_label = nothing
                end
                output["body"] = annotate_report_markdown!(output["body"], report,
                    active_label, id, sheet.name)
                push!(markdown_cells, (cell_payload, string(id), sheet.name))
            elseif kind === :figure || kind === :table
                matching_label = label
                if prefix !== nothing && prefix != (kind === :figure ? "fig" : "tbl")
                    report_label_mismatch!(report, label, prefix, id, sheet.name)
                    matching_label = nothing
                end
                report_figure_or_table!(report, cell_payload, kind, matching_label,
                    caption, alt, id, sheet.name)
            elseif prefix !== nothing
                report_label_mismatch!(report, label, prefix, id, sheet.name)
            end
            push!(sheet_payload["cells"], cell_payload)
        end
        push!(payload["sheets"], sheet_payload)
    end

    for (cell_payload, cell_id, sheet_name) in markdown_cells
        output = cell_payload["output"]
        output["body"] = resolve_report_references_html(output["body"], report,
            cell_id, sheet_name)
    end
    for sheet_payload in payload["sheets"]
        for cell_payload in sheet_payload["cells"]
            cell_report = get(cell_payload, "report", nothing)
            cell_report isa AbstractDict || continue
            cell_report["caption"] = resolve_report_text(cell_report["caption"], report,
                cell_payload["id"], sheet_payload["name"]; html=false)
        end
    end
    return payload
end