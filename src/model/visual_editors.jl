function visual_current_value(s::Session, name::Symbol)
    is_remote(s) && return value(s, name)
    return Base.invokelatest() do
        isdefined(s.workspace, name) || throw(ArgumentError(
            "The symbol has no bound value.",
        ))
        return getfield(s.workspace, name)
    end
end

function visual_value_is_too_large(s::Session, name::Symbol)
    if is_remote(s)
        cell_id = get(s.symbol_links, name, nothing)
        cell_id === nothing && return true
        summary = find_value_summary(s, cell_id, name)
        return summary === nothing || summary.too_large
    end
    return Base.invokelatest(() -> visual_value_too_large(getfield(s.workspace, name)))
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
        untyped_dict_literal(rhs) &&
            return visual_edit_unavailable(
                "Declare the Dict key and value types explicitly.")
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

    visual_value_is_too_large(s, entry.name) &&
        return visual_edit_unavailable("The value is too large to edit visually.")
    return (editable=true, reason=nothing, const_binding=const_binding)
end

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
        key_range = visual_scalar_range(key_type)
        if key_range !== nothing
            payload["key_min"] = key_range[1]
            payload["key_max"] = key_range[2]
        end
        value_range = visual_scalar_range(item_type)
        if value_range !== nothing
            payload["value_min"] = value_range[1]
            payload["value_max"] = value_range[2]
        end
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
    ensure_sheet_enabled(s, containing_sheet(s, entry.cell).name)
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
