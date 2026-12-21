"""
    CatalogEntry

One entry in the session's symbol catalog. `name` is the global symbol, and
`cell` is the UUID of the cell that defines it. `sheet`, `layer`, and `status`
describe that cell. `value_type` is the runtime type of the bound value, or
`nothing` if the cell failed or is blocked. `visual_editor` is the descriptor
for the value type, or `nothing` when the type has no editor.
"""
struct CatalogEntry
    name::Symbol
    cell::UUID
    sheet::Union{Nothing,String}
    layer::Symbol
    value_type::Union{Nothing,Type}
    status::Symbol
    visual_editor::Union{Nothing,VisualEditor,VisualEditorKind}
end

function catalog_has_import(s::Session, cell::Cell, name::Symbol)
    imports = s.topology.topology.codes[cell].module_usings_imports
    for (statements, flags) in ((imports.usings, imports.usings_isglobal),
        (imports.imports, imports.imports_isglobal))
        for (statement, is_global) in zip(statements, flags)
            is_global || continue
            name in ExpressionExplorer.compute_symbols_state(statement).assignments && return true
        end
    end
    return false
end

function catalog_has_method(s::Session, cell::Cell, bound)
    recorded = get(s.methods_by_cell, cell.id, nothing)
    recorded === nothing && return false
    (bound isa Function || bound isa Type) || return false
    return any(method -> method in recorded, methods(bound, s.workspace))
end

function find_value_summary(session::Session, cell_id::UUID, name::Symbol)
    for summary in get(session.value_summaries, cell_id, SourcebooksRunner.WorkspaceValue[])
        summary.name === name && return summary
    end
    return nothing
end

function catalog_entry(s::Session, cell::Cell, name::Symbol, status::Symbol)
    value_type = nothing
    if is_remote(s)
        if status === :ok
            summary = find_value_summary(s, cell.id, name)
            summary === nothing && return nothing
            value_type = summary.value_type
        end
        editor = value_type === nothing ? nothing :
                 Base.invokelatest(visual_editor, value_type)
        return CatalogEntry(name, cell.id, cell.sheet, cell.layer, value_type, status, editor)
    end
    if status === :ok
        isdefined(s.workspace, name) || return nothing
        bound = getfield(s.workspace, name)
        # An existing import can supply a value even if the cell never assigns the name.
        if Base.binding_module(s.workspace, name) !== s.workspace &&
           !catalog_has_import(s, cell, name) && !catalog_has_method(s, cell, bound)
            return nothing
        end
        value_type = typeof(bound)
    end
    editor = value_type === nothing ? nothing :
             Base.invokelatest(visual_editor, value_type)
    return CatalogEntry(name, cell.id, cell.sheet, cell.layer, value_type, status, editor)
end

"""
    catalog(s)

List bindings in sheet include order, then cell display order, then symbol name.
Include names from failed or blocked cells so callers can see their status.
Skip disabled cells and names that a successful cell did not bind.

This function calls `visual_editor` for each available value type. It does not
rerun workbook cells.
"""
function catalog(s::Session)
    # A workspace binding or plugin method can be newer than the caller's world age.
    return Base.invokelatest() do
        entries = CatalogEntry[]
        for cell in ordered_cells(s)
            status = get(s.statuses, cell.id, :error)
            status === :disabled && continue
            for name in sorted_symbols(s.definitions[cell.id])
                get(s.symbol_links, name, nothing) === cell.id || continue
                entry = catalog_entry(s, cell, name, status)
                entry === nothing || push!(entries, entry)
            end
        end
        return entries
    end
end
