"""
    SessionStats

Counters and timings for the work that the session did last. `cells_analyzed`
counts the cells the topology pass inspected, and `cells_evaluated` counts the
cells the session ran. Times are in seconds.
"""
mutable struct SessionStats
    cells_analyzed::Int
    cells_evaluated::Int
    topology_time::Float64
    evaluation_time::Float64
end

SessionStats() = SessionStats(0, 0, 0.0, 0.0)

function Base.copy(stats::SessionStats)
    return SessionStats(stats.cells_analyzed, stats.cells_evaluated,
        stats.topology_time, stats.evaluation_time)
end

"""
    CellInspection

A read-only snapshot of one cell. `status` is `:ok`, `:error`, `:blocked`, or
`:disabled`. `output` holds the cell result only when the status is `:ok`, and
`error` holds the failure only when the status is `:error`.
"""
struct CellInspection
    id::UUID
    sheet::Union{Nothing,String}
    layer::Symbol
    status::Symbol
    code::String
    definitions::Vector{Symbol}
    references::Vector{Symbol}
    output::Any
    error::Union{Nothing,Exception}
    runtime::Float64
end

"""
    SymbolInspection

A read-only snapshot of one global symbol that a cell defines. `value` and
`value_type` stay `nothing` unless the defining cell has status `:ok`.
"""
struct SymbolInspection
    name::Symbol
    cell::UUID
    sheet::Union{Nothing,String}
    layer::Symbol
    status::Symbol
    value::Any
    value_type::Union{Nothing,Type}
end

"""
    ProjectInspection

The result of `inspect(s)`. `status` is `:ready`, `:partial`, or `:invalid`.
`sheets` holds the UI tab order, `cells` follows sheet and display order,
`symbols` links each defined global to a cell. `diagnostics` lists the import
failure, if any, followed by one error per failing cell.
"""
struct ProjectInspection
    status::Symbol
    sheets::Vector{String}
    cells::Vector{CellInspection}
    symbols::Dict{Symbol,UUID}
    diagnostics::Vector{Exception}
    stats::SessionStats
end

"""
    ValueUnavailableError

A `value` request named a cell or symbol that has no value yet.
`target` is the requested cell UUID or symbol, `status` is the cell status, and
`detail` explains the failure.
"""
struct ValueUnavailableError <: Exception
    target::Union{UUID,Symbol}
    status::Symbol
    detail::String
end

function Base.showerror(io::IO, err::ValueUnavailableError)
    print(io, "No value for $(repr(err.target)): cell status is $(err.status). ")
    print(io, err.detail)
end

"""
    Session

A live Sourcebooks project. `workspace` is a fresh `Module` that holds the
module imports and every evaluated cell. `statuses`, `outputs`, `diagnostics`,
`definitions`, and `runtimes` are keyed by cell UUID. `symbol_links` maps each
global symbol to the cell that defines it.
"""
mutable struct Session
    root::String
    project::ProjectFile
    sheets::Vector{SheetFile}
    topology::ProjectTopology
    workspace::Module
    cells::Dict{UUID,Cell}
    statuses::Dict{UUID,Symbol}
    outputs::Dict{UUID,Any}
    diagnostics::Dict{UUID,Exception}
    definitions::Dict{UUID,Set{Symbol}}
    runtimes::Dict{UUID,Float64}
    symbol_links::Dict{Symbol,UUID}
    import_error::Union{Nothing,Exception}
    stats::SessionStats
end

"""
    all_cells(s)

Every cell in the session, in sheet include order.
"""
all_cells(s::Session) = reduce(vcat, (sheet.cells for sheet in s.sheets); init=Cell[])

"""
    sheet_by_name(s)

Map each sheet file name to its `SheetFile`.
"""
sheet_by_name(s::Session) = Dict(sheet.name => sheet for sheet in s.sheets)

"""
    ordered_cells(s)

Every cell in UI order: sheet tab order first, then cell display order inside
each sheet.
"""
function ordered_cells(s::Session)
    sheets = sheet_by_name(s)
    ordered = Cell[]
    for name in s.project.sheet_order
        sheet = get(sheets, name, nothing)
        sheet === nothing && continue
        cells = Dict(cell.id => cell for cell in sheet.cells)
        for id in sheet.display_order
            haskey(cells, id) && push!(ordered, cells[id])
        end
    end
    return ordered
end

"""
    get_cell(s, id)

Return the cell with this UUID, or throw `KeyError`.
"""
function get_cell(s::Session, id::UUID)
    return get(s.cells, id) do
        throw(KeyError(id))
    end
end

project_path(s::Session) = joinpath(s.root, "src", s.project.name * ".jl")

"""
    cell_path(s, cell)

The file name used to parse and evaluate one cell. `@__FILE__` and `@__DIR__`
then match a standard `include` of the sheet file.
"""
function cell_path(s::Session, cell::Cell)
    sheet = something(cell.sheet, s.project.name * ".jl")
    return joinpath(s.root, "src", sheet)
end

"""
    project_status(s)

Return `:ready` when every runnable cell is `:ok`, `:partial` when at least one
runnable cell is `:ok` and another failed, and `:invalid` when no runnable cell
succeeded or the module imports failed. Disabled cells do not count either way.
"""
function project_status(s::Session)
    s.import_error === nothing || return :invalid

    runnable = Cell[cell for cell in all_cells(s) if !cell.disabled]
    isempty(runnable) && return :ready

    ok_count = count(cell -> get(s.statuses, cell.id, :error) === :ok, runnable)
    ok_count == length(runnable) && return :ready
    ok_count == 0 && return :invalid
    return :partial
end

"""
    collect_definitions(sheets, topology)

Return the globals that each cell can define, keyed by cell UUID. Skip
qualified methods because they do not create bindings in the workspace.
"""
function collect_definitions(sheets::Vector{SheetFile}, topology::ProjectTopology)
    definitions = Dict{UUID,Set{Symbol}}()
    for sheet in sheets, cell in sheet.cells
        names = Set{Symbol}()
        if haskey(topology.topology.nodes, cell)
            node = topology.topology.nodes[cell]
            union!(names, node.definitions)
            for method in node.funcdefs_with_signatures
                length(method.name.parts) == 1 && push!(names, method.name.joined)
            end
        end
        definitions[cell.id] = names
    end
    return definitions
end

"""
    record_definitions!(s)

Record the globals that each active cell can define. When multiple cells
define methods of one function, prefer a cell that ran successfully.
"""
function record_definitions!(s::Session)
    s.definitions = collect_definitions(s.sheets, s.topology)
    empty!(s.symbol_links)
    for sheet in s.sheets, cell in sheet.cells
        for name in s.definitions[cell.id]
            linked = get!(s.symbol_links, name, cell.id)
            if get(s.statuses, linked, :error) !== :ok && get(s.statuses, cell.id, :error) === :ok
                s.symbol_links[name] = cell.id
            end
        end
    end
    return s
end

function new_workspace(name::String)
    workspace = Module(Symbol(name))
    Core.eval(workspace, quote
        eval(expr) = Core.eval($workspace, expr)
        include(path) = Base.include($workspace, path)
        include(mapexpr::Function, path) = Base.include(mapexpr, $workspace, path)
    end)
    return workspace
end

function evaluate_source(workspace::Module, code::String, path::String)
    expr = Meta.parseall(code; filename=path)
    # Base.include uses this task-local path to resolve relative includes.
    return task_local_storage(:SOURCE_PATH, path) do
        Base.invokelatest(Core.eval, workspace, expr)
    end
end

"""
    block_downstream!(s, cell, blocked)

Add every transitive dependent of a failed cell to `blocked`. The evaluator
then marks those cells `:blocked` instead of running them.
"""
function block_downstream!(s::Session, cell::Cell, blocked::Set{UUID})
    queue = Cell[cell]
    while !isempty(queue)
        current = pop!(queue)
        for dependent in PlutoDependencyExplorer.where_referenced(s.topology.topology, current)
            dependent.id in blocked && continue
            push!(blocked, dependent.id)
            push!(queue, dependent)
        end
    end
    return blocked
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

"""
    evaluate_imports!(s)

Run the module-level `using` and `import` lines in the session workspace.
"""
function evaluate_imports!(s::Session)
    return evaluate_import_lines(s.workspace, s.project.imports, project_path(s))
end

"""
    evaluate_cells!(s)

Run every runnable cell in topological order. A cell that throws is marked
`:error`, and its transitive dependents are marked `:blocked`. Independent
cells still run.
"""
function evaluate_cells!(s::Session)
    blocked = Set{UUID}()
    for cell in s.topology.execution_order
        if cell.id in blocked
            s.statuses[cell.id] = :blocked
            continue
        end

        s.stats.cells_evaluated += 1
        started = time_ns()
        failure = nothing
        output = nothing
        try
            output = evaluate_source(s.workspace, cell.code, cell_path(s, cell))
        catch err
            err isa InterruptException && rethrow()
            failure = err isa Exception ? err : ErrorException(sprint(showerror, err))
        end
        s.runtimes[cell.id] = (time_ns() - started) / 1e9

        if failure === nothing
            s.statuses[cell.id] = :ok
            s.outputs[cell.id] = output
        else
            s.statuses[cell.id] = :error
            s.diagnostics[cell.id] = failure
            block_downstream!(s, cell, blocked)
        end
    end
    return s
end

function index_project_cells(sheets::Vector{SheetFile})
    cells = Dict{UUID,Cell}()
    for sheet in sheets, cell in sheet.cells
        haskey(cells, cell.id) && throw(ArgumentError(
            "Duplicate cell UUID $(cell.id) in sheet $(repr(sheet.name)).",
        ))
        cells[cell.id] = cell
    end
    return cells
end

"""
    open_project(source)

Open a parsed project. The function analyzes the topology, creates a fresh
workspace module, runs the module imports, and then runs the runnable cells in
topological order. Static errors from the analysis stay in place, and runtime
errors block only their dependents.
"""
function open_project(source::ProjectSource)
    cells = index_project_cells(source.sheets)
    topology_started = time_ns()
    topology = analyze(source)
    topology_time = (time_ns() - topology_started) / 1e9
    return evaluate_project(source, cells, topology, topology_time)
end

function evaluate_project(source::ProjectSource, cells::Dict{UUID,Cell},
    topology::ProjectTopology, topology_time::Float64)
    stats = SessionStats()
    stats.cells_analyzed = length(cells)
    stats.topology_time = topology_time

    session = Session(
        source.root,
        source.project,
        source.sheets,
        topology,
        new_workspace(source.project.name),
        cells,
        copy(topology.statuses),
        Dict{UUID,Any}(),
        copy(topology.diagnostics),
        Dict{UUID,Set{Symbol}}(),
        Dict{UUID,Float64}(),
        Dict{Symbol,UUID}(),
        nothing,
        stats,
    )
    evaluation_started = time_ns()
    session.import_error = evaluate_imports!(session)
    if session.import_error !== nothing
        for (id, status) in topology.statuses
            status === :ok && (session.statuses[id] = :blocked)
        end
    else
        evaluate_cells!(session)
    end
    stats.evaluation_time = (time_ns() - evaluation_started) / 1e9
    record_definitions!(session)

    return session
end

"""
    open_project(root)

Read and open the Sourcebooks package at `root`. This runs the project once.
"""
open_project(root::AbstractString) = open_project(read_project_files(root))

"""
    normalize_sheet_name(name)

Return a sheet file name with the `.jl` extension.
"""
function normalize_sheet_name(name::AbstractString)
    text = String(name)
    isempty(text) && throw(ArgumentError("sheet name cannot be empty"))
    return endswith(text, ".jl") ? text : text * ".jl"
end

function validate_new_sheet_name(name::String)
    components = split(name, '/')
    if !endswith(name, ".jl") || isabspath(name) ||
       any(part -> isempty(part) || part in (".", "..") || part != strip(part), components) ||
       any(c -> iscntrl(c) || c in ('\\', '"', '$', ':'), name)
        throw(ArgumentError("Invalid sheet path $(repr(name)). Use a relative .jl path under src/."))
    end
end

function is_import_expression(expr)
    expr isa Expr || return false
    expr.head in (:using, :import) && return true
    return expr.head === :toplevel &&
        all(arg -> arg isa LineNumberNode || is_import_expression(arg), expr.args)
end

function create_project_files(files::Vector{Pair{String,String}}, root::String)
    paths = Set(first.(files))
    length(paths) == length(files) || throw(ArgumentError("Project files share a path."))
    for (path, _) in files
        if ispath(path) || islink(path)
            throw(ArgumentError("Project file already exists at $path."))
        end
        parent = dirname(path)
        while parent != root
            if parent in paths || islink(parent) || (ispath(parent) && !isdir(parent))
                throw(ArgumentError("Cannot create a project file under $parent."))
            end
            parent = dirname(parent)
        end
    end

    created = String[]
    try
        for (path, text) in files
            mkpath(dirname(path))
            file = Base.Filesystem.open(path, Base.JL_O_WRONLY | Base.JL_O_CREAT | Base.JL_O_EXCL, 0o666)
            push!(created, path)
            try
                write(file, text)
            finally
                close(file)
            end
        end
    catch
        for path in created
            rm(path; force=true)
        end
        rethrow()
    end
end

function initial_project_files(source::ProjectSource, topology::ProjectTopology)
    project = ProjectFile(source.project.name;
        imports=source.project.imports,
        includes=topology.include_order,
        sheet_order=source.project.sheet_order,
    )
    src = joinpath(source.root, "src")
    files = Pair{String,String}[joinpath(src, project.name * ".jl") => format_project(project)]
    ranks = Dict(cell.id => rank for (rank, cell) in enumerate(topology.execution_order))
    commented = Set(id for (id, status) in topology.statuses if status in (:error, :blocked))
    sheets_by_name = Dict(sheet.name => sheet for sheet in source.sheets)
    sheets = SheetFile[sheets_by_name[name] for name in project.includes]
    for sheet in sheets
        sort!(sheet.cells; by=cell -> get(ranks, cell.id, typemax(Int)))
        push!(files, joinpath(src, sheet.name) => format_sheet(sheet; commented))
    end
    return ProjectSource(source.root, project, sheets), files
end

"""
    new_project(root; name, imports=String[], sheets=["main.jl"])

Create a new Sourcebooks package at `root` and open it. `imports` holds the
module-level `using` and `import` lines. `sheets` holds sheet file names, with
or without the `.jl` extension, or ready-made `SheetFile` values. The function
writes `Project.toml` and `src/`, then returns the live `Session`. New metadata
lists dependencies for imports that Julia can find in the caller's environment.

The function keeps existing `Project.toml` metadata if the name matches. It
refuses to overwrite the project entry file or any sheet file.
"""
function new_project(root::AbstractString; name::AbstractString, imports=String[],
    sheets=["main.jl"])
    project_name = String(name)
    declaration = Meta.parse("module $project_name\nend"; raise=false)
    (Base.isidentifier(project_name) && declaration isa Expr && declaration.head === :module &&
     declaration.args[2] === Symbol(project_name)) || throw(ArgumentError(
        "Invalid Julia module name $(repr(project_name)).",
    ))

    root = dirname(joinpath(abspath(root), "Project.toml"))
    sheet_files = SheetFile[]
    for sheet in sheets
        if sheet isa SheetFile
            push!(sheet_files, sheet)
        elseif sheet isa AbstractString
            push!(sheet_files, SheetFile(normalize_sheet_name(sheet)))
        else
            throw(ArgumentError("sheets must hold file names or SheetFile values"))
        end
    end

    import_lines = String[]
    dependencies = Dict{String,String}()
    for line in imports
        line isa AbstractString || throw(ArgumentError("imports must hold strings"))
        text = replace(strip(line), r"^(using|import)[ \t]+" => s"\1 ")
        expr = Meta.parseall(text)
        if any(c -> c in ('\n', '\r'), text) ||
           !(startswith(text, "using ") || startswith(text, "import ")) ||
           !is_import_expression(expr)
            throw(ArgumentError("Expected one line of using or import statements. Got $(repr(line))."))
        end
        push!(import_lines, text)
        imports_found = ExpressionExplorer.compute_usings_imports(expr)
        for package in ExpressionExplorer.external_package_names(imports_found)
            dependency = Base.identify_package(String(package))
            dependency === nothing && continue
            dependency.uuid === nothing && continue
            dependencies[dependency.name] = string(dependency.uuid)
        end
    end

    names = [sheet.name for sheet in sheet_files]
    length(unique(names)) == length(names) || throw(ArgumentError(
        "sheet names must be unique",
    ))
    for (index, sheet) in enumerate(sheet_files)
        validate_new_sheet_name(sheet.name)
        sheet_files[index] = parse_sheet(format_sheet(sheet); name=sheet.name)
    end

    project = ProjectFile(project_name;
        imports=import_lines,
        includes=names,
        sheet_order=names,
    )
    source = ProjectSource(root, project, sheet_files)
    cells = index_project_cells(source.sheets)
    topology_started = time_ns()
    topology = analyze(source)
    topology_time = (time_ns() - topology_started) / 1e9
    saved_source, files = initial_project_files(source, topology)

    project_toml = joinpath(root, "Project.toml")
    if isfile(project_toml)
        get(TOML.parsefile(project_toml), "name", nothing) == project_name || throw(ArgumentError(
            "The name in $project_toml does not match $(repr(project_name)).",
        ))
    else
        data = Dict{String,Any}(
            "name" => project_name,
            "uuid" => string(uuid4()),
            "version" => "0.1.0",
        )
        isempty(dependencies) || (data["deps"] = dependencies)
        push!(files, project_toml => sprint(io -> TOML.print(io, data; sorted=true)))
    end

    create_project_files(files, root)
    return evaluate_project(saved_source, cells, topology, topology_time)
end

"""
    normalize_import_lines(imports)

Validate and normalize module-level `using` and `import` lines.
"""
function normalize_import_lines(imports)
    import_lines = String[]
    for line in imports
        line isa AbstractString || throw(ArgumentError("imports must hold strings"))
        text = replace(strip(line), r"^(using|import)[ \t]+" => s"\1 ")
        expr = Meta.parseall(text)
        if any(c -> c in ('\n', '\r'), text) ||
           !(startswith(text, "using ") || startswith(text, "import ")) ||
           !is_import_expression(expr)
            throw(ArgumentError("Expected one line of using or import statements. Got $(repr(line))."))
        end
        push!(import_lines, text)
    end
    return import_lines
end

"""
    import_binding_names(line)

The names that one `using` or `import` line binds in the workspace. The
session uses this list to remove stale bindings when imports change.
"""
function import_binding_names(line::AbstractString)
    names = Set{Symbol}()
    collect_import_names!(names, Meta.parseall(line))
    return names
end

function collect_import_names!(names::Set{Symbol}, expr)
    expr isa Expr || return names
    if expr.head === :toplevel
        for arg in expr.args
            collect_import_names!(names, arg)
        end
    elseif expr.head in (:using, :import)
        for spec in expr.args
            collect_import_spec!(names, spec)
        end
    end
    return names
end

function collect_import_spec!(names::Set{Symbol}, spec)
    if spec isa Symbol
        push!(names, spec)
    elseif spec isa Expr
        if spec.head === :(:)
            for item in spec.args[2:end]
                collect_import_item!(names, item)
            end
        elseif spec.head === :.
            item = spec.args[end]
            if item isa QuoteNode && item.value isa Symbol
                push!(names, item.value)
            elseif item isa Symbol
                push!(names, item)
            end
        elseif spec.head === :as
            item = spec.args[end]
            item isa Symbol && push!(names, item)
        end
    end
    return names
end

function collect_import_item!(names::Set{Symbol}, item)
    if item isa Symbol
        push!(names, item)
    elseif item isa Expr && item.head === :as && !isempty(item.args)
        item.args[end] isa Symbol && push!(names, item.args[end])
    end
    return names
end

"""
    copy_cell(cell; kwargs...)

Copy one cell, replacing only the fields named in the keyword arguments.
"""
function copy_cell(cell::Cell;
    code::AbstractString=cell.code,
    sheet::Union{Nothing,AbstractString}=cell.sheet,
    layer::Union{Symbol,AbstractString}=cell.layer,
    folded::Bool=cell.folded,
    disabled::Bool=cell.disabled,
    metadata::AbstractDict=cell.metadata,
)
    return Cell(code; id=cell.id, sheet=sheet, layer=layer, folded=folded,
        disabled=disabled, metadata=metadata)
end

function project_with(project::ProjectFile; imports=project.imports,
    includes=project.includes, sheet_order=project.sheet_order)
    return ProjectFile(project.name; version=project.version, imports=imports,
        includes=includes, sheet_order=sheet_order)
end

"""
    sheet_index(s, name)

The position of one sheet file name in the session sheet list.
"""
function sheet_index(s::Session, name::AbstractString)
    index = findfirst(sheet -> sheet.name == name, s.sheets)
    index === nothing && throw(ArgumentError("Unknown sheet $(repr(name))."))
    return index
end

function same_sheet_cells(sheets::Vector{SheetFile}, name::AbstractString)
    index = findfirst(sheet -> sheet.name == name, sheets)
    index === nothing && throw(ArgumentError("Unknown sheet $(repr(name))."))
    return sheets[index]
end

function replace_sheet(sheets::Vector{SheetFile}, replacement::SheetFile)
    return SheetFile[
        sheet.name == replacement.name ? replacement : sheet
        for sheet in sheets
    ]
end

function changed_cell_ids(old_cells::Dict{UUID,Cell}, new_cells::Dict{UUID,Cell})
    changed = Set{UUID}()
    for (id, new_cell) in new_cells
        old_cell = get(old_cells, id, nothing)
        if old_cell === nothing ||
           old_cell.code != new_cell.code ||
           old_cell.layer != new_cell.layer ||
           old_cell.disabled != new_cell.disabled ||
           old_cell.sheet != new_cell.sheet
            push!(changed, id)
        end
    end
    for id in keys(old_cells)
        haskey(new_cells, id) || push!(changed, id)
    end
    return changed
end

function definers_by_symbol(definitions::Dict{UUID,Set{Symbol}})
    definers = Dict{Symbol,Set{UUID}}()
    for (id, names) in definitions, name in names
        push!(get!(definers, name, Set{UUID}()), id)
    end
    return definers
end

"""
    dependent_closure(topology, cells, seeds)

Add every cell that reads a value created by a seed cell, directly or through
another dependent cell.
"""
function dependent_closure(topology::ProjectTopology, cells::Dict{UUID,Cell},
    seeds::AbstractSet{UUID})
    affected = Set{UUID}(seeds)
    queue = UUID[id for id in seeds if haskey(cells, id)]
    while !isempty(queue)
        cell = cells[pop!(queue)]
        haskey(topology.topology.nodes, cell) || continue
        for dependent in PlutoDependencyExplorer.where_referenced(topology.topology, cell)
            dependent.id in affected && continue
            push!(affected, dependent.id)
            push!(queue, dependent.id)
        end
    end
    return affected
end

function upstream_failed(cell::Cell, topology::ProjectTopology,
    definers::Dict{Symbol,Set{UUID}}, statuses::Dict{UUID,Symbol})
    haskey(topology.topology.nodes, cell) || return false
    for reference in topology.topology.nodes[cell].references
        for definer in get(definers, reference, ())
            get(statuses, definer, :ok) in (:error, :blocked) && return true
        end
    end
    return false
end

"""
    block_downstream!(topology, statuses, cell)

Mark every transitive dependent of a failed cell as `:blocked`. The caller
already reran or skipped those cells in this action.
"""
function block_downstream!(topology::ProjectTopology, statuses::Dict{UUID,Symbol},
    cell::Cell)
    queue = Cell[cell]
    seen = Set{UUID}((cell.id,))
    while !isempty(queue)
        current = pop!(queue)
        haskey(topology.topology.nodes, current) || continue
        for dependent in PlutoDependencyExplorer.where_referenced(topology.topology, current)
            dependent.id in seen && continue
            push!(seen, dependent.id)
            get(statuses, dependent.id, :error) === :ok && (statuses[dependent.id] = :blocked)
            push!(queue, dependent)
        end
    end
    return statuses
end

function symbol_links_for(sheets::Vector{SheetFile},
    definitions::Dict{UUID,Set{Symbol}}, statuses::Dict{UUID,Symbol})
    links = Dict{Symbol,UUID}()
    for sheet in sheets, cell in sheet.cells
        for name in get(definitions, cell.id, Set{Symbol}())
            linked = get!(links, name, cell.id)
            if get(statuses, linked, :error) !== :ok &&
               get(statuses, cell.id, :error) === :ok
                links[name] = cell.id
            end
        end
    end
    return links
end

"""
    apply_change!(s; project, sheets, seeds, reimport, removed_bindings)

Analyze a candidate copy of the project, clear bindings that no longer exist,
and rerun only the edited cells and their dependents. The session keeps its old
shape when the analysis throws.
"""
function apply_change!(s::Session;
    project::ProjectFile=s.project,
    sheets::Vector{SheetFile}=s.sheets,
    seeds::AbstractSet{UUID}=Set{UUID}(),
    reimport::Bool=false,
    removed_bindings::AbstractSet{Symbol}=Set{Symbol}(),
    evaluate::Bool=true,
)
    old_cells = s.cells
    old_topology = s.topology
    old_statuses = copy(s.statuses)
    old_outputs = copy(s.outputs)
    old_diagnostics = copy(s.diagnostics)
    old_runtimes = copy(s.runtimes)
    old_definitions = Dict{UUID,Set{Symbol}}(
        id => copy(names) for (id, names) in s.definitions
    )

    new_cells = index_project_cells(sheets)
    source = ProjectSource(s.root, project, sheets)
    topology_started = time_ns()
    new_topology = analyze(source)
    topology_time = (time_ns() - topology_started) / 1e9
    final_project = project_with(project; includes=new_topology.include_order)
    validate_project_order(final_project, "<session>")
    sheets_by_name = sheet_by_name_from(sheets)
    ordered = SheetFile[sheets_by_name[name] for name in new_topology.include_order]

    new_definitions = collect_definitions(ordered, new_topology)
    changed = changed_cell_ids(old_cells, new_cells)
    affected_seeds = Set{UUID}(seeds)
    union!(affected_seeds, changed)

    # A cell that becomes runnable or blocked by a static rule needs a visit,
    # even when its own code did not change.
    for id in union(keys(old_topology.statuses), keys(new_topology.statuses))
        get(old_topology.statuses, id, nothing) == get(new_topology.statuses, id, nothing) ||
            push!(affected_seeds, id)
    end

    old_definers = definers_by_symbol(old_definitions)
    new_definers = definers_by_symbol(new_definitions)
    for name in union(keys(old_definers), keys(new_definers))
        olds = get(old_definers, name, Set{UUID}())
        news = get(new_definers, name, Set{UUID}())
        if olds != news || !isempty(intersect(olds, changed))
            if isdefined(s.workspace, name)
                Base.delete_binding(s.workspace, name)
            end
            union!(affected_seeds, news)
        end
    end
    for name in removed_bindings
        isdefined(s.workspace, name) && Base.delete_binding(s.workspace, name)
    end

    affected = dependent_closure(old_topology, old_cells, affected_seeds)
    union!(affected, dependent_closure(new_topology, new_cells, affected_seeds))

    statuses = Dict{UUID,Symbol}()
    outputs = Dict{UUID,Any}()
    diagnostics = Dict{UUID,Exception}()
    runtimes = Dict{UUID,Float64}()
    for (id, cell) in new_cells
        if id in affected || !haskey(old_statuses, id)
            status = get(new_topology.statuses, id, :error)
            statuses[id] = status
            if status === :error
                haskey(new_topology.diagnostics, id) &&
                    (diagnostics[id] = new_topology.diagnostics[id])
            end
        else
            statuses[id] = old_statuses[id]
            haskey(old_outputs, id) && (outputs[id] = old_outputs[id])
            haskey(old_diagnostics, id) && (diagnostics[id] = old_diagnostics[id])
            haskey(old_runtimes, id) && (runtimes[id] = old_runtimes[id])
        end
    end

    stats = SessionStats(length(new_cells), 0, topology_time, 0.0)
    evaluation_started = time_ns()
    import_error = s.import_error
    if reimport
        import_error = evaluate_import_lines(s.workspace, final_project.imports,
            joinpath(s.root, "src", final_project.name * ".jl"))
    end

    if import_error !== nothing
        for id in keys(new_cells)
            if get(statuses, id, :error) in (:ok, :blocked)
                statuses[id] = :blocked
                delete!(outputs, id)
                delete!(runtimes, id)
            end
        end
    elseif evaluate
        for cell in new_topology.execution_order
            id = cell.id
            id in affected || continue
            get(statuses, id, :error) === :ok || continue
            if upstream_failed(cell, new_topology, new_definers, statuses)
                statuses[id] = :blocked
                delete!(diagnostics, id)
                block_downstream!(new_topology, statuses, cell)
                continue
            end

            stats.cells_evaluated += 1
            started = time_ns()
            failure = nothing
            output = nothing
            try
                output = evaluate_source(s.workspace, cell.code, cell_path(s, cell))
            catch err
                err isa InterruptException && rethrow()
                failure = err isa Exception ? err : ErrorException(sprint(showerror, err))
            end
            runtimes[id] = (time_ns() - started) / 1e9

            if failure === nothing
                statuses[id] = :ok
                outputs[id] = output
            else
                statuses[id] = :error
                diagnostics[id] = failure
                delete!(outputs, id)
                block_downstream!(new_topology, statuses, cell)
            end
        end
    end
    stats.evaluation_time = (time_ns() - evaluation_started) / 1e9

    s.project = final_project
    s.sheets = ordered
    s.topology = new_topology
    s.cells = new_cells
    s.statuses = statuses
    s.outputs = outputs
    s.diagnostics = diagnostics
    s.definitions = new_definitions
    s.runtimes = runtimes
    s.symbol_links = symbol_links_for(ordered, new_definitions, statuses)
    s.import_error = import_error
    s.stats = stats

    return s
end

sheet_by_name_from(sheets::Vector{SheetFile}) =
    Dict{String,SheetFile}(sheet.name => sheet for sheet in sheets)

"""
    add_cell!(s, cell; sheet=cell.sheet, index=nothing)

Add one cell to a sheet. `index` places the cell in display order; the default
appends it. The new cell and its dependents run in topological order.
"""
function add_cell!(s::Session, cell::Cell;
    sheet::Union{Nothing,AbstractString}=cell.sheet,
    index::Union{Nothing,Integer}=nothing,
)
    target = if sheet === nothing
        isempty(s.project.sheet_order) ? nothing : first(s.project.sheet_order)
    else
        String(sheet)
    end
    target === nothing && throw(ArgumentError(
        "Choose a sheet for the new cell.",
    ))
    sheet_file = same_sheet_cells(s.sheets, target)
    haskey(s.cells, cell.id) && throw(ArgumentError(
        "Cell UUID $(cell.id) already exists.",
    ))

    new_cell = copy_cell(cell; sheet=target)
    cells = vcat(sheet_file.cells, Cell[new_cell])
    display_order = copy(sheet_file.display_order)
    position = index === nothing ? length(display_order) + 1 : Int(index)
    (1 <= position <= length(display_order) + 1) || throw(ArgumentError(
        "Cell index $position is outside the sheet display order.",
    ))
    insert!(display_order, position, new_cell.id)
    replacement = SheetFile(sheet_file.name; version=sheet_file.version,
        cells=cells, display_order=display_order)
    return apply_change!(s; sheets=replace_sheet(s.sheets, replacement),
        seeds=Set{UUID}((new_cell.id,)))
end

add_cell!(s::Session, sheet::AbstractString, cell::Cell; index=nothing) =
    add_cell!(s, cell; sheet=sheet, index=index)

add_cell!(s::Session, cell::Cell, sheet::AbstractString; index=nothing) =
    add_cell!(s, cell; sheet=sheet, index=index)

function add_cell!(s::Session, sheet::AbstractString, code::AbstractString;
    id::Union{UUID,AbstractString}=uuid4(),
    layer::Union{Symbol,AbstractString}=:transform,
    folded::Bool=false,
    disabled::Bool=false,
    metadata::AbstractDict=Dict{String,Any}(),
    index::Union{Nothing,Integer}=nothing,
)
    return add_cell!(s, Cell(code; id=id, sheet=sheet, layer=layer,
        folded=folded, disabled=disabled, metadata=metadata); index=index)
end

"""
    update_cell!(s, id; code, layer, folded, disabled, metadata, sheet)

Replace the named fields of one cell and rerun it with its dependents. Fields
left as `nothing` keep their current value. A folded or metadata-only change
runs no cells.
"""
function update_cell!(s::Session, id::UUID;
    code::Union{Nothing,AbstractString}=nothing,
    layer::Union{Nothing,Symbol,AbstractString}=nothing,
    folded::Union{Nothing,Bool}=nothing,
    disabled::Union{Nothing,Bool}=nothing,
    metadata::Union{Nothing,AbstractDict}=nothing,
    sheet::Union{Nothing,AbstractString}=nothing,
)
    cell = get_cell(s, id)
    new_cell = copy_cell(cell;
        code=something(code, cell.code),
        sheet=something(sheet, cell.sheet),
        layer=something(layer, cell.layer),
        folded=something(folded, cell.folded),
        disabled=something(disabled, cell.disabled),
        metadata=something(metadata, cell.metadata),
    )

    if new_cell.sheet != cell.sheet
        same_sheet_cells(s.sheets, something(new_cell.sheet, ""))
    end
    sheets = SheetFile[
        SheetFile(file.name; version=file.version,
            cells=Cell[other.id == id ? new_cell : other for other in file.cells],
            display_order=copy(file.display_order))
        for file in s.sheets
    ]
    return apply_change!(s; sheets=sheets)
end

update_cell!(s::Session, id::UUID, code::AbstractString; kwargs...) =
    update_cell!(s, id; code=code, kwargs...)

function update_cell!(s::Session, cell::Cell; kwargs...)
    return update_cell!(s, cell.id;
        code=cell.code,
        layer=cell.layer,
        folded=cell.folded,
        disabled=cell.disabled,
        metadata=cell.metadata,
        sheet=cell.sheet,
        kwargs...,
    )
end

function update_cell!(s::Session, id::UUID, cell::Cell; kwargs...)
    return update_cell!(s, id;
        code=cell.code,
        layer=cell.layer,
        folded=cell.folded,
        disabled=cell.disabled,
        metadata=cell.metadata,
        sheet=cell.sheet,
        kwargs...,
    )
end

"""
    delete_cell!(s, id)

Remove one cell from its sheet. The session clears bindings it no longer
defines, then reruns former dependents so a missing global fails cleanly.
"""
function delete_cell!(s::Session, id::UUID)
    get_cell(s, id)
    sheets = SheetFile[
        SheetFile(file.name; version=file.version,
            cells=Cell[cell for cell in file.cells if cell.id != id],
            display_order=UUID[other for other in file.display_order if other != id])
        for file in s.sheets
    ]
    return apply_change!(s; sheets=sheets, seeds=Set{UUID}((id,)))
end

delete_cell!(s::Session, cell::Cell) = delete_cell!(s, cell.id)

"""
    move_cell!(s, id, index; sheet=nothing)

Move one cell to a new display position. When `sheet` names another sheet, the
cell also changes sheet after the new sheet order is validated. Neither form
runs user code.
"""
function move_cell!(s::Session, id::UUID, index::Integer;
    sheet::Union{Nothing,AbstractString}=nothing,
)
    cell = get_cell(s, id)
    current_sheet = something(cell.sheet, length(s.sheets) == 1 ? s.sheets[1].name : nothing)
    current_sheet === nothing && throw(ArgumentError("Cell $(id) has no sheet."))
    target = sheet === nothing ? current_sheet : String(sheet)
    same_sheet_cells(s.sheets, target)

    if target == current_sheet
        file = same_sheet_cells(s.sheets, current_sheet)
        position = Int(index)
        (1 <= position <= length(file.display_order) + 1) || throw(ArgumentError(
            "Cell index $position is outside the sheet display order.",
        ))
        order = copy(file.display_order)
        old_position = findfirst(==(id), order)
        old_position === nothing && throw(ArgumentError("Cell $(id) is not in sheet $(current_sheet)."))
        deleteat!(order, old_position)
        insert!(order, min(position, length(order) + 1), id)
        replacement = SheetFile(file.name; version=file.version,
            cells=file.cells, display_order=order)
        s.sheets = replace_sheet(s.sheets, replacement)
        s.stats = SessionStats()
        return s
    end

    old_file = same_sheet_cells(s.sheets, current_sheet)
    new_file = same_sheet_cells(s.sheets, target)
    position = Int(index)
    (1 <= position <= length(new_file.display_order) + 1) || throw(ArgumentError(
        "Cell index $position is outside the sheet display order.",
    ))

    moved = copy_cell(cell; sheet=target)
    old_replacement = SheetFile(old_file.name; version=old_file.version,
        cells=Cell[other for other in old_file.cells if other.id != id],
        display_order=UUID[other for other in old_file.display_order if other != id])
    order = copy(new_file.display_order)
    insert!(order, position, id)
    new_replacement = SheetFile(new_file.name; version=new_file.version,
        cells=vcat(new_file.cells, Cell[moved]), display_order=order)
    sheets = replace_sheet(replace_sheet(s.sheets, old_replacement), new_replacement)
    return apply_move!(s, sheets)
end

move_cell!(s::Session, cell::Cell, index::Integer; sheet=nothing) =
    move_cell!(s, cell.id, index; sheet=sheet)

function apply_move!(s::Session, sheets::Vector{SheetFile})
    new_cells = index_project_cells(sheets)
    topology = analyze(ProjectSource(s.root, s.project, sheets))
    project = project_with(s.project; includes=topology.include_order)
    validate_project_order(project, "<session>")
    by_name = sheet_by_name_from(sheets)
    ordered = SheetFile[by_name[name] for name in topology.include_order]
    definitions = collect_definitions(ordered, topology)

    s.project = project
    s.sheets = ordered
    s.topology = topology
    s.cells = new_cells
    s.definitions = definitions
    s.symbol_links = symbol_links_for(ordered, definitions, s.statuses)
    s.stats = SessionStats()
    return s
end

"""
    set_disabled!(s, id, disabled=true)

Disable or enable one cell. Disabling clears the bindings that the cell no
longer defines and reruns former dependents. Enabling runs the cell again.
"""
function set_disabled!(s::Session, id::UUID, disabled::Bool=true)
    cell = get_cell(s, id)
    cell.disabled == disabled && return s
    new_cell = copy_cell(cell; disabled=disabled)
    sheets = SheetFile[
        SheetFile(file.name; version=file.version,
            cells=Cell[other.id == id ? new_cell : other for other in file.cells],
            display_order=copy(file.display_order))
        for file in s.sheets
    ]
    return apply_change!(s; sheets=sheets, seeds=Set{UUID}((id,)))
end

set_disabled!(s::Session, cell::Cell, disabled::Bool=true) =
    set_disabled!(s, cell.id, disabled)

"""
    set_folded!(s, id, folded=true)

Set the folded display state of one cell. This runs no user code.
"""
function set_folded!(s::Session, id::UUID, folded::Bool=true)
    cell = get_cell(s, id)
    cell.folded = folded
    s.stats = SessionStats()
    return s
end

set_folded!(s::Session, cell::Cell, folded::Bool=true) =
    set_folded!(s, cell.id, folded)

"""
    add_sheet!(s, sheet; index=nothing)

Add one sheet file to the project. `index` places the tab in the UI sheet order;
the default appends it. Cells in the new sheet run once.
"""
function add_sheet!(s::Session, sheet::SheetFile;
    index::Union{Nothing,Integer}=nothing,
)
    name = normalize_sheet_name(sheet.name)
    validate_new_sheet_name(name)
    any(file -> file.name == name, s.sheets) && throw(ArgumentError(
        "Sheet $(repr(name)) already exists.",
    ))

    cells = Cell[copy_cell(cell; sheet=name) for cell in sheet.cells]
    ids = Set{UUID}(cell.id for cell in cells)
    length(ids) == length(cells) || throw(ArgumentError("Sheet $(name) has duplicate cell UUIDs."))
    display_order = UUID[]
    for id in sheet.display_order
        id in ids && !(id in display_order) && push!(display_order, id)
    end
    for cell in cells
        cell.id in display_order || push!(display_order, cell.id)
    end
    new_sheet = SheetFile(name; version=sheet.version, cells=cells,
        display_order=display_order)

    order = copy(s.project.sheet_order)
    position = index === nothing ? length(order) + 1 : Int(index)
    (1 <= position <= length(order) + 1) || throw(ArgumentError(
        "Sheet index $position is outside the tab order.",
    ))
    insert!(order, position, name)
    project = project_with(s.project; includes=vcat(s.project.includes, String[name]),
        sheet_order=order)
    return apply_change!(s; project=project, sheets=vcat(s.sheets, SheetFile[new_sheet]),
        seeds=Set{UUID}(ids))
end

function add_sheet!(s::Session, name::AbstractString;
    cells=Cell[],
    version::AbstractString="0.20.0",
    index::Union{Nothing,Integer}=nothing,
)
    return add_sheet!(s, SheetFile(name; version=version, cells=cells); index=index)
end

add_sheet!(s::Session, name::AbstractString, cells::Vector{Cell}; kwargs...) =
    add_sheet!(s, name; cells=cells, kwargs...)

"""
    delete_sheet!(s, name)

Remove one sheet and its cells. Bindings that only those cells defined are
cleared, and cells in other sheets that read them fail cleanly.
"""
function delete_sheet!(s::Session, name::AbstractString)
    index = sheet_index(s, name)
    removed = s.sheets[index]
    sheets = SheetFile[file for file in s.sheets if file.name != name]
    order = String[file for file in s.project.sheet_order if file != name]
    project = project_with(s.project;
        includes=String[file for file in s.project.includes if file != name],
        sheet_order=order,
    )
    seeds = Set{UUID}(cell.id for cell in removed.cells)
    return apply_change!(s; project=project, sheets=sheets, seeds=seeds)
end

"""
    move_sheet!(s, name, index)

Move one sheet tab to a new position. This runs no user code.
"""
function move_sheet!(s::Session, name::AbstractString, index::Integer)
    order = copy(s.project.sheet_order)
    current = findfirst(==(name), order)
    current === nothing && throw(ArgumentError("Unknown sheet $(repr(name))."))
    position = Int(index)
    (1 <= position <= length(order) + 1) || throw(ArgumentError(
        "Sheet index $position is outside the tab order.",
    ))
    deleteat!(order, current)
    insert!(order, min(position, length(order) + 1), name)
    s.project = project_with(s.project; sheet_order=order)
    s.stats = SessionStats()
    return s
end

set_imports!(s::Session, imports::AbstractString) = set_imports!(s, [imports])

"""
    set_imports!(s, imports)

Replace the module-level `using` and `import` lines. New imports run in the
session workspace, and every runnable cell runs again because an import can
change any binding.
"""
function set_imports!(s::Session, imports)
    lines = normalize_import_lines(imports)
    lines == s.project.imports && return s

    old_names = Set{Symbol}()
    for line in s.project.imports
        union!(old_names, import_binding_names(line))
    end
    new_names = Set{Symbol}()
    for line in lines
        union!(new_names, import_binding_names(line))
    end
    removed = setdiff(old_names, new_names)
    # `using Package` also binds the exported names, so clear those as well.
    for name in collect(removed)
        isdefined(s.workspace, name) || continue
        value = getfield(s.workspace, name)
        value isa Module || continue
        for exported in names(value; all=false, imported=false)
            push!(removed, exported)
        end
    end
    project = project_with(s.project; imports=lines)
    return apply_change!(s; project=project, seeds=Set{UUID}(keys(s.cells)),
        reimport=true, removed_bindings=removed)
end

"""
    inspect(s)

Inspect the whole project: status, sheets, cell states, symbol links,
diagnostics, and stats.
"""
function inspect(s::Session)
    cells_in_order = ordered_cells(s)
    cells = CellInspection[inspect(s, cell.id) for cell in cells_in_order]

    diagnostics = Exception[]
    s.import_error === nothing || push!(diagnostics, s.import_error)
    for cell in cells_in_order
        haskey(s.diagnostics, cell.id) && push!(diagnostics, s.diagnostics[cell.id])
    end

    return ProjectInspection(
        project_status(s),
        copy(s.project.sheet_order),
        cells,
        copy(s.symbol_links),
        diagnostics,
        copy(s.stats),
    )
end

"""
    inspect(s, id::UUID)

Inspect one cell by UUID.
"""
function inspect(s::Session, id::UUID)
    cell = get_cell(s, id)
    status = get(s.statuses, id, :error)
    definitions = sorted_symbols(get(s.definitions, id, Set{Symbol}()))
    references = if haskey(s.topology.topology.nodes, cell)
        sorted_symbols(s.topology.topology.nodes[cell].references)
    else
        Symbol[]
    end

    return CellInspection(
        id,
        cell.sheet,
        cell.layer,
        status,
        cell.code,
        definitions,
        references,
        status === :ok ? get(s.outputs, id, nothing) : nothing,
        get(s.diagnostics, id, nothing),
        get(s.runtimes, id, 0.0),
    )
end

function workspace_binding(s::Session, name::Symbol)
    # The caller can still be in the world from before the session ran.
    return Base.invokelatest() do
        isdefined(s.workspace, name) || return (false, nothing)
        return (true, getfield(s.workspace, name))
    end
end

"""
    inspect(s, name::Symbol)

Inspect one defined global symbol.
"""
function inspect(s::Session, name::Symbol)
    id = get(s.symbol_links, name, nothing)
    id === nothing && throw(ArgumentError("symbol $(repr(name)) is not defined by any cell"))

    cell = get_cell(s, id)
    status = get(s.statuses, id, :error)
    has_value, symbol_value = status === :ok ? workspace_binding(s, name) : (false, nothing)

    return SymbolInspection(
        name,
        id,
        cell.sheet,
        cell.layer,
        status,
        symbol_value,
        has_value ? typeof(symbol_value) : nothing,
    )
end

"""
    status_detail(s, id)

A short explanation of a cell status for error messages.
"""
function status_detail(s::Session, id::UUID)
    cell = get_cell(s, id)
    where = cell.sheet === nothing ? "no sheet" : "sheet $(cell.sheet)"
    detail = "Cell $(id) in $(where) has status $(get(s.statuses, id, :error))."
    failure = get(s.diagnostics, id, nothing)
    failure === nothing || (detail *= " " * sprint(showerror, failure))
    if s.import_error !== nothing
        detail *= " Module imports failed: " * sprint(showerror, s.import_error)
    end
    return detail
end

"""
    value(s, id::UUID)

Return the result of one cell. Throw `ValueUnavailableError` unless the cell
status is `:ok`.
"""
function value(s::Session, id::UUID)
    get_cell(s, id)
    status = get(s.statuses, id, :error)
    status === :ok || throw(ValueUnavailableError(id, status, status_detail(s, id)))
    return s.outputs[id]
end

"""
    value(s, name::Symbol)

Return the value bound to one global symbol. Throw `ValueUnavailableError`
unless the defining cell status is `:ok`.
"""
function value(s::Session, name::Symbol)
    id = get(s.symbol_links, name, nothing)
    id === nothing && throw(ValueUnavailableError(
        name, :missing, "No cell defines $(repr(name)).",
    ))

    status = get(s.statuses, id, :error)
    status === :ok || throw(ValueUnavailableError(name, status, status_detail(s, id)))
    has_value, symbol_value = workspace_binding(s, name)
    has_value || throw(ValueUnavailableError(
        name, status, "Cell $(id) is :ok but the workspace has no binding for $(repr(name)).",
    ))
    return symbol_value
end

function Base.show(io::IO, s::Session)
    print(io, "Session(", s.project.name, ", ", project_status(s), ")")
end
