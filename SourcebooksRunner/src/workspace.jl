"""
    Workspace

One workbook workspace module and the runner-side records for it. The runner
owns the module, method records, last source per cell, and last raw output per
cell. It does not hold notebook structure or cell metadata.
"""
mutable struct Workspace
    root::String
    name::String
    mod::Module
    methods_by_cell::Dict{UUID,Set{Method}}
    code_by_cell::Dict{UUID,String}
    outputs_by_cell::Dict{UUID,Any}
end

function Workspace(name::AbstractString; root::AbstractString="")
    name = String(name)
    return Workspace(String(root), name, create_workspace_module(name),
        Dict{UUID,Set{Method}}(), Dict{UUID,String}(), Dict{UUID,Any}())
end

function install_workspace_markdown!(workspace::Module, name::String)
    # Bind the standard library module directly so the workbook environment
    # never needs Markdown as a dependency while cells run.
    if name == "Markdown"
        Core.eval(workspace, Expr(:const, Expr(:(=), :_SourcebooksMarkdown, Markdown)))
        Core.eval(workspace, :(using ._SourcebooksMarkdown: @md_str))
    else
        Core.eval(workspace, Expr(:const, Expr(:(=), :Markdown, Markdown)))
        Core.eval(workspace, :(using .Markdown))
    end
    return workspace
end

function create_workspace_module(name::String; parent::Module=@__MODULE__)
    # During precompilation the caller can pass an open parent module for the
    # temporary workspace, because Main and package modules are closed then.
    workspace = if Base.generating_output()
        Core.eval(parent, Expr(:module, true, gensym(Symbol(name)), Expr(:block)))
    else
        workspace = Module(Symbol(name))
        module_ref = workspace
        Core.eval(workspace, quote
            eval(expr) = Core.eval($module_ref, expr)
            include(path) = Base.include($module_ref, path)
            include(mapexpr::Function, path) = Base.include(mapexpr, $module_ref, path)
        end)
        workspace
    end
    return install_workspace_markdown!(workspace, name)
end

# Base.include uses this task-local path to resolve relative includes.
function evaluate_parsed_source(workspace::Module, expr, path::String)
    return task_local_storage(:SOURCE_PATH, path) do
        Base.invokelatest(Core.eval, workspace, expr)
    end
end

function evaluate_source(workspace::Module, code::String, path::String)
    return evaluate_parsed_source(workspace, Meta.parseall(code; filename=path), path)
end

"""
    evaluate_import_lines(workspace, imports, path)

Run module-level `using` and `import` lines in `workspace`. Return `nothing`
on success, or the exception that stopped the imports.
"""
function evaluate_import_lines(workspace::Module, imports::Vector{String}, path::String)
    for line in imports
        try
            evaluate_source(workspace, line, path)
        catch err
            err isa InterruptException && rethrow()
            return err isa Exception ? err : ErrorException(sprint(showerror, err))
        end
    end
    return nothing
end

function resolve_method_binding(workspace::Module, path)
    binding = workspace
    for name in path
        binding = binding isa Module && isdefined(binding, name) ? getfield(binding, name) : nothing
    end
    return binding
end

function cell_methods(workspace::Module, paths, start_world::UInt)
    found = Set{Method}()
    for path in paths
        binding = resolve_method_binding(workspace, path)
        (binding isa Function || binding isa Type) || continue

        # Julia stores keyword dispatch in a separate method table.
        callee = binding isa Type ? Type{binding} : typeof(binding)
        keyword_methods = methods(Core.kwcall, Tuple{NamedTuple,callee,Vararg{Any}}, workspace)
        for method in Iterators.flatten((methods(binding, workspace), keyword_methods))
            method.primary_world > start_world && push!(found, method)
        end
    end
    return found
end

function clear_cell_methods!(methods_by_cell::Dict{UUID,Set{Method}},
    affected::AbstractSet{UUID})
    for id in affected
        for method in pop!(methods_by_cell, id, ())
            # Julia sets the dispatch status to zero if another method replaces it.
            method.dispatch_status != 0 && Base.delete_method(method)
        end
    end
    return nothing
end

function clear_symbols!(workspace::Module, symbols::AbstractSet{Symbol})
    # The caller can predate the bindings installed by earlier cell evaluations.
    Base.invokelatest() do
        for name in symbols
            if isdefined(workspace, name) &&
               Base.binding_module(workspace, name) === workspace
                Base.delete_binding(workspace, name)
            end
        end
    end
    return nothing
end

"""
    CellRunResult

The runner-side result of one cell evaluation. `output` is the raw value or
docstring result, `failure` is the exception or `nothing`, and `methods` holds
the methods that this run added for the cell.
"""
struct CellRunResult
    cell_id::UUID
    status::Symbol
    output::Any
    failure::Any
    logs::Vector{CellLog}
    runtime::Float64
    methods::Set{Method}
end

"""
    run_cell!(workspace, methods_by_cell, cell_id, code, path, method_paths)

Run one cell source in a workspace module and record newly created methods.
`method_paths` lists the function paths that the server topology reports for
the cell.
"""
function run_cell!(workspace::Module, methods_by_cell::Dict{UUID,Set{Method}},
    cell_id::UUID, code::AbstractString, path::AbstractString,
    method_paths::AbstractVector{<:AbstractVector{Symbol}},
)
    start_world = Base.get_world_counter()
    started = time_ns()
    parsed = nothing
    output, failure, logs = capture_cell_run() do
        parsed = Meta.parseall(String(code); filename=String(path))
        evaluate_parsed_source(workspace, parsed, String(path))
    end
    found = Set{Method}()
    if !isempty(method_paths)
        found = Base.invokelatest(cell_methods, workspace, method_paths, start_world)
        isempty(found) || (methods_by_cell[cell_id] = found)
    end
    if failure === nothing && parsed !== nothing
        doc = Base.invokelatest(doc_cellstring_for_expression, workspace, parsed)
        doc === nothing || (output = doc)
    end
    runtime = (time_ns() - started) / 1e9
    status = failure === nothing ? :ok : :error
    return CellRunResult(cell_id, status, output, failure, logs, runtime, found)
end

"""
    evaluate_cell!(workspace, cell_id, code, path, method_paths)

Run one cell in a [`Workspace`](@ref) and update its method, source, and
output records.
"""
function evaluate_cell!(workspace::Workspace, cell_id::UUID,
    code::AbstractString, path::AbstractString,
    method_paths::AbstractVector{<:AbstractVector{Symbol}}=Vector{Vector{Symbol}}(),
)
    workspace.code_by_cell[cell_id] = String(code)
    result = run_cell!(workspace.mod, workspace.methods_by_cell,
        cell_id, code, path, method_paths)
    if result.status === :ok
        workspace.outputs_by_cell[cell_id] = result.output
    else
        delete!(workspace.outputs_by_cell, cell_id)
    end
    return result
end

"""
    clear_workspace!(workspace; symbols, cells)

Clear stale bindings, methods, docstrings, and output records from a
workspace. `symbols` names bindings to delete. `cells` names cells whose
docstrings and methods must be removed.
"""
function clear_workspace!(workspace::Workspace;
    symbols::AbstractSet{Symbol}=Set{Symbol}(),
    cells::AbstractSet{UUID}=Set{UUID}(),
)
    Base.invokelatest() do
        for id in cells
            code = get(workspace.code_by_cell, id, nothing)
            code === nothing || clear_cell_docstring!(workspace.mod, code)
        end
    end
    clear_cell_methods!(workspace.methods_by_cell, cells)
    clear_symbols!(workspace.mod, symbols)
    for id in cells
        delete!(workspace.code_by_cell, id)
        delete!(workspace.outputs_by_cell, id)
    end
    return workspace
end

"""
    reset_workspace!(workspace; name=workspace.name)

Replace the workspace module with a fresh module and clear all runner records.
"""
function reset_workspace!(workspace::Workspace; name::AbstractString=workspace.name)
    workspace.name = String(name)
    workspace.mod = create_workspace_module(workspace.name)
    empty!(workspace.methods_by_cell)
    empty!(workspace.code_by_cell)
    empty!(workspace.outputs_by_cell)
    return workspace
end

function output_page(workspace::Workspace, cell_id::UUID, page::Int)
    0 <= page <= div(typemax(Int), TABLE_PAGE_ROWS) ||
        throw(ArgumentError("Invalid page index."))
    haskey(workspace.outputs_by_cell, cell_id) ||
        throw(ArgumentError("Cell has no table output."))
    value = workspace.outputs_by_cell[cell_id]
    Base.invokelatest() do
        value !== nothing && Tables.istable(value) ||
            throw(ArgumentError("Cell has no table output."))
        return table_output(value, page)
    end
end
