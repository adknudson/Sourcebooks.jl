"""
    CellFormatError

A cell cannot be formatted because its source has a syntax error. `diagnostics`
holds the editor diagnostics for the cell, and `message` describes the refusal.
"""
struct CellFormatError <: Exception
    diagnostics::Vector{Dict{String,Any}}
    message::String
end

Base.showerror(io::IO, err::CellFormatError) = print(io, err.message)

function normalized_syntax_tree(value)
    if value isa LineNumberNode
        return nothing
    elseif value isa Expr
        args = Any[]
        for arg in value.args
            normalized = normalized_syntax_tree(arg)
            normalized === nothing && continue
            push!(args, normalized)
        end
        return Expr(value.head, args...)
    end
    return value
end

"""
    same_code_semantics(old_code, new_code)

Report whether two cell sources differ only in formatting, layout, or
comments. The check compares syntax trees without line information, then
checks whether Runic produces the same canonical text for both sources.
"""
function same_code_semantics(old_code::AbstractString, new_code::AbstractString)
    old_code == new_code && return true
    old_expr = try
        Meta.parseall(old_code)
    catch
        return false
    end
    new_expr = try
        Meta.parseall(new_code)
    catch
        return false
    end
    find_parse_error(old_expr) === nothing || return false
    find_parse_error(new_expr) === nothing || return false
    normalized_syntax_tree(old_expr) == normalized_syntax_tree(new_expr) && return true
    old_formatted = try
        Runic.format_string(String(old_code))
    catch err
        err isa InterruptException && rethrow()
        return false
    end
    new_formatted = try
        Runic.format_string(String(new_code))
    catch err
        err isa InterruptException && rethrow()
        return false
    end
    return old_formatted == new_formatted
end

"""
    format_cell_code(code)

Format one cell source with `Runic`. Throw `CellFormatError` with the parser
diagnostics when the cell does not parse.
"""
function format_cell_code(code::AbstractString)
    source = String(code)
    diagnostics = syntax_diagnostics(source)
    errors = Dict{String,Any}[diagnostic for diagnostic in diagnostics
        if diagnostic["severity"] == "error"]
    if !isempty(errors)
        message = "The cell has a syntax error and cannot be formatted: $(errors[1]["message"])"
        throw(CellFormatError(errors, message))
    end
    try
        return Runic.format_string(source)
    catch err
        err isa InterruptException && rethrow()
        throw(ArgumentError("Could not format the cell: $(sprint(showerror, err))"))
    end
end

function try_format_code(code::AbstractString)
    try
        return format_cell_code(code)
    catch err
        err isa CellFormatError && return nothing
        rethrow()
    end
end

"""
    format_cell!(s, id; code=nothing)

Format one cell and replace its source through `update_cell!`. `code` lets the
editor send its current draft; without it, the saved cell source is formatted.
The result is `(code=formatted, changed=saved_source_changed)`.
"""
function format_cell!(s::Session, id::UUID; code::Union{Nothing,AbstractString}=nothing)
    cell = ensure_cell_enabled(s, id)
    source = code === nothing ? cell.code : String(code)
    formatted = format_cell_code(source)
    changed = formatted != cell.code
    changed && update_cell!(s, id; code=formatted)
    return (code=formatted, changed=changed)
end
