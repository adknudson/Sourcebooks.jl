const MAX_VISUAL_EDIT_ITEMS = 10_000

# Built-in editor descriptors cover the literal forms the server writer knows
# how to reproduce.
SourcebooksVisualEditorInterface.visual_editor(::Type{Bool}) = ScalarEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{T}) where {T<:Number} = ScalarEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{String}) = ScalarEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{Symbol}) = ScalarEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{Char}) = ScalarEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{Nothing}) = ScalarEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{Missing}) = ScalarEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{<:Vector}) = VectorEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{<:Dict}) = DictEditor()

visual_editor_kind(editor::VisualEditor) = editor.kind
visual_editor_kind(editor::VisualEditorKind) = editor

function visual_editor_kind_name(::ScalarEditor)
    return "scalar"
end
function visual_editor_kind_name(::VectorEditor)
    return "vector"
end
function visual_editor_kind_name(::DictEditor)
    return "dict"
end
function visual_editor_kind_name(::TableEditor)
    return "table"
end
function visual_editor_kind_name(::CustomEditor)
    return "custom"
end

function visual_option_payload(value)
    value isa VisualEditor && return visual_editor_payload(value)
    value isa VisualEditorKind && return visual_editor_payload(value)
    value isa Symbol && return string(value)
    value isa NamedTuple && return visual_options_payload(value)
    return value
end

function visual_options_payload(options::NamedTuple)
    result = Dict{String,Any}()
    for (key, value) in pairs(options)
        result[string(key)] = visual_option_payload(value)
    end
    return result
end

visual_editor_kind_options(::VisualEditorKind) = Dict{String,Any}()
function visual_editor_kind_options(kind::CustomEditor)
    return Dict{String,Any}("id" => string(kind.id))
end

function visual_editor_payload(editor::Union{Nothing,VisualEditor,VisualEditorKind})
    editor === nothing && return nothing
    kind = visual_editor_kind(editor)
    options = editor isa VisualEditor ? visual_options_payload(editor.options) :
        visual_editor_kind_options(kind)
    if editor isa VisualEditor && kind isa CustomEditor
        options = merge(visual_editor_kind_options(kind), options)
    end
    return Dict("kind" => visual_editor_kind_name(kind), "options" => options)
end

function visual_scalar_kind(::Type{Bool})
    return :bool
end
function visual_scalar_kind(::Type{Int})
    return :integer
end
function visual_scalar_kind(::Type{Float64})
    return :float
end
function visual_scalar_kind(::Type{String})
    return :string
end
function visual_scalar_kind(::Type{Symbol})
    return :symbol
end
function visual_scalar_kind(::Type{Char})
    return :char
end
function visual_scalar_kind(::Type{Nothing})
    return :nothing
end
function visual_scalar_kind(::Type{Missing})
    return :missing
end
visual_scalar_kind(::Type) = nothing

function visual_type_literal(::Type{Int})
    return "Int"
end
function visual_type_literal(::Type{Float64})
    return "Float64"
end
function visual_type_literal(::Type{Bool})
    return "Bool"
end
function visual_type_literal(::Type{String})
    return "String"
end
function visual_type_literal(::Type{Symbol})
    return "Symbol"
end
function visual_type_literal(::Type{Char})
    return "Char"
end
function visual_type_literal(::Type{Nothing})
    return "Nothing"
end
function visual_type_literal(::Type{Missing})
    return "Missing"
end

function visual_type_symbol_matches(expr, ::Type{Int})
    return expr === :Int || expr === :Int64
end
function visual_type_symbol_matches(expr, ::Type{Float64})
    return expr === :Float64
end
function visual_type_symbol_matches(expr, ::Type{Bool})
    return expr === :Bool
end
function visual_type_symbol_matches(expr, ::Type{String})
    return expr === :String
end
function visual_type_symbol_matches(expr, ::Type{Symbol})
    return expr === :Symbol
end
function visual_type_symbol_matches(expr, ::Type{Char})
    return expr === :Char
end
function visual_type_symbol_matches(expr, ::Type{Nothing})
    return expr === :Nothing
end
function visual_type_symbol_matches(expr, ::Type{Missing})
    return expr === :Missing
end
visual_type_symbol_matches(::Any, ::Type) = false

"""
    has_julia_comment(code)

Report whether Julia source has a `#` comment outside a string or character
literal. The scanner over-rejects unusual literal prefixes, which is safe for
visual edit eligibility.
"""
function has_julia_comment(code::AbstractString)
    chars = collect(code)
    index = 1
    count = length(chars)
    while index <= count
        char = chars[index]
        if char == '#'
            return true
        elseif char == '"'
            if index + 2 <= count && chars[index + 1] == '"' && chars[index + 2] == '"'
                index += 3
                while index <= count
                    if chars[index] == '\\'
                        index += 2
                    elseif index + 2 <= count && chars[index] == '"' &&
                           chars[index + 1] == '"' && chars[index + 2] == '"'
                        index += 3
                        break
                    else
                        index += 1
                    end
                end
            else
                index += 1
                while index <= count
                    if chars[index] == '\\'
                        index += 2
                    elseif chars[index] == '"'
                        index += 1
                        break
                    else
                        index += 1
                    end
                end
            end
        elseif char == '\''
            index += 1
            while index <= count
                if chars[index] == '\\'
                    index += 2
                elseif chars[index] == '\''
                    index += 1
                    break
                else
                    index += 1
                end
            end
        else
            index += 1
        end
    end
    return false
end

function top_level_statements(parsed)
    if parsed isa Expr && parsed.head === :toplevel
        return Any[arg for arg in parsed.args if !(arg isa LineNumberNode)]
    end
    return Any[parsed]
end

function scalar_literal_matches(rhs, ::Type{Bool})
    return rhs isa Bool
end
function scalar_literal_matches(rhs, ::Type{Int})
    return rhs isa Int && !(rhs isa Bool)
end
function scalar_literal_matches(rhs, ::Type{Float64})
    return rhs isa Float64
end
function scalar_literal_matches(rhs, ::Type{String})
    return rhs isa String
end
function scalar_literal_matches(rhs, ::Type{Symbol})
    if rhs isa QuoteNode
        return rhs.value isa Symbol
    end
    return rhs isa Expr && rhs.head === :call && length(rhs.args) == 2 &&
        rhs.args[1] === :Symbol && rhs.args[2] isa String
end
function scalar_literal_matches(rhs, ::Type{Char})
    return rhs isa Char
end
function scalar_literal_matches(rhs, ::Type{Nothing})
    return rhs === :nothing
end
function scalar_literal_matches(rhs, ::Type{Missing})
    return rhs === :missing
end
scalar_literal_matches(rhs, ::Type) = false

function vector_literal_matches(rhs, element_type::Type)
    rhs isa Expr || return false
    if rhs.head === :vect
        return all(arg -> scalar_literal_matches(arg, element_type), rhs.args)
    elseif rhs.head === :ref && !isempty(rhs.args)
        return visual_type_symbol_matches(rhs.args[1], element_type) &&
            all(arg -> scalar_literal_matches(arg, element_type), rhs.args[2:end])
    end
    return false
end

function pair_literal_matches(rhs, key_type::Type, value_type::Type)
    rhs isa Expr && rhs.head === :call && length(rhs.args) == 3 &&
        rhs.args[1] === :(=>) || return false
    return scalar_literal_matches(rhs.args[2], key_type) &&
        scalar_literal_matches(rhs.args[3], value_type)
end

function dict_literal_matches(rhs, key_type::Type, value_type::Type)
    rhs isa Expr && rhs.head === :call && !isempty(rhs.args) || return false
    callee = rhs.args[1]
    pairs = rhs.args[2:end]
    if callee isa Expr && callee.head === :curly && length(callee.args) == 3 &&
       callee.args[1] === :Dict
        visual_type_symbol_matches(callee.args[2], key_type) || return false
        visual_type_symbol_matches(callee.args[3], value_type) || return false
        return all(pair -> pair_literal_matches(pair, key_type, value_type), pairs)
    elseif callee === :Dict
        return !isempty(pairs) &&
            all(pair -> pair_literal_matches(pair, key_type, value_type), pairs)
    end
    return false
end

function visual_edit_unavailable(reason::AbstractString)
    return (editable=false, reason=String(reason), const_binding=false)
end

function visual_current_value(s::Session, name::Symbol)
    return Base.invokelatest() do
        isdefined(s.workspace, name) || throw(ArgumentError(
            "The symbol has no bound value.",
        ))
        return getfield(s.workspace, name)
    end
end

function visual_value_too_large(value)
    if value isa AbstractVector || value isa AbstractDict
        return length(value) > MAX_VISUAL_EDIT_ITEMS
    end
    return false
end

"""
    visual_edit_check(s, entry)

Report whether one catalog entry can be edited with its visual editor. Return
`(editable, reason, const_binding)`. A rejected entry carries a short reason.
"""
function visual_edit_check(s::Session, entry::CatalogEntry)
    entry.visual_editor === nothing &&
        return visual_edit_unavailable("This value type has no visual editor.")
    entry.status === :ok ||
        return visual_edit_unavailable("The cell status is :$(entry.status).")
    entry.layer === :calculation ||
        return visual_edit_unavailable("Values on summary sheets cannot be edited.")
    entry.value_type === nothing &&
        return visual_edit_unavailable("The cell has no bound value.")

    sheet = containing_sheet(s, entry.cell)
    sheet.kind === :calculation ||
        return visual_edit_unavailable("Values on summary sheets cannot be edited.")

    cell = get_cell(s, entry.cell)
    has_julia_comment(cell.code) &&
        return visual_edit_unavailable("Remove comments to edit this value.")
    parsed = Meta.parseall(cell.code; filename=cell_filename(cell))
    find_parse_error(parsed) === nothing ||
        return visual_edit_unavailable("The cell code does not parse.")
    statements = top_level_statements(parsed)
    length(statements) == 1 ||
        return visual_edit_unavailable("The cell must hold exactly one statement.")
    statement = statements[1]
    const_binding = false
    assignment = statement
    if statement isa Expr && statement.head === :const
        length(statement.args) == 1 || return visual_edit_unavailable(
            "The const binding must wrap one assignment.",
        )
        assignment = statement.args[1]
        const_binding = true
    end
    assignment isa Expr && assignment.head === :(=) && length(assignment.args) == 2 ||
        return visual_edit_unavailable("The cell is not a single assignment.")
    lhs, rhs = assignment.args
    lhs === entry.name ||
        return visual_edit_unavailable("The cell does not assign $(entry.name).")
    Base.isidentifier(string(entry.name)) ||
        return visual_edit_unavailable("The symbol name cannot be written as an assignment.")

    value_type = entry.value_type
    kind = visual_editor_kind(entry.visual_editor)
    if kind isa ScalarEditor
        visual_scalar_kind(value_type) === nothing &&
            return visual_edit_unavailable(
                "Values of type $(string(value_type)) cannot be edited visually yet.")
        scalar_literal_matches(rhs, value_type) ||
            return visual_edit_unavailable("The right side is not a supported literal.")
    elseif kind isa VectorEditor
        value_type <: Vector ||
            return visual_edit_unavailable("The vector editor requires a Vector value.")
        element_type = eltype(value_type)
        visual_scalar_kind(element_type) === nothing &&
            return visual_edit_unavailable(
                "Vector elements of type $(string(element_type)) cannot be edited visually yet.")
        vector_literal_matches(rhs, element_type) ||
            return visual_edit_unavailable("The right side is not a supported vector literal.")
    elseif kind isa DictEditor
        value_type <: Dict ||
            return visual_edit_unavailable("The dict editor requires a Dict value.")
        key_type = keytype(value_type)
        element_value_type = valtype(value_type)
        visual_scalar_kind(key_type) === nothing &&
            return visual_edit_unavailable(
                "Dictionary keys of type $(string(key_type)) cannot be edited visually yet.")
        visual_scalar_kind(element_value_type) === nothing &&
            return visual_edit_unavailable(
                "Dictionary values of type $(string(element_value_type)) cannot be edited visually yet.")
        dict_literal_matches(rhs, key_type, element_value_type) ||
            return visual_edit_unavailable("The right side is not a supported dict literal.")
    elseif kind isa TableEditor
        return visual_edit_unavailable("Table editing is not available yet.")
    elseif kind isa CustomEditor
        return visual_edit_unavailable("Custom editors are not available yet.")
    else
        return visual_edit_unavailable("This visual editor is not available yet.")
    end

    current = Base.invokelatest(() -> getfield(s.workspace, entry.name))
    visual_value_too_large(current) &&
        return visual_edit_unavailable("The value is too large to edit visually.")
    return (editable=true, reason=nothing, const_binding=const_binding)
end

function visual_coerce_scalar(::Type{Bool}, raw)
    raw isa Bool || throw(ArgumentError("Expected true or false for Bool."))
    return raw
end
function visual_coerce_scalar(::Type{Int}, raw)
    raw isa Integer && !(raw isa Bool) ||
        throw(ArgumentError("Expected an integer for Int."))
    typemin(Int) <= raw <= typemax(Int) ||
        throw(ArgumentError("The integer is out of range for Int."))
    return Int(raw)
end
function visual_coerce_scalar(::Type{Float64}, raw)
    raw isa Real && !(raw isa Bool) ||
        throw(ArgumentError("Expected a number for Float64."))
    value = Float64(raw)
    isfinite(value) || throw(ArgumentError("Expected a finite number for Float64."))
    return value
end
function visual_coerce_scalar(::Type{String}, raw)
    raw isa AbstractString || throw(ArgumentError("Expected text for String."))
    return String(raw)
end
function visual_coerce_scalar(::Type{Symbol}, raw)
    if raw isa Symbol
        return raw
    elseif raw isa AbstractString
        isempty(raw) && throw(ArgumentError("A Symbol name cannot be empty."))
        return Symbol(raw)
    end
    throw(ArgumentError("Expected a Symbol name string."))
end
function visual_coerce_scalar(::Type{Char}, raw)
    if raw isa Char
        return raw
    elseif raw isa AbstractString
        length(raw) == 1 || throw(ArgumentError("Expected one character for Char."))
        return only(raw)
    end
    throw(ArgumentError("Expected one character for Char."))
end
function visual_coerce_scalar(::Type{Nothing}, raw)
    raw === nothing || throw(ArgumentError("Expected nothing for Nothing."))
    return nothing
end
function visual_coerce_scalar(::Type{Missing}, raw)
    (raw === missing || raw === nothing || raw == "missing") ||
        throw(ArgumentError("Expected missing for Missing."))
    return missing
end
visual_coerce_scalar(::Type{T}, raw) where {T} =
    throw(ArgumentError("Values of type $(string(T)) cannot be edited visually yet."))

visual_coerce_value(T::Type, raw) = visual_coerce_scalar(T, raw)

function visual_coerce_value(::Type{T}, raw) where {T<:Vector}
    raw isa AbstractVector ||
        throw(ArgumentError("Expected a list for Vector{$(eltype(T))}."))
    length(raw) <= MAX_VISUAL_EDIT_ITEMS ||
        throw(ArgumentError("The value is too large to edit visually."))
    element_type = eltype(T)
    visual_scalar_kind(element_type) === nothing &&
        throw(ArgumentError(
            "Vector elements of type $(string(element_type)) cannot be edited visually yet."))
    result = Vector{element_type}(undef, length(raw))
    for (index, item) in enumerate(raw)
        result[index] = visual_coerce_scalar(element_type, item)
    end
    return result
end

function visual_dict_rows(raw)::Vector{Any}
    if raw isa AbstractDict
        return Any[pair for pair in raw]
    elseif raw isa AbstractVector
        length(raw) <= MAX_VISUAL_EDIT_ITEMS ||
            throw(ArgumentError("The value is too large to edit visually."))
        return Any[row for row in raw]
    end
    throw(ArgumentError("Expected a key and value row list for a dictionary."))
end

function visual_dict_row_parts(row)
    if row isa Pair
        return first(row), last(row)
    elseif row isa Union{Tuple,AbstractVector} && length(row) == 2
        return row[1], row[2]
    end
    throw(ArgumentError("Each dictionary row must contain a key and a value."))
end

function visual_coerce_value(::Type{T}, raw) where {T<:Dict}
    rows = visual_dict_rows(raw)
    length(rows) <= MAX_VISUAL_EDIT_ITEMS ||
        throw(ArgumentError("The value is too large to edit visually."))
    key_type = keytype(T)
    value_type = valtype(T)
    visual_scalar_kind(key_type) === nothing &&
        throw(ArgumentError(
            "Dictionary keys of type $(string(key_type)) cannot be edited visually yet."))
    visual_scalar_kind(value_type) === nothing &&
        throw(ArgumentError(
            "Dictionary values of type $(string(value_type)) cannot be edited visually yet."))
    result = Dict{key_type,value_type}()
    for row in rows
        raw_key, raw_value = visual_dict_row_parts(row)
        key = try
            visual_coerce_scalar(key_type, raw_key)
        catch err
            err isa ArgumentError || rethrow()
            throw(ArgumentError(
                "Expected a $(string(key_type)) key. $(sprint(showerror, err))"))
        end
        haskey(result, key) &&
            throw(ArgumentError("Duplicate dictionary key $(repr(key))."))
        result[key] = visual_coerce_scalar(value_type, raw_value)
    end
    return result
end

function visual_scalar_literal(value::Bool)
    return value ? "true" : "false"
end
visual_scalar_literal(value::Int) = string(value)
function visual_scalar_literal(value::Float64)
    isfinite(value) ||
        throw(ArgumentError("Only finite numbers can be written as literals."))
    return repr(value)
end
visual_scalar_literal(value::AbstractString) = repr(String(value))
visual_scalar_literal(value::Symbol) = repr(value)
visual_scalar_literal(value::Char) = repr(value)
visual_scalar_literal(::Nothing) = "nothing"
visual_scalar_literal(::Missing) = "missing"

function visual_literal(::Type{T}, value) where {T<:Vector}
    isempty(value) && return visual_type_literal(eltype(T)) * "[]"
    return "[" * join((visual_scalar_literal(item) for item in value), ", ") * "]"
end

function visual_literal(::Type{T}, value) where {T<:Dict}
    key_type = keytype(T)
    value_type = valtype(T)
    type_name = "Dict{" * visual_type_literal(key_type) * ", " *
        visual_type_literal(value_type) * "}"
    isempty(value) && return type_name * "()"
    entries = sort!(collect(value); by=pair -> visual_scalar_literal(pair.first))
    body = join((
        "$(visual_scalar_literal(key)) => $(visual_scalar_literal(item))"
        for (key, item) in entries
    ), ", ")
    return type_name * "(" * body * ")"
end

visual_literal(::Type{T}, value) where {T} = visual_scalar_literal(value)

function visual_edit_source(value_type::Type, name::Symbol, value, const_binding::Bool)
    prefix = const_binding ? "const " : ""
    return "$prefix$(name) = $(visual_literal(value_type, value))"
end

function visual_wire_value(value, ::Type{Missing})
    return nothing
end
visual_wire_value(::Nothing, ::Type{Nothing}) = nothing
function visual_wire_value(value, ::Type{Symbol})
    return string(value)
end
function visual_wire_value(value, ::Type{Char})
    return string(value)
end
visual_wire_value(value, ::Type) = value

function find_catalog_entry(s::Session, name::Symbol)
    for entry in catalog(s)
        entry.name === name && return entry
    end
    throw(ArgumentError("Unknown symbol $(name)."))
end

"""
    visual_edit_data(s, name)

Return the editor kind, current value, and type details for one symbol. Pair
this payload with `catalog_state_payload`, which carries `editable` and
`edit_reason` for the tool buttons.
"""
function visual_edit_data(s::Session, name::Symbol)
    entry = find_catalog_entry(s, name)
    check = visual_edit_check(s, entry)
    payload = Dict{String,Any}(
        "name" => string(name),
        "cell" => string(entry.cell),
        "sheet" => entry.sheet,
        "value_type" => entry.value_type === nothing ? nothing : string(entry.value_type),
        "editor" => visual_editor_payload(entry.visual_editor),
        "editable" => check.editable,
        "reason" => check.reason,
        "const" => check.const_binding,
    )
    check.editable || return payload

    value = visual_current_value(s, name)
    kind = visual_editor_kind(entry.visual_editor)
    if kind isa ScalarEditor
        payload["editor_kind"] = "scalar"
        payload["scalar_kind"] = string(visual_scalar_kind(entry.value_type))
        payload["value"] = visual_wire_value(value, entry.value_type)
    elseif kind isa VectorEditor
        element_type = eltype(entry.value_type)
        payload["editor_kind"] = "vector"
        payload["element_kind"] = string(visual_scalar_kind(element_type))
        payload["element_type"] = string(element_type)
        payload["items"] = Any[visual_wire_value(item, element_type) for item in value]
    elseif kind isa DictEditor
        key_type = keytype(entry.value_type)
        item_type = valtype(entry.value_type)
        payload["editor_kind"] = "dict"
        payload["key_kind"] = string(visual_scalar_kind(key_type))
        payload["value_kind"] = string(visual_scalar_kind(item_type))
        payload["key_type"] = string(key_type)
        payload["dict_value_type"] = string(item_type)
        entries = sort!(collect(value); by=pair -> visual_scalar_literal(pair.first))
        payload["entries"] = Any[
            Any[visual_wire_value(key, key_type), visual_wire_value(item, item_type)]
            for (key, item) in entries
        ]
    end
    return payload
end

"""
    set_visual_value!(s, name, value)

Validate one edited value against the original binding type, rewrite the
defining cell as a Julia literal, and rerun it with its dependents. A value
equal to the current value leaves the cell source untouched.
"""
function set_visual_value!(s::Session, name::Symbol, raw_value)
    entry = find_catalog_entry(s, name)
    check = visual_edit_check(s, entry)
    check.editable || throw(ArgumentError(
        something(check.reason, "The value cannot be edited visually."),
    ))
    current = visual_current_value(s, name)
    new_value = visual_coerce_value(entry.value_type, raw_value)
    if typeof(new_value) === typeof(current) && isequal(new_value, current)
        return entry.cell
    end
    source = visual_edit_source(entry.value_type, name, new_value, check.const_binding)
    update_cell!(s, entry.cell; code=source)
    return entry.cell
end
