"""
    has_visual_editor(T)

Return `true` when a UI package or a domain plugin supplies a visual editor for
values of type `T`. The default is `false`, so the core package carries no UI
dependency. A plugin opts in by adding a more specific method:

    Sourcebooks.has_visual_editor(::Type{MyType}) = true
"""
has_visual_editor(::Type) = false

"""
    CatalogEntry

One entry in the session's symbol catalog. `name` is the global symbol, and
`cell` is the UUID of the cell that defines it. `sheet`, `layer`, and `status`
describe that cell. `value_type` is the runtime type of the bound value, or
`nothing` if the cell failed or is blocked. `has_visual_editor` reports whether
a plugin supplies an editor for that type.
"""
struct CatalogEntry
    name::Symbol
    cell::UUID
    sheet::Union{Nothing,String}
    layer::Symbol
    value_type::Union{Nothing,Type}
    status::Symbol
    has_visual_editor::Bool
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

function catalog_entry(s::Session, cell::Cell, name::Symbol, status::Symbol)
    value_type = nothing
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
    editor = value_type !== nothing && has_visual_editor(value_type)
    return CatalogEntry(name, cell.id, cell.sheet, cell.layer, value_type, status, editor)
end

"""
    catalog(s)

List bindings in sheet tab order, then cell display order, then symbol name.
Include names from failed or blocked cells so callers can see their status.
Skip disabled cells and names that a successful cell did not bind.

This function calls `has_visual_editor` for each available value type. It does
not rerun workbook cells.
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
