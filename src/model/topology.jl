"""
    CyclicReferenceError

A cycle of variable references. `cells` holds the cells in the cycle and
`symbols` names the variables that loop back on each other.
"""
struct CyclicReferenceError <: Exception
    cells::Vector{Cell}
    symbols::Vector{Symbol}
end

"""
    MultipleDefinitionsError

Two active cells define the same global name. `cells` holds the conflicting
cells and `symbols` names the definitions they collide on.
"""
struct MultipleDefinitionsError <: Exception
    cells::Vector{Cell}
    symbols::Vector{Symbol}
end

"""
    LayerError

A `:calculation` cell reads a value that a `:summary` cell defines.
The summary layer never feeds calculation, so this cell cannot run. `cell` is
the offending cell and `symbols` are the summary values it reads.
"""
struct LayerError <: Exception
    cell::Cell
    symbols::Vector{Symbol}
end

"""
    SheetLayerError

A cell layer does not match its sheet kind. Calculation sheets hold `:calculation`
cells, and summary sheets hold `:summary` cells. `cell` is the offending cell
and `sheet_kind` is the sheet kind.
"""
struct SheetLayerError <: Exception
    cell::Cell
    sheet_kind::Symbol
end

"""
    SheetCycleError

Two sheets need each other's top-level values, so no `include` order can load
the module. `sheets` lists the cycle in cycle order, `cells` holds the cells
that create the cycle edges, and `symbols` names the shared values.
"""
struct SheetCycleError <: Exception
    sheets::Vector{String}
    cells::Vector{Cell}
    symbols::Vector{Symbol}
end

"""
    CellParseError

The cell code does not parse. `cell` is the broken cell and `message` is the
parser's complaint.
"""
struct CellParseError <: Exception
    cell::Cell
    message::String
end

"""
    MultipleExpressionsError

The cell holds more than one top-level expression. A cell is one unit of
re-evaluation, so it must hold one expression. `cell` is the offending cell.
"""
struct MultipleExpressionsError <: Exception
    cell::Cell
end

describe_cell(cell::Cell) = "cell $(cell.id) in sheet $(something(cell.sheet, "<none>"))"

function Base.showerror(io::IO, err::CyclicReferenceError)
    print(io, "Cyclic references among $(join(err.symbols, ", ")). ")
    print(io, "Cells: $(join((describe_cell(c) for c in err.cells), ", "))")
end

function Base.showerror(io::IO, err::MultipleDefinitionsError)
    print(io, "Multiple definitions of $(join(err.symbols, ", ")). ")
    print(io, "Cells: $(join((describe_cell(c) for c in err.cells), ", "))")
end

function Base.showerror(io::IO, err::LayerError)
    print(io, "Layer error. $(describe_cell(err.cell)) reads summary values ")
    print(io, "$(join(err.symbols, ", "))")
end

function Base.showerror(io::IO, err::SheetLayerError)
    print(io, "Sheet layer error. $(describe_cell(err.cell)) has layer ")
    print(io, "$(err.cell.layer), which is not allowed in a $(err.sheet_kind) sheet.")
end

function Base.showerror(io::IO, err::SheetCycleError)
    print(io, "Sheet cycle. Sheets $(join(err.sheets, ", ")) depend on each ")
    print(io, "other's top-level values $(join(err.symbols, ", ")). No include order can load them. ")
    print(io, "Cells: $(join((describe_cell(c) for c in err.cells), ", "))")
end

function Base.showerror(io::IO, err::CellParseError)
    print(io, "Syntax error. $(describe_cell(err.cell)): $(err.message)")
end

function Base.showerror(io::IO, err::MultipleExpressionsError)
    print(io, "A cell holds one expression. $(describe_cell(err.cell)) has more. ")
    print(io, "Split the statements into separate cells, join them with semicolons ")
    print(io, "on one line, or wrap them in begin ... end.")
end

"""
    sorted_cells(cells)

Order cells by UUID string so every report reads the same in each run.
"""
sorted_cells(cells) = sort!(collect(cells); by=c -> string(c.id))

sorted_symbols(symbols) = sort!(collect(symbols); by=String)

"""
    find_parse_error(expr)

Return the `ParseError` inside the output of `Meta.parseall`, or `nothing`.
The parser keeps the rest of a broken cell's statements, so the error can sit
at any depth.
"""
function find_parse_error(value::Expr)
    for arg in value.args
        if arg isa Base.Meta.ParseError
            return arg
        elseif arg isa Expr
            found = find_parse_error(arg)
            found === nothing || return found
        end
    end
    return nothing
end
find_parse_error(::Any) = nothing

"""
    top_level_expression_count(expr)

The number of top-level expressions that `Meta.parseall` returned. Comments and
blank lines add `LineNumberNode` arguments and do not count.
"""
function top_level_expression_count(expr)
    expr isa Expr && expr.head === :toplevel || return 1
    return count(arg -> !(arg isa LineNumberNode), expr.args)
end

cell_filename(cell::Cell) = something(cell.sheet, "<cell>")

const MARKDOWN_MACRO_NAME = Symbol("@md_str")

function is_markdown_macro_name(name)
    name === MARKDOWN_MACRO_NAME && return true
    return name isa Expr && name.head === :. && length(name.args) == 2 &&
        name.args[1] === :Markdown && name.args[2] isa QuoteNode &&
        name.args[2].value === MARKDOWN_MACRO_NAME
end

"""
    expand_markdown_macros(expr)

Expand `@md_str` macros in one parsed expression for dependency analysis.
ExpressionExplorer ignores macro arguments, so the interpolated bindings in a
Markdown literal would be invisible without this step. Keep the original macro
call beside the expansion so macro references stay in the symbol state.
"""
function expand_markdown_macros(expr)
    expr isa Expr || return expr
    expr.head === :module && return expr
    if Meta.isexpr(expr, :macrocall) && is_markdown_macro_name(expr.args[1])
        expanded = try
            macroexpand(Markdown, expr; recursive=false)
        catch err
            err isa InterruptException && rethrow()
            return expr
        end
        expanded === expr && return expr
        return Expr(:block, expand_markdown_macros(expanded), expr)
    end
    changed = false
    args = Any[]
    for arg in expr.args
        next = arg isa Expr ? expand_markdown_macros(arg) : arg
        next === arg || (changed = true)
        push!(args, next)
    end
    return changed ? Expr(expr.head, args...) : expr
end

"""
    top_level_definitions(symstate)

The symbols a cell creates when its code runs: plain assignments plus the
names of function definitions. Symbols used only inside function bodies do
not exist at load time, so they stay out of the sheet include graph.
"""
function top_level_definitions(symstate::ExpressionExplorer.SymbolsState)::Set{Symbol}
    found = Set{Symbol}(symstate.assignments)
    for namesig in keys(symstate.funcdefs)
        push!(found, namesig.name.joined)
    end
    return found
end

function collect_macro_references!(found::Set{Symbol}, symstate::ExpressionExplorer.SymbolsState)
    for call in symstate.macrocalls
        push!(found, call.joined)
        push!(found, first(call.parts))
    end
    for body in values(symstate.funcdefs)
        collect_macro_references!(found, body)
    end
    return found
end

function collect_type_param!(found::Set{Symbol}, param, bound::Set{Symbol}, local_bound::Set{Symbol})
    if param isa Symbol
        push!(local_bound, param)
    elseif param isa Expr && param.head in (:<:, :>:) && length(param.args) == 2
        param.args[1] isa Symbol && push!(local_bound, param.args[1])
        collect_type_expr!(found, param.args[2], bound)
    elseif param isa Expr && param.head === :comparison && length(param.args) == 5
        param.args[3] isa Symbol && push!(local_bound, param.args[3])
        collect_type_expr!(found, param.args[1], bound)
        collect_type_expr!(found, param.args[5], bound)
    end
    return local_bound
end

function collect_type_expr!(found::Set{Symbol}, expr, bound::Set{Symbol})
    if expr isa Symbol
        expr in bound || push!(found, expr)
    elseif expr isa Expr
        if expr.head === :.
            !isempty(expr.args) && collect_type_expr!(found, expr.args[1], bound)
        elseif expr.head === :where && !isempty(expr.args)
            local_bound = copy(bound)
            for param in expr.args[2:end]
                collect_type_param!(found, param, local_bound, local_bound)
            end
            collect_type_expr!(found, expr.args[1], local_bound)
        elseif expr.head in (:curly, :call, :tuple, :ref, :<:, :>:, :..., :braces)
            for arg in expr.args
                collect_type_expr!(found, arg, bound)
            end
        end
    end
    return found
end

function collect_type_header!(found::Set{Symbol}, header, bound::Set{Symbol})
    local_bound = copy(bound)
    name_part = header
    super_part = nothing
    if header isa Expr && header.head === :(<:) && length(header.args) == 2
        name_part = header.args[1]
        super_part = header.args[2]
    end
    if name_part isa Expr && name_part.head === :curly && length(name_part.args) >= 2
        for param in name_part.args[2:end]
            collect_type_param!(found, param, local_bound, local_bound)
        end
    end
    super_part === nothing || collect_type_expr!(found, super_part, local_bound)
    return local_bound
end

function collect_arg_type!(found::Set{Symbol}, arg, bound::Set{Symbol})
    arg isa Expr || return found
    if arg.head === :parameters
        for item in arg.args
            collect_arg_type!(found, item, bound)
        end
    elseif arg.head === :kw && !isempty(arg.args)
        # Default values evaluate at call time, so inspect only the parameter pattern.
        collect_arg_type!(found, arg.args[1], bound)
    elseif arg.head === :... && !isempty(arg.args)
        collect_arg_type!(found, arg.args[1], bound)
    elseif arg.head === :(::) && !isempty(arg.args)
        collect_type_expr!(found, last(arg.args), bound)
    end
    return found
end

function collect_signature_refs!(found::Set{Symbol}, sig, bound::Set{Symbol})
    local_bound = copy(bound)
    while sig isa Expr && sig.head === :where && !isempty(sig.args)
        for param in sig.args[2:end]
            collect_type_param!(found, param, local_bound, local_bound)
        end
        sig = sig.args[1]
    end
    # Return type annotations evaluate at call time, so strip them.
    if sig isa Expr && sig.head === :(::) && length(sig.args) == 2
        sig = sig.args[1]
    end
    if sig isa Expr && sig.head === :call && !isempty(sig.args)
        callee = sig.args[1]
        if callee isa Expr && callee.head === :(::) && !isempty(callee.args)
            collect_type_expr!(found, last(callee.args), local_bound)
        elseif callee isa Expr && callee.head === :. && !isempty(callee.args)
            collect_type_expr!(found, callee.args[1], local_bound)
        end
        for arg in sig.args[2:end]
            collect_arg_type!(found, arg, local_bound)
        end
    end
    return found
end

function collect_load_time_type_refs!(found::Set{Symbol}, expr)
    expr isa Expr || return found
    if expr.head in (:toplevel, :block, :const, :global)
        for arg in expr.args
            collect_load_time_type_refs!(found, arg)
        end
    elseif expr.head === :macrocall && length(expr.args) >= 3
        for arg in expr.args[3:end]
            collect_load_time_type_refs!(found, arg)
        end
    elseif expr.head === :abstract && !isempty(expr.args)
        collect_type_header!(found, expr.args[1], Set{Symbol}())
    elseif expr.head === :primitive && length(expr.args) == 2
        local_bound = collect_type_header!(found, expr.args[1], Set{Symbol}())
        collect_type_expr!(found, expr.args[2], local_bound)
    elseif expr.head === :struct && length(expr.args) == 3
        local_bound = collect_type_header!(found, expr.args[2], Set{Symbol}())
        body = expr.args[3]
        if body isa Expr && body.head === :block
            for stmt in body.args
                item = (stmt isa Expr && stmt.head === :const && !isempty(stmt.args)) ? stmt.args[1] : stmt
                if item isa Expr && item.head === :function && !isempty(item.args)
                    collect_signature_refs!(found, item.args[1], local_bound)
                elseif item isa Expr && item.head === :(=) && length(item.args) == 2
                    if is_function_signature(item.args[1])
                        collect_signature_refs!(found, item.args[1], local_bound)
                    elseif item.args[1] isa Expr && item.args[1].head === :(::) && !isempty(item.args[1].args)
                        collect_type_expr!(found, last(item.args[1].args), local_bound)
                    end
                elseif item isa Expr && item.head === :(::) && !isempty(item.args)
                    collect_type_expr!(found, last(item.args), local_bound)
                end
            end
        end
    elseif expr.head === :function && !isempty(expr.args)
        collect_signature_refs!(found, expr.args[1], Set{Symbol}())
    elseif expr.head === :(=) && length(expr.args) == 2 && is_function_signature(expr.args[1])
        collect_signature_refs!(found, expr.args[1], Set{Symbol}())
    end
    return found
end

"""
    top_level_references(symstate, expr, method_bodies)

The symbols the cell reads while its code loads: top-level variable reads,
top-level function calls, macro calls at any depth, type declaration headers
and field types, and method signature type annotations. Include the reads and
calls in function bodies that a top-level call can reach.
"""
function top_level_references(symstate::ExpressionExplorer.SymbolsState, expr::Expr,
    method_bodies::Dict{Symbol,Vector{ExpressionExplorer.SymbolsState}})::Set{Symbol}
    found = Set{Symbol}(symstate.references)
    calls = Symbol[call.joined for call in symstate.funccalls]
    visited = Set{Symbol}()
    while !isempty(calls)
        name = pop!(calls)
        name in visited && continue
        push!(visited, name)
        push!(found, name)
        for body in get(method_bodies, name, ())
            union!(found, body.references)
            append!(calls, (call.joined for call in body.funccalls))
        end
    end
    collect_macro_references!(found, symstate)
    collect_load_time_type_refs!(found, expr)
    return found
end

"""
    build_notebook_topology(active, parsed, nodes)

Wrap the per-cell reactive nodes in a `PlutoDependencyExplorer.NotebookTopology`
that spans every sheet. Only runnable cells appear: disabled cells and cells
with syntax errors cannot run, so they also define no values for plain Julia.
"""
function build_notebook_topology(active::Vector{Cell}, parsed::Dict{Cell,Expr}, nodes::Dict{Cell,ExpressionExplorer.ReactiveNode})
    node_dict = Dict{Cell,ExpressionExplorer.ReactiveNode}(cell => nodes[cell] for cell in active)
    code_dict = Dict{Cell,PlutoDependencyExplorer.ExprAnalysisCache}(
        cell => PlutoDependencyExplorer.ExprAnalysisCache(cell.code, parsed[cell])
        for cell in active
    )
    return PlutoDependencyExplorer.NotebookTopology{Cell}(;
        nodes=PlutoDependencyExplorer.ImmutableDefaultDict{Cell,ExpressionExplorer.ReactiveNode}(ExpressionExplorer.ReactiveNode, node_dict),
        codes=PlutoDependencyExplorer.ImmutableDefaultDict{Cell,PlutoDependencyExplorer.ExprAnalysisCache}(PlutoDependencyExplorer.ExprAnalysisCache, code_dict),
        cell_order=PlutoDependencyExplorer.ImmutableVector{Cell}(active),
    )
end

"""
    sheet_edges(runnable, parsed, symstates, known_sheets)

Return `(edge_symbols, edge_cells)` keyed by `from_sheet => to_sheet`. An edge
means the target sheet reads a value the source sheet creates at load time, so
the source must be included first. Edges inside one sheet do not constrain the
include order, so they are skipped.
"""
function sheet_edges(runnable::Vector{Cell}, parsed::Dict{Cell,Expr}, symstates::Dict{Cell,ExpressionExplorer.SymbolsState}, known_sheets::Set{String})
    definers = Dict{Symbol,Dict{String,Vector{Cell}}}()
    referencers = Dict{Symbol,Dict{String,Vector{Cell}}}()
    method_bodies = Dict{Symbol,Vector{ExpressionExplorer.SymbolsState}}()
    for cell in runnable, (signature, body) in symstates[cell].funcdefs
        push!(get!(method_bodies, signature.name.joined, ExpressionExplorer.SymbolsState[]), body)
    end
    for cell in runnable
        cell.sheet === nothing && continue
        for sym in top_level_definitions(symstates[cell])
            per_sym = get!(definers, sym, Dict{String,Vector{Cell}}())
            push!(get!(per_sym, cell.sheet, Cell[]), cell)
        end
        for sym in top_level_references(symstates[cell], parsed[cell], method_bodies)
            per_sym = get!(referencers, sym, Dict{String,Vector{Cell}}())
            push!(get!(per_sym, cell.sheet, Cell[]), cell)
        end
    end

    edge_symbols = Dict{Pair{String,String},Set{Symbol}}()
    edge_cells = Dict{Pair{String,String},Set{Cell}}()
    for sym in keys(referencers)
        haskey(definers, sym) || continue
        for (from_sheet, from_cells) in definers[sym]
            from_sheet in known_sheets || continue
            for (to_sheet, to_cells) in referencers[sym]
                to_sheet in known_sheets || continue
                from_sheet === to_sheet && continue
                key = from_sheet => to_sheet
                union!(get!(edge_symbols, key, Set{Symbol}()), (sym,))
                union!(get!(edge_cells, key, Set{Cell}()), from_cells)
                union!(edge_cells[key], to_cells)
            end
        end
    end
    return edge_symbols, edge_cells
end

"""
    find_sheet_cycle(adjacency, sheets, rank)

Depth-first search for one cycle in the sheet graph. Return the sheets of the
cycle in cycle order, or `nothing` when the graph is acyclic.
"""
function find_sheet_cycle(adjacency::Dict{String,Vector{String}}, sheets::Vector{String}, rank::Dict{String,Int})
    state = Dict{String,Int8}(sheet => 0 for sheet in sheets)
    path = String[]

    function visit(sheet::String)
        state[sheet] = 1
        push!(path, sheet)
        for next in get(adjacency, sheet, String[])
            if state[next] == 1
                start = findfirst(isequal(next), path)
                return path[start:end]
            elseif state[next] == 0
                found = visit(next)
                found === nothing || return found
            end
        end
        pop!(path)
        state[sheet] = 2
        return nothing
    end

    for sheet in sort!(copy(sheets); by=s -> get(rank, s, typemax(Int)))
        found = visit(sheet)
        found === nothing || return found
    end
    return nothing
end

"""
    sort_sheets_included(adjacency, sheets, hint)

Kahn's algorithm for a valid `include` order. Ties follow `hint` so a project
that already saved a good order keeps it.
"""
function sort_sheets_included(adjacency::Dict{String,Vector{String}}, sheets::Vector{String}, hint::Vector{String})
    indegree = Dict{String,Int}(sheet => 0 for sheet in sheets)
    for tos in values(adjacency)
        for to in tos
            haskey(indegree, to) || continue
            indegree[to] += 1
        end
    end

    rank(sheet::String) = (at = findfirst(isequal(sheet), hint); at === nothing ? length(hint) + 1 : at)
    available = sort!([s for s in sheets if indegree[s] == 0]; by=rank)
    order = String[]
    while !isempty(available)
        current = popfirst!(available)
        push!(order, current)
        for next in get(adjacency, current, String[])
            haskey(indegree, next) || continue
            indegree[next] -= 1
            if indegree[next] == 0
                push!(available, next)
            end
        end
        sort!(available; by=rank)
    end
    return order
end

struct CellAnalysis
    code::String
    sheet::Union{Nothing,String}
    parsed::Any
    syntax_message::Union{Nothing,String}
    multiple_expressions::Bool
    symbols::Any
    node::Any
end

"""
    ProjectTopology

The static shape of a whole project: which cells run, in which order, what
each cell's status is, and which sheets must be included first.
`analysis_cache` holds the per-cell parse and dependency results so a later
analysis can reuse cells whose source did not change.
"""
struct ProjectTopology
    topology::PlutoDependencyExplorer.NotebookTopology
    execution_order::Vector{Cell}
    statuses::Dict{UUID,Symbol}
    diagnostics::Dict{UUID,Exception}
    include_order::Vector{String}
    analysis_cache::Dict{UUID,CellAnalysis}
end

function same_reactive_node(old::ExpressionExplorer.ReactiveNode,
    new::ExpressionExplorer.ReactiveNode)
    return old.references == new.references &&
           old.definitions == new.definitions &&
           old.soft_definitions == new.soft_definitions &&
           old.funcdefs_with_signatures == new.funcdefs_with_signatures &&
           old.funcdefs_without_signatures == new.funcdefs_without_signatures &&
           old.macrocalls == new.macrocalls
end

function same_usings_imports(old::ExpressionExplorer.UsingsImports,
    new::ExpressionExplorer.UsingsImports)
    return old.usings == new.usings &&
           old.usings_isglobal == new.usings_isglobal &&
           old.imports == new.imports &&
           old.imports_isglobal == new.imports_isglobal
end

function can_reuse_execution_order(previous::ProjectTopology,
    topology::PlutoDependencyExplorer.NotebookTopology,
    statuses::Dict{UUID,Symbol}, active::Vector{Cell}, sheets::Vector{String})
    isempty(previous.diagnostics) || return false
    previous.include_order == sheets || return false
    keys(previous.statuses) == keys(statuses) || return false
    all(id -> previous.statuses[id] == statuses[id], keys(statuses)) || return false
    old_cells = PlutoDependencyExplorer.all_cells(previous.topology)
    length(old_cells) == length(active) || return false

    for (old_cell, new_cell) in zip(old_cells, active)
        old_cell.id == new_cell.id || return false
        old_cell.sheet == new_cell.sheet || return false
        old_cell.layer == new_cell.layer || return false
        old_node = previous.topology.nodes[old_cell]
        new_node = topology.nodes[new_cell]
        same_reactive_node(old_node, new_node) || return false
        old_usings = previous.topology.codes[old_cell].module_usings_imports
        new_usings = topology.codes[new_cell].module_usings_imports
        same_usings_imports(old_usings, new_usings) || return false
    end
    return true
end

function schedule_cells!(topology, active, layer_errors, statuses, diagnostics)
    order_topology = PlutoDependencyExplorer.exclude_roots(topology, layer_errors)
    order = PlutoDependencyExplorer.topological_order(order_topology)

    # Turn per-cell reactivity errors into reported diagnostics. A cell
    # with a parse diagnostic keeps that diagnostic.
    for (cell, err) in order.errable
        haskey(diagnostics, cell.id) && continue
        statuses[cell.id] = :error
    end
    for (cell, err) in order.errable
        haskey(diagnostics, cell.id) && continue
        if err isa PlutoDependencyExplorer.CyclicReferenceError
            group = Cell[
                other for (other, other_err) in order.errable
                if other_err isa PlutoDependencyExplorer.CyclicReferenceError && other_err.syms == err.syms
            ]
            diagnostics[cell.id] = CyclicReferenceError(sorted_cells(group), sorted_symbols(err.syms))
        else
            assigners = PlutoDependencyExplorer.where_assigned(order_topology, cell)
            syms = PlutoDependencyExplorer.MultipleDefinitionsError(order_topology, cell, assigners).syms
            diagnostics[cell.id] = MultipleDefinitionsError(sorted_cells(assigners), sorted_symbols(syms))
        end
    end

    # Mark transitive dependents of failing cells as blocked across the full graph.
    queue = Cell[cell for cell in active if statuses[cell.id] === :error]
    while !isempty(queue)
        cell = pop!(queue)
        for dependent in PlutoDependencyExplorer.where_referenced(topology, cell)
            if get(statuses, dependent.id, :ok) === :ok
                statuses[dependent.id] = :blocked
                push!(queue, dependent)
            end
        end
    end

    return Cell[cell for cell in order.runnable if statuses[cell.id] === :ok]
end

"""
    analyze(cells; include_hint=nothing, previous=nothing)

Analyze cells without running them. The answer holds the execution order, the
per-cell status (`:ok`, `:error`, `:blocked`, `:disabled`), one diagnostic per
failing cell, and a valid sheet `include` order.

The analysis parses each cell with `Meta.parseall` and links cells by the
globals they define and read. It reports syntax errors, variable cycles,
duplicate definitions, layer violations, and blocked dependents. When sheets
depend on each other's top-level values, no include order exists, so this
throws `SheetCycleError`.

`include_hint` orders independent sheets; by default it follows first
appearance. When `previous` holds the last result, the analysis can reuse its
cell execution order if the cell dependency graph has not changed.
"""
function analyze(cells::AbstractVector{<:Cell}; include_hint::Union{Nothing,Vector{String}}=nothing, sheet_kinds::Union{Nothing,AbstractDict{String,Symbol}}=nothing, previous::Union{Nothing,ProjectTopology}=nothing, disabled_sheets::AbstractSet{String}=Set{String}())
    seen = Set{String}()
    appearance = String[]
    for cell in cells
        cell.sheet === nothing && continue
        cell.sheet in seen && continue
        push!(seen, cell.sheet)
        push!(appearance, cell.sheet)
    end
    hint = something(include_hint, appearance)
    sheets = copy(hint)
    known_sheets = Set(sheets)

    # Parse every cell. Syntax-error and disabled cells stay out of the
    # dependency graph: they define nothing, so dependents see plain-Julia
    # `UndefVarError` instead of a static link. A multi-expression cell parses,
    # so keep its definitions in the graph and block its dependents.
    parsed = Dict{Cell,Expr}()
    parse_errors = Dict{Cell,Exception}()
    symstates = Dict{Cell,ExpressionExplorer.SymbolsState}()
    nodes = Dict{Cell,ExpressionExplorer.ReactiveNode}()
    analysis_cache = Dict{UUID,CellAnalysis}()
    for cell in cells
        (cell.disabled || (cell.sheet !== nothing && cell.sheet in disabled_sheets)) && continue
        cached = previous === nothing ? nothing : get(previous.analysis_cache, cell.id, nothing)
        if cached !== nothing && cached.code == cell.code && cached.sheet == cell.sheet
            if cached.syntax_message !== nothing
                parse_errors[cell] = CellParseError(cell, cached.syntax_message)
            else
                parsed[cell] = cached.parsed
                cached.multiple_expressions &&
                    (parse_errors[cell] = MultipleExpressionsError(cell))
                symstates[cell] = cached.symbols
                nodes[cell] = cached.node
            end
            analysis_cache[cell.id] = cached
            continue
        end

        expr = Meta.parseall(cell.code; filename=cell_filename(cell))
        broken = find_parse_error(expr)
        if broken !== nothing
            message = sprint(showerror, broken)
            parse_errors[cell] = CellParseError(cell, message)
            analysis_cache[cell.id] = CellAnalysis(cell.code, cell.sheet, nothing,
                message, false, nothing, nothing)
            continue
        end
        parsed[cell] = expr
        multiple = top_level_expression_count(expr) > 1
        # The cell parses, so its definitions still block dependents. Keep it
        # in the graph but out of the run.
        multiple && (parse_errors[cell] = MultipleExpressionsError(cell))
        analysis_expr = doc_macro_definition(expr)
        analysis_expr = analysis_expr === nothing ? expr : analysis_expr
        symstate = ExpressionExplorer.compute_symbols_state(
            expand_markdown_macros(analysis_expr),
        )
        symstates[cell] = symstate
        node = ExpressionExplorer.ReactiveNode(symstate)
        nodes[cell] = node
        analysis_cache[cell.id] = CellAnalysis(cell.code, cell.sheet, expr,
            nothing, multiple, symstate, node)
    end

    statuses = Dict{UUID,Symbol}()
    diagnostics = Dict{UUID,Exception}()
    for cell in cells
        if cell.disabled || (cell.sheet !== nothing && cell.sheet in disabled_sheets)
            statuses[cell.id] = :disabled
        elseif haskey(parse_errors, cell)
            statuses[cell.id] = :error
            diagnostics[cell.id] = parse_errors[cell]
        else
            statuses[cell.id] = :ok
        end
    end

    active = Cell[cell for cell in cells
        if !cell.disabled && !(cell.sheet !== nothing && cell.sheet in disabled_sheets) &&
           haskey(parsed, cell)]
    topology = build_notebook_topology(active, parsed, nodes)

    # Check sheet-kind and layer rules before cycle detection so layer violations
    # report on the offending cell instead of turning into a variable cycle.
    layer_errors = Cell[]
    if sheet_kinds !== nothing
        for cell in active
            cell.sheet === nothing && continue
            kind = get(sheet_kinds, cell.sheet, nothing)
            kind === nothing && continue
            if !(cell.layer in allowed_layers(kind))
                statuses[cell.id] = :error
                diagnostics[cell.id] = SheetLayerError(cell, kind)
                push!(layer_errors, cell)
            end
        end
    end

    summary_values = Set{Symbol}()
    for cell in active
        cell.layer === :summary || continue
        haskey(diagnostics, cell.id) && continue
        node = nodes[cell]
        union!(summary_values, node.definitions, node.funcdefs_without_signatures)
    end
    for cell in active
        haskey(diagnostics, cell.id) && continue
        cell.layer === :calculation || continue
        bad = nodes[cell].references ∩ summary_values
        if !isempty(bad)
            statuses[cell.id] = :error
            diagnostics[cell.id] = LayerError(cell, sorted_symbols(bad))
            push!(layer_errors, cell)
        end
    end

    execution_order = if previous !== nothing && isempty(layer_errors) &&
                         can_reuse_execution_order(previous, topology, statuses, active, sheets)
        new_by_id = Dict{UUID,Cell}(cell.id => cell for cell in active)
        Cell[new_by_id[cell.id] for cell in previous.execution_order]
    else
        schedule_cells!(topology, active, layer_errors, statuses, diagnostics)
    end

    # A reference can move from a function body to load time without changing the cell graph.
    edge_symbols, edge_cells_map = sheet_edges(execution_order, parsed, symstates, known_sheets)
    adjacency = Dict{String,Vector{String}}()
    for (from_sheet, to_sheet) in keys(edge_symbols)
        list = get!(adjacency, from_sheet, String[])
        !(to_sheet in list) && push!(list, to_sheet)
    end
    rank_map = Dict{String,Int}(sheet => i for (i, sheet) in enumerate(hint))
    for tos in values(adjacency)
        sort!(tos; by=s -> get(rank_map, s, typemax(Int)))
    end
    cycle = find_sheet_cycle(adjacency, sheets, rank_map)
    if cycle !== nothing
        cycle_symbols = Set{Symbol}()
        cycle_cells = Set{Cell}()
        for at in eachindex(cycle)
            from_sheet = cycle[at]
            to_sheet = cycle[at == length(cycle) ? 1 : at + 1]
            key = from_sheet => to_sheet
            haskey(edge_symbols, key) || continue
            union!(cycle_symbols, edge_symbols[key])
            union!(cycle_cells, edge_cells_map[key])
        end
        throw(SheetCycleError(cycle, sorted_cells(cycle_cells), sorted_symbols(cycle_symbols)))
    end
    include_order = sort_sheets_included(adjacency, sheets, hint)

    return ProjectTopology(
        topology,
        execution_order,
        statuses,
        diagnostics,
        include_order,
        analysis_cache,
    )
end

function analyze(source::ProjectSource; previous::Union{Nothing,ProjectTopology}=nothing)
    sheet_kinds = Dict{String,Symbol}(sheet.name => sheet.kind for sheet in source.sheets)
    return analyze(
        reduce(vcat, (sheet.cells for sheet in source.sheets); init=Cell[]);
        include_hint=source.project.includes,
        sheet_kinds=sheet_kinds,
        previous=previous,
        disabled_sheets=source.project.disabled_sheets,
    )
end
