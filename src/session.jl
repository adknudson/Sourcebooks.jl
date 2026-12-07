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
    record_definitions!(s)

Record the globals that each active cell can define. Skip qualified methods
because they do not create bindings in the workspace. When multiple cells
define methods of one function, prefer a cell that ran successfully.
"""
function record_definitions!(s::Session)
    empty!(s.definitions)
    empty!(s.symbol_links)
    for cell in all_cells(s)
        names = Set{Symbol}()
        if haskey(s.topology.topology.nodes, cell)
            node = s.topology.topology.nodes[cell]
            union!(names, node.definitions)
            for method in node.funcdefs_with_signatures
                length(method.name.parts) == 1 && push!(names, method.name.joined)
            end
        end
        s.definitions[cell.id] = names
        for name in names
            linked = get!(s.symbol_links, name, cell.id)
            if s.statuses[linked] !== :ok && s.statuses[cell.id] === :ok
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
    evaluate_imports!(s)

Run the module-level `using` and `import` lines in the fresh workspace module.
Return `nothing` on success, or the exception that stopped the imports.
"""
function evaluate_imports!(s::Session)
    for line in s.project.imports
        try
            evaluate_source(s.workspace, line, project_path(s))
        catch err
            err isa InterruptException && rethrow()
            return err isa Exception ? err : ErrorException(sprint(showerror, err))
        end
    end
    return nothing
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
