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

One active binding in a session. `name` is the global symbol, `cell` is the
cell that defines it, and `sheet` and `layer` describe that cell. `value_type`
is the runtime type of the bound value, or `nothing` when the defining cell did
not run. `status` is the defining cell status, and `has_visual_editor` reports
whether a plugin supplies an editor for `value_type`.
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

function catalog_entry(s::Session, name::Symbol, id::UUID)
    cell = get_cell(s, id)
    status = get(s.statuses, id, :error)
    has_value, bound = status === :ok ? workspace_binding(s, name) : (false, nothing)
    value_type = has_value ? typeof(bound) : nothing
    editor = value_type === nothing ? false : has_visual_editor(value_type)
    return CatalogEntry(name, id, cell.sheet, cell.layer, value_type, status, editor)
end

"""
    catalog(s)

List every active binding in UI order: sheet tab order, then cell display
order, then symbol name inside each cell. Disabled cells define no active
binding, so their symbols stay out of the list. The call reads the session
state only and never runs user code.
"""
function catalog(s::Session)
    entries = CatalogEntry[]
    for cell in ordered_cells(s)
        status = get(s.statuses, cell.id, :error)
        status === :disabled && continue
        for name in sorted_symbols(get(s.definitions, cell.id, Set{Symbol}()))
            get(s.symbol_links, name, nothing) === cell.id || continue
            push!(entries, catalog_entry(s, name, cell.id))
        end
    end
    return entries
end
