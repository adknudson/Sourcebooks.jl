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

A `:define` or `:transform` cell reads a value that a `:present` cell defines.
Presentation never feeds calculation, so this cell cannot run. `cell` is the
offending cell and `symbols` are the present values it reads.
"""
struct LayerError <: Exception
    cell::Cell
    symbols::Vector{Symbol}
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
    print(io, "Layer error. $(describe_cell(err.cell)) reads present values ")
    print(io, "$(join(err.symbols, ", "))")
end

function Base.showerror(io::IO, err::SheetCycleError)
    print(io, "Sheet cycle. Sheets $(join(err.sheets, ", ")) depend on each ")
    print(io, "other's top-level values $(join(err.symbols, ", ")). No include order can load them. ")
    print(io, "Cells: $(join((describe_cell(c) for c in err.cells), ", "))")
end

function Base.showerror(io::IO, err::CellParseError)
    print(io, "Syntax error. $(describe_cell(err.cell)): $(err.message)")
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

cell_filename(cell::Cell) = something(cell.sheet, "<cell>")

"""
    top_level_definitions(symstate)

The symbols a cell creates when its code runs: plain assignments plus the
names of function definitions. Symbols used only inside function bodies do
not exist at load time, so they stay out of the sheet order graph.
"""
function top_level_definitions(symstate::ExpressionExplorer.SymbolsState)::Set{Symbol}
    found = Set{Symbol}(symstate.assignments)
    for namesig in keys(symstate.funcdefs)
        push!(found, namesig.name.joined)
    end
    return found
end

"""
    top_level_references(symstate)

The symbols the cell reads while its code runs: variable reads plus top-level
function calls. Body-only uses are deferred to call time and stay out.
"""
function top_level_references(symstate::ExpressionExplorer.SymbolsState)::Set{Symbol}
    found = Set{Symbol}(symstate.references)
    for call in symstate.funccalls
        push!(found, call.joined)
    end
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
    sheet_edges(active, symstates, sheets)

Return `(edge_symbols, edge_cells)` keyed by `from_sheet => to_sheet`. An edge
means the target sheet reads a value the source sheet creates at top level, so
the source must be included first. Edges inside one sheet do not constrain the
include order, so they are skipped.
"""
function sheet_edges(active::Vector{Cell}, symstates::Dict{Cell,ExpressionExplorer.SymbolsState}, known_sheets::Set{String})
    definers = Dict{Symbol,Dict{String,Vector{Cell}}}()
    referencers = Dict{Symbol,Dict{String,Vector{Cell}}}()
    for cell in active
        cell.sheet === nothing && continue
        for sym in top_level_definitions(symstates[cell])
            per_sym = get!(definers, sym, Dict{String,Vector{Cell}}())
            push!(get!(per_sym, cell.sheet, Cell[]), cell)
        end
        for sym in top_level_references(symstates[cell])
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

"""
    ProjectTopology

The static shape of a whole project: which cells run, in which order, what
each cell's status is, and which sheets must be included first.
"""
struct ProjectTopology
    topology::PlutoDependencyExplorer.NotebookTopology
    execution_order::Vector{Cell}
    statuses::Dict{UUID,Symbol}
    diagnostics::Dict{UUID,Exception}
    include_order::Vector{String}
    sheet_order::Vector{String}
end

"""
    analyze(cells; sheet_order=nothing, include_hint=nothing)

Analyze cells without running them. The answer holds the execution order, the
per-cell status (`:ok`, `:error`, `:blocked`, `:disabled`), one diagnostic per
failing cell, and a valid sheet `include` order.

The analysis parses each cell with `Meta.parseall` and links cells by the
globals they define and read. It reports syntax errors, variable cycles,
duplicate definitions, layer violations, and blocked dependents. When sheets
depend on each other's top-level values, no include order exists, so this
throws `SheetCycleError`.

`sheet_order` records the UI tab order; by default it follows first appearance.
`include_hint` orders independent sheets; by default it follows `sheet_order`.
"""
function analyze(cells::AbstractVector{<:Cell}; sheet_order::Union{Nothing,Vector{String}}=nothing, include_hint::Union{Nothing,Vector{String}}=nothing)
    seen = Set{String}()
    appearance = String[]
    for cell in cells
        cell.sheet === nothing && continue
        cell.sheet in seen && continue
        push!(seen, cell.sheet)
        push!(appearance, cell.sheet)
    end
    sheets = something(sheet_order, appearance)
    hint = something(include_hint, sheets)
    known_sheets = Set(sheets)

    # Parse every cell. Broken and disabled cells stay out of the dependency
    # graph: they define nothing, so dependents see plain-Julia `UndefVarError`
    # instead of a static link.
    parsed = Dict{Cell,Expr}()
    parse_messages = Dict{Cell,String}()
    for cell in cells
        cell.disabled && continue
        expr = Meta.parseall(cell.code; filename=cell_filename(cell))
        broken = find_parse_error(expr)
        if broken !== nothing
            parse_messages[cell] = sprint(showerror, broken)
        else
            parsed[cell] = expr
        end
    end

    statuses = Dict{UUID,Symbol}()
    diagnostics = Dict{UUID,Exception}()
    for cell in cells
        if cell.disabled
            statuses[cell.id] = :disabled
        elseif haskey(parse_messages, cell)
            statuses[cell.id] = :error
            diagnostics[cell.id] = CellParseError(cell, parse_messages[cell])
        else
            statuses[cell.id] = :ok
        end
    end

    active = Cell[cell for cell in cells if !cell.disabled && haskey(parsed, cell)]
    symstates = Dict{Cell,ExpressionExplorer.SymbolsState}(
        cell => ExpressionExplorer.compute_symbols_state(parsed[cell]) for cell in active
    )
    nodes = Dict{Cell,ExpressionExplorer.ReactiveNode}(
        cell => ExpressionExplorer.ReactiveNode(symstates[cell]) for cell in active
    )
    topology = build_notebook_topology(active, parsed, nodes)
    order = PlutoDependencyExplorer.topological_order(topology)

    # Turn Pluto's per-cell reactivity errors into reported diagnostics.
    for (cell, err) in order.errable
        statuses[cell.id] = :error
    end
    for (cell, err) in order.errable
        group = Cell[other for (other, other_err) in order.errable if other_err isa typeof(err) && other_err.syms == err.syms]
        diagnosis = if err isa PlutoDependencyExplorer.CyclicReferenceError
            CyclicReferenceError(sorted_cells(group), sorted_symbols(err.syms))
        else
            MultipleDefinitionsError(sorted_cells(group), sorted_symbols(err.syms))
        end
        for other in group
            diagnostics[other.id] = diagnosis
        end
    end

    # A define or transform cell may not read a value a present cell creates.
    present_values = Set{Symbol}()
    for cell in active
        cell.layer === :present || continue
        node = nodes[cell]
        union!(present_values, node.definitions, node.funcdefs_without_signatures, node.soft_definitions)
    end
    for cell in active
        !(cell.layer in (:define, :transform)) && continue
        get(statuses, cell.id, :ok) === :error && continue
        bad = nodes[cell].references ∩ present_values
        if !isempty(bad)
            statuses[cell.id] = :error
            diagnostics[cell.id] = LayerError(cell, sorted_symbols(bad))
        end
    end

    # Mark transitive dependents of failing cells as blocked.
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

    execution_order = Cell[cell for cell in order.runnable if statuses[cell.id] === :ok]

    # Sheets need an include order of their own, from top-level links only.
    edge_symbols, edge_cells_map = sheet_edges(active, symstates, known_sheets)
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
        sheets,
    )
end

analyze(source::ProjectSource) = analyze(
    reduce(vcat, (sheet.cells for sheet in source.sheets); init=Cell[]);
    sheet_order=source.project.sheet_order,
    include_hint=source.project.includes,
)
