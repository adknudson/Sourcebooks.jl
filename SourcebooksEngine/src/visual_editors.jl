const MAX_VISUAL_EDIT_ITEMS = 10_000

# Built-in editor descriptors cover the container assignments the server writer
# knows how to reproduce.
SourcebooksVisualEditorInterface.visual_editor(::Type{<:Vector}) = VectorEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{<:Dict}) = DictEditor()
SourcebooksVisualEditorInterface.visual_editor(::Type{<:Matrix}) = MatrixEditor()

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
function visual_editor_kind_name(::MatrixEditor)
    return "matrix"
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

const VISUAL_INTEGER_TYPES = (
    Int8, Int16, Int32, Int64, Int128,
    UInt8, UInt16, UInt32, UInt64, UInt128,
)
const VISUAL_FLOAT_TYPES = (Float16, Float32, Float64)
const VisualIntegerType = Union{
    Int8, Int16, Int32, Int64, Int128,
    UInt8, UInt16, UInt32, UInt64, UInt128,
}
const VisualFloatType = Union{Float16, Float32, Float64}
const VISUAL_NONFINITE_FLOAT_SYMBOLS = (
    :Inf, :Inf16, :Inf32, :Inf64, :NaN, :NaN16, :NaN32, :NaN64,
)

function visual_scalar_kind(::Type{T}) where {T}
    T === Bool && return :bool
    T === String && return :string
    T === Symbol && return :symbol
    T === Char && return :char
    T in VISUAL_INTEGER_TYPES && return :integer
    T in VISUAL_FLOAT_TYPES && return :float
    return nothing
end

function visual_type_literal(::Type{T}) where {T}
    visual_scalar_kind(T) === nothing &&
        throw(ArgumentError("Type $(string(T)) cannot be written as a visual literal."))
    T === Int64 && return "Int"
    T === UInt64 && return "UInt"
    return string(T)
end

function visual_type_symbol_matches(expr, ::Type{T}) where {T}
    expr isa Symbol || return false
    visual_scalar_kind(T) === nothing && return false
    T === Int64 && return expr === :Int || expr === :Int64
    T === UInt64 && return expr === :UInt || expr === :UInt64
    return expr === Symbol(string(T))
end

function visual_scalar_range(::Type{T}) where {T}
    T in VISUAL_INTEGER_TYPES || return nothing
    return (string(typemin(T)), string(typemax(T)))
end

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

const VISUAL_INTEGER_LITERAL_MACROS = (
    Symbol("@big_str"), Symbol("@int128_str"), Symbol("@uint128_str"),
)

function integer_literal_matches(rhs)
    rhs isa Integer && !(rhs isa Bool) && return true
    rhs isa Expr && rhs.head === :macrocall && length(rhs.args) == 3 || return false
    macro_expr = rhs.args[1]
    name = macro_expr isa Symbol ? macro_expr :
        macro_expr isa GlobalRef ? macro_expr.name : nothing
    name in VISUAL_INTEGER_LITERAL_MACROS || return false
    text = rhs.args[3]
    return text isa String &&
        occursin(r"^[+-]?(?:\d+|0x[0-9a-fA-F]+)$", text)
end

function scalar_literal_matches(rhs, ::Type{Bool})
    return rhs isa Bool
end
function scalar_literal_matches(rhs, ::Type{T}) where {T<:VisualIntegerType}
    return integer_literal_matches(rhs)
end
function scalar_literal_matches(rhs, ::Type{T}) where {T<:VisualFloatType}
    rhs isa Real && !(rhs isa Bool) && return true
    rhs in VISUAL_NONFINITE_FLOAT_SYMBOLS && return true
    return rhs isa Expr && rhs.head === :call && length(rhs.args) == 2 &&
        rhs.args[1] === :- && rhs.args[2] in VISUAL_NONFINITE_FLOAT_SYMBOLS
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
scalar_literal_matches(rhs, ::Type) = false

function vector_literal_matches(rhs, element_type::Type)
    rhs isa Expr && rhs.head === :ref && !isempty(rhs.args) || return false
    visual_type_symbol_matches(rhs.args[1], element_type) || return false
    return all(arg -> scalar_literal_matches(arg, element_type), rhs.args[2:end])
end

function matrix_row_literal_matches(row, element_type::Type)
    row isa Expr && row.head === :row || return false
    return !isempty(row.args) &&
        all(arg -> scalar_literal_matches(arg, element_type), row.args)
end

function matrix_rows_match(rows, element_type::Type)
    isempty(rows) && return false
    all(row -> matrix_row_literal_matches(row, element_type), rows) || return false
    width = length(first(rows).args)
    return all(row -> length(row.args) == width, rows)
end

function matrix_typed_ncat_matches(rhs, element_type::Type)
    length(rhs.args) >= 2 || return false
    visual_type_symbol_matches(rhs.args[1], element_type) || return false
    rhs.args[2] == 2 || return false
    length(rhs.args) == 2 && return true
    length(rhs.args) == 3 || return false
    payload = rhs.args[3]
    if payload isa Expr && payload.head === :nrow
        length(payload.args) >= 3 || return false
        payload.args[1] == 1 || return false
        return all(arg -> scalar_literal_matches(arg, element_type), payload.args[2:end])
    end
    return scalar_literal_matches(payload, element_type)
end

function matrix_literal_matches(rhs, element_type::Type)
    rhs isa Expr || return false
    if rhs.head === :typed_hcat
        return length(rhs.args) >= 2 &&
            visual_type_symbol_matches(rhs.args[1], element_type) &&
            all(arg -> scalar_literal_matches(arg, element_type), rhs.args[2:end])
    elseif rhs.head === :typed_vcat
        return length(rhs.args) >= 2 &&
            visual_type_symbol_matches(rhs.args[1], element_type) &&
            matrix_rows_match(rhs.args[2:end], element_type)
    elseif rhs.head === :typed_ncat
        return matrix_typed_ncat_matches(rhs, element_type)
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

function visual_matrix_too_large(row_count::Integer, column_count::Integer)
    row_count > MAX_VISUAL_EDIT_ITEMS && return true
    column_count > MAX_VISUAL_EDIT_ITEMS && return true
    return row_count > 0 &&
        column_count > div(MAX_VISUAL_EDIT_ITEMS, row_count)
end

function visual_value_too_large(value)
    if value isa AbstractVector || value isa AbstractDict
        return length(value) > MAX_VISUAL_EDIT_ITEMS
    elseif value isa AbstractMatrix
        row_count, column_count = size(value)
        return visual_matrix_too_large(row_count, column_count)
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
        return visual_edit_unavailable("Scalar editing is not supported.")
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
    elseif kind isa MatrixEditor
        value_type <: Matrix ||
            return visual_edit_unavailable("The matrix editor requires a Matrix value.")
        element_type = eltype(value_type)
        visual_scalar_kind(element_type) === nothing &&
            return visual_edit_unavailable(
                "Matrix elements of type $(string(element_type)) cannot be edited visually yet.")
        matrix_literal_matches(rhs, element_type) ||
            return visual_edit_unavailable("The right side is not a supported matrix literal.")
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

safe_convert(::Type{T}, value) where {T} = convert(T, value)

function safe_convert(::Type{T}, value::AbstractString) where {T<:VisualIntegerType}
    text = strip(value)
    if T <: Unsigned && startswith(text, "-")
        throw(ArgumentError("Unsigned integers cannot be negative."))
    end
    return parse(T, text)
end

function parse_visual_float_constant(text::AbstractString)
    captures = match(r"^([+-]?)(Inf|NaN)(16|32|64)?$", text)
    captures === nothing && return nothing
    sign, word, suffix = captures.captures
    suffix = something(suffix, "")
    source_type = suffix == "16" ? Float16 :
                  suffix == "32" ? Float32 : Float64
    value = word == "Inf" ? (sign == "-" ? -Inf : Inf) : NaN
    return convert(source_type, value)
end

function safe_convert(::Type{T}, value::AbstractString) where {T<:VisualFloatType}
    text = strip(value)
    isempty(text) && throw(ArgumentError("Expected a number."))
    constant = parse_visual_float_constant(text)
    constant === nothing || return convert(T, constant)
    return convert(T, parse(Float64, text))
end

function safe_convert(::Type{Bool}, value)
    value isa Bool || throw(ArgumentError("Expected true or false for Bool."))
    return value
end

safe_convert(::Type{String}, value::AbstractString) = String(value)
safe_convert(::Type{String}, value) =
    throw(ArgumentError("Expected text for String."))

function safe_convert(::Type{Symbol}, value)
    if value isa Symbol
        return value
    elseif value isa AbstractString
        isempty(value) && throw(ArgumentError("A Symbol name cannot be empty."))
        return Symbol(value)
    end
    throw(ArgumentError("Expected a Symbol name string."))
end

function safe_convert(::Type{Char}, value)
    if value isa Char
        return value
    elseif value isa AbstractString
        text = String(value)
        length(text) == 1 && return only(text)
        text == "\\'" && return '\''
        decoded = try
            Base.unescape_string(text)
        catch err
            err isa ArgumentError || rethrow()
            throw(ArgumentError("Invalid escape sequence for Char."))
        end
        length(decoded) == 1 ||
            throw(ArgumentError("Expected one character for Char."))
        return only(decoded)
    end
    throw(ArgumentError("Expected one character for Char."))
end

function visual_coerce_scalar(::Type{T}, raw) where {T}
    visual_scalar_kind(T) === nothing &&
        throw(ArgumentError("Values of type $(string(T)) cannot be edited visually yet."))
    if T <: Unsigned
        if raw isa Real && !(raw isa Bool) && raw < 0
            throw(ArgumentError("Unsigned integers cannot be negative."))
        elseif raw isa AbstractString && startswith(strip(raw), "-")
            throw(ArgumentError("Unsigned integers cannot be negative."))
        end
    end
    try
        return safe_convert(T, raw)
    catch err
        err isa InterruptException && rethrow()
        if err isa InexactError || err isa OverflowError
            throw(ArgumentError("The value is out of range for $(string(T))."))
        end
        detail = err isa ArgumentError ? err.msg : sprint(showerror, err)
        throw(ArgumentError("Invalid $(string(T)) value: $detail"))
    end
end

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

function visual_matrix_row_collection(row)
    row isa Union{Tuple,AbstractVector} ||
        throw(ArgumentError("Each matrix row must be a list."))
    return row
end

function visual_matrix_cell_value(element_type::Type, raw, row::Int, column::Int)
    try
        return visual_coerce_scalar(element_type, raw)
    catch err
        err isa ArgumentError || rethrow()
        throw(ArgumentError("Row $row, column $column: $(err.msg)"))
    end
end

function visual_matrix_from_shaped_rows(element_type::Type, rows, row_count::Int,
    column_count::Int,
)
    result = Matrix{element_type}(undef, row_count, column_count)
    for row_index in 1:row_count
        row = visual_matrix_row_collection(rows[row_index])
        length(row) == column_count ||
            throw(ArgumentError("Each matrix row must have the same length."))
        for column_index in 1:column_count
            result[row_index, column_index] = visual_matrix_cell_value(
                element_type, row[column_index], row_index, column_index)
        end
    end
    return result
end

function visual_matrix_from_rows(element_type::Type, rows)
    row_count = length(rows)
    visual_matrix_too_large(row_count, 0) &&
        throw(ArgumentError("The value is too large to edit visually."))
    row_count == 0 && return Matrix{element_type}(undef, 0, 0)
    column_count = length(visual_matrix_row_collection(rows[1]))
    visual_matrix_too_large(row_count, column_count) &&
        throw(ArgumentError("The value is too large to edit visually."))
    return visual_matrix_from_shaped_rows(element_type, rows, row_count, column_count)
end

function visual_matrix_object_fields(raw)
    if raw isa NamedTuple
        haskey(raw, :rows) && haskey(raw, :columns) && haskey(raw, :items) ||
            return nothing
        return (raw.rows, raw.columns, raw.items)
    elseif raw isa AbstractDict
        row_key = haskey(raw, "rows") ? "rows" : haskey(raw, :rows) ? :rows : nothing
        column_key = haskey(raw, "columns") ? "columns" :
                     haskey(raw, :columns) ? :columns : nothing
        item_key = haskey(raw, "items") ? "items" : haskey(raw, :items) ? :items : nothing
        (row_key === nothing || column_key === nothing || item_key === nothing) &&
            return nothing
        return (raw[row_key], raw[column_key], raw[item_key])
    end
    return nothing
end

function visual_matrix_count(raw, label::AbstractString)
    raw isa Integer && !(raw isa Bool) && 0 <= raw <= typemax(Int) ||
        throw(ArgumentError(
            "Expected a non-negative integer for the matrix $label count."))
    return Int(raw)
end

function visual_coerce_matrix_from_shape(element_type::Type, fields)
    row_raw, column_raw, items = fields
    row_count = visual_matrix_count(row_raw, "row")
    column_count = visual_matrix_count(column_raw, "column")
    visual_matrix_too_large(row_count, column_count) &&
        throw(ArgumentError("The value is too large to edit visually."))
    items isa Union{Tuple,AbstractVector} ||
        throw(ArgumentError("Expected a list of rows for Matrix{$(element_type)}."))
    length(items) == row_count ||
        throw(ArgumentError("The matrix row list does not match the row count."))
    return visual_matrix_from_shaped_rows(element_type, items, row_count, column_count)
end

function visual_coerce_matrix_from_matrix(element_type::Type, raw::AbstractMatrix)
    row_count, column_count = size(raw)
    visual_matrix_too_large(row_count, column_count) &&
        throw(ArgumentError("The value is too large to edit visually."))
    result = Matrix{element_type}(undef, row_count, column_count)
    for column_index in 1:column_count, row_index in 1:row_count
        result[row_index, column_index] = visual_matrix_cell_value(
            element_type, raw[row_index, column_index], row_index, column_index)
    end
    return result
end

function visual_coerce_value(::Type{T}, raw) where {T<:Matrix}
    element_type = eltype(T)
    visual_scalar_kind(element_type) === nothing &&
        throw(ArgumentError(
            "Matrix elements of type $(string(element_type)) cannot be edited visually yet."))
    raw isa AbstractMatrix &&
        return visual_coerce_matrix_from_matrix(element_type, raw)
    fields = visual_matrix_object_fields(raw)
    fields === nothing || return visual_coerce_matrix_from_shape(element_type, fields)
    raw isa Union{Tuple,AbstractVector} ||
        throw(ArgumentError("Expected a list of rows for Matrix{$(element_type)}."))
    return visual_matrix_from_rows(element_type, raw)
end

function visual_scalar_literal(value::Bool)
    return value ? "true" : "false"
end
visual_scalar_literal(value::Integer) = string(value)
function visual_scalar_literal(value::T) where {T<:VisualFloatType}
    isnan(value) && return "NaN"
    isinf(value) && return value < 0 ? "-Inf" : "Inf"
    return string(value)
end
visual_scalar_literal(value::AbstractString) = repr(String(value))
visual_scalar_literal(value::Symbol) = repr(value)
visual_scalar_literal(value::Char) = repr(value)

function visual_literal(::Type{T}, value) where {T<:Vector}
    element_type = eltype(T)
    prefix = visual_type_literal(element_type)
    isempty(value) && return prefix * "[]"
    items = [visual_scalar_literal(item) for item in value]
    return prefix * "[" * join(items, ", ") * "]"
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

function visual_literal(::Type{T}, value) where {T<:Matrix}
    element_type = eltype(T)
    prefix = visual_type_literal(element_type)
    row_count, column_count = size(value)
    if row_count == 0 || column_count == 0
        row_count == 0 && column_count == 0 && return prefix * "[;;]"
        throw(ArgumentError(
            "Empty matrices with nonzero dimensions cannot be written as typed literals."))
    end
    if column_count == 1
        items = [visual_scalar_literal(value[row_index, 1]) for row_index in 1:row_count]
        return prefix * "[" * join(items, "; ") * ";;]"
    end
    rows = String[]
    for row_index in 1:row_count
        cells = [visual_scalar_literal(value[row_index, column_index])
                 for column_index in 1:column_count]
        push!(rows, join(cells, " "))
    end
    return prefix * "[" * join(rows, "; ") * "]"
end

visual_literal(::Type{T}, value) where {T} = visual_scalar_literal(value)

function visual_edit_source(value_type::Type, name::Symbol, value, const_binding::Bool)
    prefix = const_binding ? "const " : ""
    return "$prefix$(name) = $(visual_literal(value_type, value))"
end

function visual_wire_value(value, ::Type{T}) where {T<:VisualIntegerType}
    return string(value)
end
function visual_wire_value(value, ::Type{T}) where {T<:VisualFloatType}
    return string(value)
end
visual_wire_value(value, ::Type{Bool}) = value
visual_wire_value(value, ::Type{String}) = String(value)
visual_wire_value(value, ::Type{Symbol}) = string(value)
visual_wire_value(value, ::Type{Char}) = Base.escape_string(string(value))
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
    if kind isa VectorEditor
        element_type = eltype(entry.value_type)
        payload["editor_kind"] = "vector"
        payload["element_kind"] = string(visual_scalar_kind(element_type))
        payload["element_type"] = string(element_type)
        range = visual_scalar_range(element_type)
        if range !== nothing
            payload["element_min"] = range[1]
            payload["element_max"] = range[2]
        end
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
    elseif kind isa MatrixEditor
        element_type = eltype(entry.value_type)
        row_count, column_count = size(value)
        payload["editor_kind"] = "matrix"
        payload["element_kind"] = string(visual_scalar_kind(element_type))
        payload["element_type"] = string(element_type)
        range = visual_scalar_range(element_type)
        if range !== nothing
            payload["element_min"] = range[1]
            payload["element_max"] = range[2]
        end
        payload["rows"] = row_count
        payload["columns"] = column_count
        payload["items"] = Any[
            Any[visual_wire_value(value[row_index, column_index], element_type)
                for column_index in 1:column_count]
            for row_index in 1:row_count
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
