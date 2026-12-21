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

A read-only snapshot of one cell. `effect` is the declared `CellEffect`.
`status` is `:ok`, `:error`, `:blocked`, or `:disabled`. `output` holds the cell
result only when the status is `:ok`, and `error` holds the failure only when
the status is `:error`.
"""
struct CellInspection
    id::UUID
    sheet::Union{Nothing,String}
    layer::Symbol
    effect::CellEffect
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
`sheets` holds the sheet include order, `sheet_kinds` maps each sheet file name to
`:calculation` or `:summary`, `cells` follows sheet and display order, and
`symbols` links each defined global to a cell. `diagnostics` lists the import
failure, if any, followed by one error per failing cell.
"""
struct ProjectInspection
    status::Symbol
    sheets::Vector{String}
    sheet_kinds::Dict{String,Symbol}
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
module imports and every evaluated cell. `statuses`, `outputs`, `logs`,
`diagnostics`, `definitions`, and `runtimes` are keyed by cell UUID.
`symbol_links` maps each global symbol to the cell that defines it.
"""
mutable struct Session
    root::String
    project::ProjectFile
    sheets::Vector{SheetFile}
    topology::ProjectTopology
    workspace::Any
    cells::Dict{UUID,Cell}
    statuses::Dict{UUID,Symbol}
    outputs::Dict{UUID,Any}
    logs::Dict{UUID,Vector{CellLog}}
    diagnostics::Dict{UUID,Exception}
    definitions::Dict{UUID,Set{Symbol}}
    methods_by_cell::Dict{UUID,Set{Method}}
    runtimes::Dict{UUID,Float64}
    symbol_links::Dict{Symbol,UUID}
    import_error::Union{Nothing,Exception}
    stats::SessionStats
    saved_sheets::Set{String}
    saved_folders::Set{String}
    run_counter::Int
    output_runs::Dict{UUID,Int}
    backend::Any
    value_summaries::Dict{UUID,Vector{WorkspaceValue}}
end

is_remote(s::Session) = s.backend !== nothing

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
    ordered_sheet_names(s)

Every sheet file name in Sourcebooks order: the dependency include order, then
any sheet that is present but missing from the include list.
"""
function ordered_sheet_names(s::Session)
    by_name = sheet_by_name(s)
    names = String[]
    seen = Set{String}()
    for list in (s.topology.include_order, s.project.includes)
        for name in list
            haskey(by_name, name) && !(name in seen) || continue
            push!(names, name)
            push!(seen, name)
        end
    end
    for sheet in s.sheets
        sheet.name in seen && continue
        push!(names, sheet.name)
        push!(seen, sheet.name)
    end
    return names
end

"""
    ordered_cells(s)

Every cell in sheet include order, then cell display order inside each sheet.
"""
function ordered_cells(s::Session)
    sheets = sheet_by_name(s)
    ordered = Cell[]
    for name in ordered_sheet_names(s)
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

    runnable = Cell[cell for cell in all_cells(s) if !cell_disabled(s, cell)]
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
    return SourcebooksRunner.create_workspace_module(name; parent=@__MODULE__)
end

function evaluate_cell!(methods_by_cell::Dict{UUID,Set{Method}}, workspace::Module,
    topology::ProjectTopology, cell::Cell, path::String)
    node = topology.topology.nodes[cell]
    method_paths = Vector{Symbol}[
        Symbol[Symbol(part) for part in signature.name.parts]
        for signature in node.funcdefs_with_signatures
    ]
    result = SourcebooksRunner.run_cell!(workspace, methods_by_cell,
        cell.id, cell.code, path, method_paths)
    return result.output, result.failure, result.logs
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
    empty!(s.logs)
    for cell in s.topology.execution_order
        if cell.id in blocked
            s.statuses[cell.id] = :blocked
            continue
        end

        s.stats.cells_evaluated += 1
        started = time_ns()
        output, failure, logs = evaluate_cell!(s.methods_by_cell, s.workspace, s.topology,
            cell, cell_path(s, cell))
        s.logs[cell.id] = logs
        failure isa InterruptException && throw(failure)
        s.runtimes[cell.id] = (time_ns() - started) / 1e9

        if failure === nothing
            s.statuses[cell.id] = :ok
            s.outputs[cell.id] = output
            s.output_runs[cell.id] = (s.run_counter += 1)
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
        Dict{UUID,Vector{CellLog}}(),
        copy(topology.diagnostics),
        Dict{UUID,Set{Symbol}}(),
        Dict{UUID,Set{Method}}(),
        Dict{UUID,Float64}(),
        Dict{Symbol,UUID}(),
        nothing,
        stats,
        Set(source.project.includes),
        Set(source.project.folders),
        0,
        Dict{UUID,Int}(),
        nothing,
        Dict{UUID,Vector{WorkspaceValue}}(),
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
    restart!(s)

Replace the workspace and rerun every runnable cell in dependency order. The
topology does not change. The function does not re-read or write project files.
Static diagnostics stay in place, while runtime outputs, errors, method records,
and timings are cleared before the pass.
"""
function restart!(s::Session;
    on_progress::Union{Nothing,Function}=nothing,
    chunk_size::Int=typemax(Int),
)
    is_remote(s) && return apply_change!(s;
        project=s.project, sheets=s.sheets, reimport=true, on_progress, chunk_size)
    evaluation_started = time_ns()
    s.workspace = new_workspace(s.project.name)
    s.statuses = copy(s.topology.statuses)
    s.outputs = Dict{UUID,Any}()
    s.output_runs = Dict{UUID,Int}()
    s.value_summaries = Dict{UUID,Vector{WorkspaceValue}}()
    s.logs = Dict{UUID,Vector{CellLog}}()
    # Parse, layer, and cycle diagnostics still describe cells that do not run.
    s.diagnostics = copy(s.topology.diagnostics)
    s.methods_by_cell = Dict{UUID,Set{Method}}()
    s.runtimes = Dict{UUID,Float64}()
    s.symbol_links = Dict{Symbol,UUID}()
    s.stats.cells_evaluated = 0
    s.stats.evaluation_time = 0.0

    s.import_error = evaluate_imports!(s)
    if s.import_error !== nothing
        for (id, status) in s.topology.statuses
            status === :ok && (s.statuses[id] = :blocked)
        end
    else
        evaluate_cells!(s)
    end
    s.stats.evaluation_time = (time_ns() - evaluation_started) / 1e9
    record_definitions!(s)
    return s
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

function topological_project_source(source::ProjectSource, topology::ProjectTopology)
    project = project_with(source.project; includes=topology.include_order)
    ranks = Dict(cell.id => rank for (rank, cell) in enumerate(topology.execution_order))
    sheets_by_name = sheet_by_name_from(source.sheets)
    sheets = SheetFile[]
    for name in project.includes
        sheet = sheets_by_name[name]
        cells = sort(sheet.cells; by=cell -> get(ranks, cell.id, typemax(Int)))
        push!(sheets, SheetFile(name; version=sheet.version, kind=sheet.kind,
            metadata=sheet.metadata, cells, display_order=sheet.display_order))
    end
    return ProjectSource(source.root, project, sheets)
end

static_comment_ids(topology::ProjectTopology) =
    Set(id for (id, status) in topology.statuses if status in (:error, :blocked))

"""
    normalize_module_name(name)

Build a Julia module name from a project folder name. Trim the name, split on
whitespace and punctuation, capitalize the first letter of each word, and join
the words. `my workbook` becomes `MyWorkbook`, and `myWorkbook` becomes
`MyWorkbook` as well.

Reject an empty result, a bare Julia keyword such as `end`, `true`, or
`module`, a name that starts with a digit, and any result that is not a valid
Julia identifier.
"""
function normalize_module_name(name::AbstractString)
    text = String(name)
    words = split(strip(text), r"[^\w]+"; keepempty=false)
    isempty(words) && throw(ArgumentError(
        "Enter letters or digits to build a module name from $(repr(text)).",
    ))
    # Reject a bare keyword before capitalization turns it into an identifier
    # such as `End`.
    if length(words) == 1
        validate_module_name(String(words[1]); context="module name from $(repr(text))")
    end
    module_name = join(Iterators.map(word -> string(uppercasefirst(word)), words))
    validate_module_name(module_name; context="module name from $(repr(text))")
    return module_name
end

function is_valid_module_name(name::Union{AbstractString,Symbol})
    text = string(name)
    Base.isidentifier(text) || return false
    tokens = Base.JuliaSyntax.tokenize(text)
    return length(tokens) == 1 && Base.JuliaSyntax.kind(tokens[1]) == Base.JuliaSyntax.K"Identifier"
end

function validate_module_name(name::AbstractString; context="module name")
    is_valid_module_name(name) || throw(ArgumentError(
        "Invalid Julia $context $(repr(name)).",
    ))
    return name
end

const DEFAULT_GITIGNORE = """
# Local Sourcebooks UI state, per user and per machine.
.sourcebooks.user/

# Julia local preference files.
LocalPreferences.toml
JuliaLocalPreferences.toml

# Manifest.toml is committed on purpose. It pins package versions so a
# workbook reproduces the same values on every machine.
"""

"""
    new_project(root; name, imports=nothing)

Create a Sourcebooks package at `root` and return its live `Session`. The
project starts with one calculation sheet, `sheet1.jl`.

Every workbook can use `md"..."` without an import line. Markdown stays out of
the user imports. The saved package source includes the import, and
`Project.toml` lists Markdown as a dependency so plain Julia can load the
package. A package named `Markdown` uses a scoped import and needs no extra
dependency. Pass `imports` to choose the module's other `using` and `import`
lines. New metadata lists dependencies for imports that Julia can find in the
caller's environment.

When `Project.toml` already exists and its name matches, the function keeps its
metadata and adds the Markdown dependency when needed. The function does not
overwrite the entry file or `sheet1.jl`. The module name cannot be `sheet1` in
any letter case.

A new project gets a starter `.gitignore` unless the folder already has one. An
existing ignore file is never changed.
"""
function new_project(root::AbstractString; name::AbstractString, imports=nothing)
    project_name = validate_module_name(String(name))

    root = dirname(joinpath(abspath(root), "Project.toml"))
    sheet = SheetFile("sheet1.jl")
    lowercase(project_name) * ".jl" == sheet.name && throw(ArgumentError(
        "Module name $(repr(project_name)) conflicts with the starter sheet $(repr(sheet.name)). Choose a different module name.",
    ))

    project_toml = joinpath(root, "Project.toml")
    has_metadata = isfile(project_toml)
    imports === nothing && (imports = String[])
    import_lines = normalize_import_lines(imports)
    dependencies = Dict{String,String}()
    for line in import_lines
        imports_found = ExpressionExplorer.compute_usings_imports(Meta.parseall(line))
        for package in ExpressionExplorer.external_package_names(imports_found)
            dependency = Base.identify_package(String(package))
            dependency === nothing && continue
            dependency.uuid === nothing && continue
            dependencies[dependency.name] = string(dependency.uuid)
        end
    end
    project_name == "Markdown" || (dependencies["Markdown"] = MARKDOWN_STDLIB_UUID)

    project = ProjectFile(project_name;
        imports=import_lines,
        includes=[sheet.name],
    )
    source = ProjectSource(root, project, [sheet])
    cells = index_project_cells(source.sheets)
    topology_started = time_ns()
    topology = analyze(source)
    topology_time = (time_ns() - topology_started) / 1e9
    saved_source = topological_project_source(source, topology)
    files = project_file_contents(saved_source, root; commented=static_comment_ids(topology))

    updated_metadata = nothing
    if has_metadata
        get(TOML.parsefile(project_toml), "name", nothing) == project_name || throw(ArgumentError(
            "The name in $project_toml does not match $(repr(project_name)).",
        ))
        updated_metadata = project_text_with_markdown_dependency(
            read(project_toml, String), project_name)
    else
        data = Dict{String,Any}(
            "name" => project_name,
            "uuid" => string(uuid4()),
            "version" => "0.1.0",
        )
        isempty(dependencies) || (data["deps"] = dependencies)
        push!(files, project_toml => sprint(io -> TOML.print(io, data; sorted=true)))
    end

    gitignore = joinpath(root, ".gitignore")
    if !ispath(gitignore) && !islink(gitignore)
        push!(files, gitignore => DEFAULT_GITIGNORE)
    end

    create_project_files(files, root)
    updated_metadata === nothing || replace_files([project_toml => updated_metadata])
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
        is_automatic_markdown_import(text) && continue
        push!(import_lines, text)
    end
    return import_lines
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
    includes=project.includes, folders=project.folders,
    disabled_sheets=project.disabled_sheets)
    return ProjectFile(project.name; version=project.version, imports=imports,
        includes=includes, folders=folders, disabled_sheets=disabled_sheets)
end

sheet_disabled(s::Session, name::Union{Nothing,AbstractString}) =
    name !== nothing && String(name) in s.project.disabled_sheets
sheet_disabled(s::Session, sheet::SheetFile) = sheet_disabled(s, sheet.name)

cell_disabled(s::Session, cell::Cell) = cell.disabled || sheet_disabled(s, cell.sheet)

function ensure_sheet_enabled(s::Session, name::AbstractString)
    if String(name) in s.project.disabled_sheets
        throw(ArgumentError(
            "Sheet $(repr(String(name))) is disabled. Enable it before editing or running cells.",
        ))
    end
    return nothing
end

function ensure_cell_enabled(s::Session, id::UUID)
    cell = get_cell(s, id)
    ensure_sheet_enabled(s, containing_sheet(s, id).name)
    return cell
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

function clear_cell_docstrings!(workspace::Module,
    cells::AbstractDict{UUID,Cell}, affected::AbstractSet{UUID},
)
    Base.invokelatest() do
        for id in affected
            cell = get(cells, id, nothing)
            cell === nothing && continue
            SourcebooksRunner.clear_cell_docstring!(workspace, cell.code)
        end
    end
    return nothing
end

function clear_cell_bindings!(workspace::Module, definitions::Dict{UUID,Set{Symbol}},
    affected::Set{UUID})
    # The caller can predate the bindings installed by earlier cell evaluations.
    Base.invokelatest() do
        for (name, definers) in definers_by_symbol(definitions)
            if issubset(definers, affected) && isdefined(workspace, name) &&
               Base.binding_module(workspace, name) === workspace
                Base.delete_binding(workspace, name)
            end
        end
    end
end

"""
    apply_change!(s; project, sheets, seeds, reimport)

Plan a candidate copy of the project, update the workspace, and run only the
stale cells and their dependents. The session keeps its old shape when the
analysis throws.
"""
function apply_change!(s::Session;
    project::ProjectFile=s.project,
    sheets::Vector{SheetFile}=s.sheets,
    seeds::AbstractSet{UUID}=Set{UUID}(),
    reimport::Bool=false,
    on_progress::Union{Nothing,Function}=nothing,
    chunk_size::Int=typemax(Int),
)
    plan = plan_change(s; project, sheets, seeds, reimport)
    is_remote(s) && return apply_remote_change!(s, plan;
        on_progress, chunk_size)
    execution = plan.execution
    stats = plan.stats
    evaluation_started = time_ns()
    import_error = s.import_error
    workspace = s.workspace
    if execution.workspace === :replace
        workspace = new_workspace(plan.project.name)
        import_error = evaluate_import_lines(workspace, plan.project.imports,
            joinpath(s.root, "src", plan.project.name * ".jl"))
    elseif execution.workspace === :reuse
        clear_cell_docstrings!(workspace, s.cells, execution.clear_docstrings)
        clear_symbols!(workspace, execution.clear_symbols)
    end
    methods_by_cell = copy(s.methods_by_cell)
    clear_cell_methods!(methods_by_cell, execution.clear_methods)

    statuses = plan.statuses
    outputs = plan.outputs
    output_runs = plan.output_runs
    logs = plan.logs
    diagnostics = plan.diagnostics
    runtimes = plan.runtimes
    blocked = copy(plan.blocked)
    interrupted = nothing
    if import_error !== nothing
        for id in keys(plan.cells)
            if get(statuses, id, :error) in (:ok, :blocked)
                statuses[id] = :blocked
                delete!(outputs, id)
                delete!(output_runs, id)
                delete!(runtimes, id)
            end
        end
    else
        failed_runs = Set{UUID}()
        for cell in execution.rerun
            id = cell.id
            get(statuses, id, :error) === :ok || continue
            if id in blocked || interrupted !== nothing
                statuses[id] = :blocked
                continue
            end

            stats.cells_evaluated += 1
            started = time_ns()
            output, failure, cell_logs = evaluate_cell!(methods_by_cell, workspace, plan.topology,
                cell, cell_path(s, cell))
            logs[id] = cell_logs
            runtimes[id] = (time_ns() - started) / 1e9

            if failure === nothing
                statuses[id] = :ok
                outputs[id] = output
                output_runs[id] = (s.run_counter += 1)
            else
                statuses[id] = :error
                diagnostics[id] = failure
                push!(failed_runs, id)
                block_downstream!(plan.topology, statuses, cell)
                failure isa InterruptException && (interrupted = failure)
            end
        end
        for id in plan.affected
            if get(statuses, id, :error) === :blocked && haskey(outputs, id)
                delete!(outputs, id)
                delete!(output_runs, id)
                delete!(runtimes, id)
                push!(failed_runs, id)
            end
        end
        if !isempty(failed_runs)
            # A failed assignment can expose the old value after Julia restores the binding.
            clear_cell_bindings!(workspace, plan.definitions, failed_runs)
            clear_cell_methods!(methods_by_cell, failed_runs)
        end
    end
    stats.evaluation_time = (time_ns() - evaluation_started) / 1e9

    s.project = plan.project
    s.sheets = plan.sheets
    s.topology = plan.topology
    s.workspace = workspace
    s.cells = plan.cells
    s.statuses = statuses
    s.outputs = outputs
    s.output_runs = output_runs
    s.value_summaries = plan.value_summaries
    s.logs = logs
    s.diagnostics = diagnostics
    s.definitions = plan.definitions
    s.methods_by_cell = methods_by_cell
    s.runtimes = runtimes
    s.symbol_links = symbol_links_for(plan.sheets, plan.definitions, statuses)
    s.import_error = import_error
    s.stats = stats

    interrupted === nothing || throw(interrupted)
    return s
end

sheet_by_name_from(sheets::Vector{SheetFile}) =
    Dict{String,SheetFile}(sheet.name => sheet for sheet in sheets)

"""
    save_project(s, root=s.root)

Save the session's source files under `root/src`. The entry file lists the
sheet `include` calls in dependency order. Each sheet file holds runnable cells
in execution order, wraps disabled cells and static-error cells in block
comments, and keeps display order in its `# ╔═╡ Cell order:` footer.

The destination must supply the package metadata and any data files. This
function runs no cells. When saving to the session's root, it removes files for
previously saved sheets that were renamed or deleted. Runtime errors can still
stop a plain Julia load.
"""
function save_project(s::Session, root::AbstractString=s.root)
    target = dirname(joinpath(abspath(root), "src"))
    source = ProjectSource(target, s.project, s.sheets)
    ordered = topological_project_source(source, s.topology)
    saving_in_place = target == dirname(joinpath(abspath(s.root), "src"))
    lock(PROJECT_WRITE_LOCK) do
        removed = saving_in_place ? setdiff(s.saved_sheets, ordered.project.includes) : ()
        removed_folders = saving_in_place ?
            setdiff(s.saved_folders, ordered.project.folders) : String[]
        write_project_files(ordered; commented=static_comment_ids(s.topology), removed)
        for folder in ordered.project.folders
            mkpath(joinpath(target, "src", folder))
        end
        if saving_in_place
            for folder in sort!(collect(removed_folders); by=length, rev=true)
                directory = joinpath(target, "src", folder)
                isdir(directory) && !islink(directory) && isempty(readdir(directory)) &&
                    rm(directory)
            end
            s.saved_sheets = Set(ordered.project.includes)
            s.saved_folders = Set(ordered.project.folders)
        end
        ensure_project_markdown_dependency(target, ordered.project.name)
    end
    return s
end

function validate_cell_layer_for_sheet(cell::Cell, sheet::SheetFile)
    cell.layer in allowed_layers(sheet.kind) && return nothing
    throw(ArgumentError(
        "Cell layer $(repr(cell.layer)) is not allowed in $(sheet.kind) sheet $(repr(sheet.name)).",
    ))
end

"""
    add_cell!(s, cell; sheet=cell.sheet, index=nothing)

Add one cell to a sheet. `index` places the cell in display order; the default
appends it. The new cell and its dependents run in topological order.
"""
function add_cell!(s::Session, cell::Cell;
    sheet::Union{Nothing,AbstractString}=cell.sheet,
    index::Union{Nothing,Integer}=nothing,
)
    names = ordered_sheet_names(s)
    target = if sheet === nothing
        isempty(names) ? nothing : first(names)
    else
        String(sheet)
    end
    target === nothing && throw(ArgumentError(
        "Choose a sheet for the new cell.",
    ))
    ensure_sheet_enabled(s, target)
    sheet_file = same_sheet_cells(s.sheets, target)
    haskey(s.cells, cell.id) && throw(ArgumentError(
        "Cell UUID $(cell.id) already exists.",
    ))

    new_cell = copy_cell(cell; sheet=target)
    validate_cell_layer_for_sheet(new_cell, sheet_file)
    cells = vcat(sheet_file.cells, Cell[new_cell])
    display_order = copy(sheet_file.display_order)
    position = index === nothing ? length(display_order) + 1 : Int(index)
    (1 <= position <= length(display_order) + 1) || throw(ArgumentError(
        "Cell index $position is outside the sheet display order.",
    ))
    insert!(display_order, position, new_cell.id)
    replacement = SheetFile(sheet_file.name; version=sheet_file.version,
        kind=sheet_file.kind, metadata=sheet_file.metadata, cells=cells,
        display_order=display_order)
    return apply_change!(s; sheets=replace_sheet(s.sheets, replacement),
        seeds=Set{UUID}((new_cell.id,)))
end

add_cell!(s::Session, sheet::AbstractString, cell::Cell; index=nothing) =
    add_cell!(s, cell; sheet=sheet, index=index)

add_cell!(s::Session, cell::Cell, sheet::AbstractString; index=nothing) =
    add_cell!(s, cell; sheet=sheet, index=index)

function add_cell!(s::Session, sheet::AbstractString, code::AbstractString;
    id::Union{UUID,AbstractString}=uuid4(),
    layer::Union{Nothing,Symbol,AbstractString}=nothing,
    folded::Union{Nothing,Bool}=nothing,
    disabled::Bool=false,
    metadata::AbstractDict=Dict{String,Any}(),
    index::Union{Nothing,Integer}=nothing,
)
    sheet_file = same_sheet_cells(s.sheets, String(sheet))
    cell_layer = layer === nothing ? default_cell_layer(sheet_file.kind) : layer
    cell_folded = something(folded, false)
    return add_cell!(s, Cell(code; id=id, sheet=sheet, layer=cell_layer,
        folded=cell_folded, disabled=disabled, metadata=metadata); index=index)
end

"""
    update_cell!(s, id; code, layer, folded, disabled, metadata, sheet)

Replace the named fields of one cell and rerun it with its dependents. Fields
left as `nothing` keep their current value. A folded or metadata-only change
runs no cells. Changing `sheet` appends the cell to that sheet's display order.
Set `force_run=true` to rerun a runnable cell even when only formatting changed
its source.
"""
function update_cell!(s::Session, id::UUID;
    code::Union{Nothing,AbstractString}=nothing,
    layer::Union{Nothing,Symbol,AbstractString}=nothing,
    folded::Union{Nothing,Bool}=nothing,
    disabled::Union{Nothing,Bool}=nothing,
    metadata::Union{Nothing,AbstractDict}=nothing,
    sheet::Union{Nothing,AbstractString}=nothing,
    force_run::Bool=false,
)
    cell = get_cell(s, id)
    current_sheet = containing_sheet(s, id)
    ensure_sheet_enabled(s, current_sheet.name)
    new_cell = copy_cell(cell;
        code=something(code, cell.code),
        sheet=sheet === nothing ? cell.sheet : sheet,
        layer=something(layer, cell.layer),
        folded=something(folded, cell.folded),
        disabled=something(disabled, cell.disabled),
        metadata=something(metadata, cell.metadata),
    )

    target = if new_cell.sheet == cell.sheet || new_cell.sheet == current_sheet.name
        current_sheet
    else
        same_sheet_cells(s.sheets, new_cell.sheet)
    end
    ensure_sheet_enabled(s, target.name)
    validate_cell_layer_for_sheet(new_cell, target)

    sheets = if target.name == current_sheet.name
        replace_session_cell(s, new_cell)
    else
        moved_cell_sheets(s, new_cell, target, length(target.display_order) + 1)
    end
    retry = code !== nothing && get(s.diagnostics, id, nothing) isa InterruptException
    seeds = retry || (force_run && !new_cell.disabled) ? Set([id]) : Set{UUID}()
    return apply_change!(s; sheets, seeds)
end

function replace_session_cell(s::Session, cell::Cell)
    return SheetFile[
        SheetFile(file.name; version=file.version, kind=file.kind,
            metadata=file.metadata,
            cells=Cell[other.id == cell.id ? cell : other for other in file.cells],
            display_order=copy(file.display_order))
        for file in s.sheets
    ]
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
    ensure_cell_enabled(s, id)
    sheets = SheetFile[
        SheetFile(file.name; version=file.version, kind=file.kind,
            metadata=file.metadata,
            cells=Cell[cell for cell in file.cells if cell.id != id],
            display_order=UUID[other for other in file.display_order if other != id])
        for file in s.sheets
    ]
    return apply_change!(s; sheets=sheets, seeds=Set{UUID}((id,)))
end

delete_cell!(s::Session, cell::Cell) = delete_cell!(s, cell.id)

"""
    move_cell!(s, id, index; sheet=nothing)

Move one cell to a new display position. A move within the same sheet runs no
cells. A move to another sheet validates the new include order, then reruns
the moved cell and its dependents with the new sheet path.
"""
function move_cell!(s::Session, id::UUID, index::Integer;
    sheet::Union{Nothing,AbstractString}=nothing,
)
    cell = get_cell(s, id)
    current_sheet = containing_sheet(s, id).name
    target = sheet === nothing ? current_sheet : String(sheet)
    ensure_sheet_enabled(s, current_sheet)
    file = same_sheet_cells(s.sheets, target)
    ensure_sheet_enabled(s, target)
    position = Int(index)
    (1 <= position <= length(file.display_order) + 1) || throw(ArgumentError(
        "Cell index $position is outside the sheet display order.",
    ))

    if target == current_sheet
        order = copy(file.display_order)
        old_position = findfirst(==(id), order)
        old_position === nothing && throw(ArgumentError("Cell $(id) is not in sheet $(current_sheet)."))
        deleteat!(order, old_position)
        insert!(order, min(position, length(order) + 1), id)
        replacement = SheetFile(file.name; version=file.version,
            kind=file.kind, metadata=file.metadata, cells=file.cells,
            display_order=order)
        s.sheets = replace_sheet(s.sheets, replacement)
        s.stats = SessionStats()
        return s
    end

    moved = copy_cell(cell; sheet=target)
    validate_cell_layer_for_sheet(moved, file)
    return apply_change!(s; sheets=moved_cell_sheets(s, moved, file, position))
end

move_cell!(s::Session, cell::Cell, index::Integer; sheet=nothing) =
    move_cell!(s, cell.id, index; sheet=sheet)

function containing_sheet(s::Session, id::UUID)
    index = findfirst(file -> any(cell -> cell.id == id, file.cells), s.sheets)
    index === nothing && throw(ArgumentError("Cell $(id) has no sheet."))
    return s.sheets[index]
end

function moved_cell_sheets(s::Session, moved::Cell, target::SheetFile, position::Int)
    id = moved.id
    old_file = containing_sheet(s, id)
    old_replacement = SheetFile(old_file.name; version=old_file.version,
        kind=old_file.kind, metadata=old_file.metadata,
        cells=Cell[other for other in old_file.cells if other.id != id],
        display_order=UUID[other for other in old_file.display_order if other != id])
    order = copy(target.display_order)
    insert!(order, position, id)
    replacement = SheetFile(target.name; version=target.version,
        kind=target.kind, metadata=target.metadata,
        cells=vcat(target.cells, Cell[moved]), display_order=order)
    return replace_sheet(replace_sheet(s.sheets, old_replacement), replacement)
end

"""
    set_disabled!(s, id, disabled=true)

Disable or enable one cell. Disabling clears the bindings that the cell no
longer defines and reruns former dependents. Enabling runs the cell again.
"""
function set_disabled!(s::Session, id::UUID, disabled::Bool=true)
    cell = ensure_cell_enabled(s, id)
    cell.disabled == disabled && return s
    new_cell = copy_cell(cell; disabled=disabled)
    return apply_change!(s; sheets=replace_session_cell(s, new_cell))
end

set_disabled!(s::Session, cell::Cell, disabled::Bool=true) =
    set_disabled!(s, cell.id, disabled)

"""
    set_folded!(s, id, folded=true)

Set the folded display state of one cell. This runs no user code.
"""
function set_folded!(s::Session, id::UUID, folded::Bool=true)
    cell = ensure_cell_enabled(s, id)
    cell.folded = folded
    s.stats = SessionStats()
    return s
end

set_folded!(s::Session, cell::Cell, folded::Bool=true) =
    set_folded!(s, cell.id, folded)

"""
    set_sheet_disabled!(s, name, disabled=true)

Disable or enable one sheet. A disabled sheet keeps its cells and per-cell
disabled flags, but its include line is commented out on save and its cells do
not run. Disabling clears its bindings and reruns former dependents. Enabling
runs the sheet again.
"""
function set_sheet_disabled!(s::Session, name::AbstractString, disabled::Bool=true)
    sheet = same_sheet_cells(s.sheets, String(name))
    currently_disabled = sheet_disabled(s, sheet)
    currently_disabled == disabled && return s
    disabled_sheets = Set{String}(s.project.disabled_sheets)
    if disabled
        push!(disabled_sheets, sheet.name)
    else
        delete!(disabled_sheets, sheet.name)
    end
    project = project_with(s.project; disabled_sheets=disabled_sheets)
    seeds = Set{UUID}(cell.id for cell in sheet.cells)
    return apply_change!(s; project=project, seeds=seeds)
end

set_sheet_disabled!(s::Session, sheet::SheetFile, disabled::Bool=true) =
    set_sheet_disabled!(s, sheet.name, disabled)

function validate_new_sheet_name(s::Session, name::String)
    validate_sheet_path(name)
    for path in [s.project.name * ".jl"; s.project.includes]
        existing = normpath(path)
        if name == existing || startswith(name, existing * "/") || startswith(existing, name * "/")
            throw(ArgumentError("Sheet $(repr(name)) conflicts with source file $(repr(path))."))
        end
    end
end

"""
    add_sheet!(s, sheet)

Add one sheet file to the project. The sheet name is a path under `src/`, so
names with folders create those folders on save. Cells in the new sheet run
once. Sourcebooks maintains the sheet include order.
"""
function add_sheet!(s::Session, sheet::SheetFile)
    name = normalize_sheet_name(sheet.name)
    validate_new_sheet_name(s, name)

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
    new_sheet = SheetFile(name; version=sheet.version, kind=sheet.kind,
        metadata=sheet.metadata, cells=cells, display_order=display_order)
    for cell in cells
        validate_cell_layer_for_sheet(cell, new_sheet)
    end

    project = project_with(s.project; includes=vcat(s.project.includes, String[name]))
    return apply_change!(s; project=project, sheets=vcat(s.sheets, SheetFile[new_sheet]),
        seeds=Set{UUID}(ids))
end

function add_sheet!(s::Session, name::AbstractString;
    kind::Union{Symbol,AbstractString}=:calculation,
    cells=Cell[],
    version::AbstractString=string(SOURCEBOOKS_VERSION),
)
    return add_sheet!(s, SheetFile(name; version=version, kind=kind, cells=cells))
end

add_sheet!(s::Session, name::AbstractString, cells::Vector{Cell}; kwargs...) =
    add_sheet!(s, name; cells=cells, kwargs...)

"""
    rename_sheet!(s, old_name, new_name)

Rename or move a sheet to a new path under `src/` and keep its cell order. The
sheet's cells and their dependents rerun with the new file path.
`save_project(s)` writes the new sheet file and removes the old one.
"""
function rename_sheet!(s::Session, old_name::AbstractString, new_name::AbstractString)
    index = sheet_index(s, old_name)
    name = normalize_sheet_name(new_name)
    name == old_name && return s
    validate_new_sheet_name(s, name)

    root = dirname(joinpath(abspath(s.root), "src"))
    path = joinpath(root, "src", name)
    validate_write_paths([path], root)
    if isfile(path) && !(name in s.saved_sheets)
        throw(ArgumentError("Cannot rename to $(repr(name)). The destination file already exists."))
    end

    old_sheet = s.sheets[index]
    cells = Cell[copy_cell(cell; sheet=name) for cell in old_sheet.cells]
    sheets = copy(s.sheets)
    sheets[index] = SheetFile(name; version=old_sheet.version, kind=old_sheet.kind,
        metadata=old_sheet.metadata, cells, display_order=old_sheet.display_order)
    disabled_sheets = Set{String}(
        existing == old_sheet.name ? name : existing
        for existing in s.project.disabled_sheets
    )
    project = project_with(s.project;
        includes=replace(s.project.includes, old_sheet.name => name),
        disabled_sheets=disabled_sheets,
    )
    return apply_change!(s; project, sheets)
end

"""
    delete_sheet!(s, name)

Remove one sheet and its cells. Bindings that only those cells defined are
cleared, and cells in other sheets that read them fail cleanly. The next
`save_project(s)` removes the sheet file.
"""
function delete_sheet!(s::Session, name::AbstractString)
    index = sheet_index(s, name)
    removed = s.sheets[index]
    sheets = SheetFile[file for file in s.sheets if file.name != name]
    disabled_sheets = Set{String}(
        existing for existing in s.project.disabled_sheets if existing != name
    )
    project = project_with(s.project;
        includes=String[file for file in s.project.includes if file != name],
        disabled_sheets=disabled_sheets,
    )
    seeds = Set{UUID}(cell.id for cell in removed.cells)
    return apply_change!(s; project=project, sheets=sheets, seeds=seeds)
end

function duplicate_cell_analysis(cell::Cell)
    expr = Meta.parseall(cell.code; filename=cell_filename(cell))
    find_parse_error(expr) === nothing || return nothing
    top_level_expression_count(expr) > 1 && return nothing
    analysis_expr = doc_macro_definition(expr)
    analysis_expr = analysis_expr === nothing ? expr : analysis_expr
    symstate = ExpressionExplorer.compute_symbols_state(
        expand_markdown_macros(analysis_expr),
    )
    return ExpressionExplorer.ReactiveNode(symstate), top_level_definitions(symstate)
end

"""
    duplicate_kept_enabled_cells(s, sheet_names)

Return the source cell ids whose copies can stay enabled. A cell qualifies when
it defines no globals and either has no dependency edges to any project cell or
is strictly downstream of every other cell in its sheet.
"""
function duplicate_kept_enabled_cells(s::Session, sheet_names::Set{String})
    nodes = Dict{UUID,ExpressionExplorer.ReactiveNode}()
    definitions = Dict{UUID,Set{Symbol}}()
    for sheet in s.sheets, cell in sheet.cells
        analysis = duplicate_cell_analysis(cell)
        analysis === nothing && continue
        nodes[cell.id], definitions[cell.id] = analysis
    end

    definers = Dict{Symbol,Vector{UUID}}()
    for (id, names) in definitions, name in names
        push!(get!(definers, name, UUID[]), id)
    end
    upstream = Dict{UUID,Set{UUID}}(id => Set{UUID}() for id in keys(nodes))
    downstream = Dict{UUID,Set{UUID}}(id => Set{UUID}() for id in keys(nodes))
    for (id, node) in nodes
        for reference in node.references
            for source in get(definers, reference, UUID[])
                source == id && continue
                push!(upstream[id], source)
                push!(downstream[source], id)
            end
        end
    end

    function upstream_closure(id::UUID)
        seen = Set{UUID}()
        pending = collect(upstream[id])
        while !isempty(pending)
            current = pop!(pending)
            current in seen && continue
            push!(seen, current)
            append!(pending, upstream[current])
        end
        return seen
    end

    kept = Set{UUID}()
    for sheet in s.sheets
        sheet.name in sheet_names || continue
        sheet_disabled(s, sheet) && continue
        for cell in sheet.cells
            cell.disabled && continue
            haskey(nodes, cell.id) || continue
            isempty(definitions[cell.id]) || continue
            isolated = isempty(upstream[cell.id]) && isempty(downstream[cell.id])
            other_cells = Cell[other for other in sheet.cells if other.id != cell.id]
            ancestors = isempty(other_cells) ? Set{UUID}() : upstream_closure(cell.id)
            strictly_downstream = !isempty(other_cells) &&
                all(other -> !other.disabled && haskey(nodes, other.id) &&
                    other.id in ancestors, other_cells)
            (isolated || strictly_downstream) && push!(kept, cell.id)
        end
    end
    return kept
end

function duplicated_sheet_file(sheet::SheetFile, new_name::String,
    used_ids::Set{UUID}, kept_enabled::Set{UUID},
)
    new_cells = Cell[]
    id_map = Dict{UUID,UUID}()
    for cell in sheet.cells
        new_id = uuid4()
        while new_id in used_ids
            new_id = uuid4()
        end
        push!(used_ids, new_id)
        id_map[cell.id] = new_id
        push!(new_cells, Cell(cell.code; id=new_id, sheet=new_name, layer=cell.layer,
            folded=cell.folded, disabled=!(cell.id in kept_enabled),
            metadata=cell.metadata))
    end
    display_order = UUID[id_map[id] for id in sheet.display_order if haskey(id_map, id)]
    for cell in new_cells
        cell.id in display_order || push!(display_order, cell.id)
    end
    new_sheet = SheetFile(new_name; version=sheet.version, kind=sheet.kind,
        metadata=sheet.metadata, cells=new_cells, display_order=display_order)
    for cell in new_cells
        validate_cell_layer_for_sheet(cell, new_sheet)
    end
    return new_sheet
end

function duplicate_sheets_and_folders!(s::Session;
    sheet_map::AbstractDict{String,String},
    folder_map::AbstractDict{String,String},
)
    isempty(sheet_map) && isempty(folder_map) && return Dict{String,String}()
    existing_sheets = sheet_by_name(s)
    for (old_name, new_name) in sheet_map
        haskey(existing_sheets, String(old_name)) || throw(ArgumentError(
            "Unknown sheet $(repr(String(old_name))).",
        ))
        validate_sheet_path(String(new_name))
    end

    entry = s.project.name * ".jl"
    target_sheets = Set{String}()
    for (_, raw_target) in sheet_map
        target = String(raw_target)
        target in target_sheets && throw(ArgumentError(
            "Duplicate destination sheet $(repr(target)).",
        ))
        push!(target_sheets, target)
        validate_new_sheet_name(s, target)
    end

    root = dirname(joinpath(abspath(s.root), "src"))
    destination_paths = String[]
    for target in target_sheets
        path = joinpath(root, "src", target)
        if (ispath(path) || islink(path)) && !(target in s.saved_sheets)
            throw(ArgumentError(
                "Cannot create sheet $(repr(target)). The destination file already exists.",
            ))
        end
        push!(destination_paths, path)
    end
    isempty(destination_paths) || validate_write_paths(destination_paths, root)

    target_folders = Set{String}()
    for (old_folder, raw_target) in folder_map
        old_name = String(old_folder)
        old_name in s.project.folders || throw(ArgumentError(
            "Unknown folder $(repr(old_name)).",
        ))
        target = String(raw_target)
        validate_folder_path(target)
        target in s.project.folders && throw(ArgumentError(
            "Folder $(repr(target)) already exists.",
        ))
        target in target_folders && throw(ArgumentError(
            "Duplicate destination folder $(repr(target)).",
        ))
        push!(target_folders, target)
        if target == entry || startswith(target, entry * "/") ||
           startswith(entry, target * "/")
            throw(ArgumentError(
                "Folder $(repr(target)) conflicts with source file $(repr(entry)).",
            ))
        end
    end

    new_folders = copy(s.project.folders)
    seen_folders = Set{String}(new_folders)
    for folder in s.project.folders
        haskey(folder_map, folder) || continue
        mapped = String(folder_map[folder])
        mapped in seen_folders && continue
        push!(seen_folders, mapped)
        push!(new_folders, mapped)
    end
    for target in target_folders
        target in seen_folders && continue
        push!(seen_folders, target)
        push!(new_folders, target)
    end

    kept_enabled = duplicate_kept_enabled_cells(s, Set{String}(keys(sheet_map)))
    used_ids = Set{UUID}(keys(s.cells))
    new_sheets = SheetFile[]
    new_includes = String[]
    duplicated = Dict{String,String}()
    for sheet in s.sheets
        haskey(sheet_map, sheet.name) || continue
        target = String(sheet_map[sheet.name])
        push!(new_sheets, duplicated_sheet_file(sheet, target, used_ids, kept_enabled))
        push!(new_includes, target)
        duplicated[sheet.name] = target
    end

    project = project_with(s.project;
        includes=vcat(s.project.includes, new_includes),
        folders=new_folders,
    )
    validate_project_order(project, "<session>")
    apply_change!(s; project=project, sheets=vcat(s.sheets, new_sheets))
    return duplicated
end

"""
    duplicate_sheet!(s, name, new_name)

Copy one sheet to a new path under `src/`. Every copied cell gets a new UUID.
Cells that define no globals stay enabled when they are isolated in the project
dependency graph or strictly downstream of every other cell in their sheet.
Other copied cells start disabled, so they stay commented on save and do not
run. Cell code, layer, metadata, folded state, and display order are copied.
The original sheet stays unchanged.
"""
function duplicate_sheet!(s::Session, name::AbstractString, new_name::AbstractString)
    source = String(name)
    sheet_index(s, source)
    target = normalize_sheet_name(strip(new_name))
    duplicate_sheets_and_folders!(s;
        sheet_map=Dict{String,String}(source => target),
        folder_map=Dict{String,String}(),
    )
    return s
end

"""
    duplicate_folder!(s, folder, new_folder)

Copy a solution folder tree to a new path under `src/`. Every sheet in the tree
gets new cell UUIDs and follows the same enabled-cell rule as
`duplicate_sheet!`, and child folders are copied with their relative paths. The
original folder stays unchanged.
"""
function duplicate_folder!(s::Session, folder::AbstractString, new_folder::AbstractString)
    source = validate_folder_path(String(strip(folder)))
    source in s.project.folders || throw(ArgumentError(
        "Unknown folder $(repr(source)).",
    ))
    target = validate_folder_path(String(strip(new_folder)))
    if target == source || startswith(target, source * "/")
        throw(ArgumentError(
            "Cannot duplicate folder $(repr(source)) into itself or one of its subfolders.",
        ))
    end
    target in s.project.folders && throw(ArgumentError(
        "Folder $(repr(target)) already exists.",
    ))

    folder_map = Dict{String,String}(source => target)
    prefix = source * "/"
    for existing in s.project.folders
        startswith(existing, prefix) || continue
        folder_map[existing] = target * existing[ncodeunits(source)+1:end]
    end
    sheet_map = Dict{String,String}()
    for sheet in s.sheets
        startswith(sheet.name, prefix) || continue
        sheet_map[sheet.name] = target * sheet.name[ncodeunits(source)+1:end]
    end
    duplicate_sheets_and_folders!(s; sheet_map, folder_map)
    return s
end

function duplicate_path_blocked(candidate::String, sheet_names::Set{String},
    folder_names::Set{String}, entry::String,
)
    candidate == entry && return true
    candidate in sheet_names && return true
    candidate in folder_names && return true
    startswith(candidate, entry * "/") && return true
    startswith(entry, candidate * "/") && return true
    for sheet in sheet_names
        startswith(candidate, sheet * "/") && return true
        startswith(sheet, candidate * "/") && return true
    end
    for folder in folder_names
        startswith(folder, candidate * "/") && return true
    end
    return false
end

function sibling_duplicate_path(source::String, is_sheet::Bool,
    sheet_names::Set{String}, folder_names::Set{String}, entry::String,
)
    parts = split(source, '/')
    parent = length(parts) > 1 ? join(parts[1:end-1], "/") : ""
    leaf = parts[end]
    stem = is_sheet ? replace(leaf, r"\.jl$" => "") : leaf
    extension = is_sheet ? ".jl" : ""
    count = 1
    while true
        suffix = count == 1 ? "_copy" : "_copy$(count)"
        file_name = stem * suffix * extension
        candidate = isempty(parent) ? file_name : parent * "/" * file_name
        duplicate_path_blocked(candidate, sheet_names, folder_names, entry) || return candidate
        count += 1
    end
end

"""
    duplicate_solution_items!(s; sheets=String[], folders=String[])

Copy selected sheets and folders next to their originals, using `_copy`,
`_copy2`, and so on to avoid collisions. Selected sheets keep their own
directory. Selected folders keep their parent directory and copy their complete
tree. Copied cells follow the same enabled-cell rule as `duplicate_sheet!`.
Return the map of old sheet path to new sheet path.
"""
function duplicate_solution_items!(s::Session; sheets=String[], folders=String[])
    selected_sheets = String[]
    for raw in sheets
        name = String(raw)
        sheet_index(s, name)
        name in selected_sheets || push!(selected_sheets, name)
    end
    selected_folders = String[]
    for raw in folders
        folder_path = validate_folder_path(String(strip(raw)))
        folder_path in s.project.folders || throw(ArgumentError(
            "Unknown folder $(repr(folder_path)).",
        ))
        folder_path in selected_folders || push!(selected_folders, folder_path)
    end
    isempty(selected_sheets) && isempty(selected_folders) &&
        return Dict{String,String}()

    entry = s.project.name * ".jl"
    sheet_names = Set{String}(sheet.name for sheet in s.sheets)
    folder_names = Set{String}(s.project.folders)
    active_folders = outermost_solution_folders(selected_folders)
    folder_map = Dict{String,String}()
    for selected in active_folders
        destination = sibling_duplicate_path(selected, false, sheet_names, folder_names, entry)
        push!(folder_names, destination)
        folder_map[selected] = destination
        prefix = selected * "/"
        for existing in s.project.folders
            startswith(existing, prefix) || continue
            mapped = destination * existing[ncodeunits(selected)+1:end]
            push!(folder_names, mapped)
            folder_map[existing] = mapped
        end
        for sheet in s.sheets
            startswith(sheet.name, prefix) || continue
            mapped = destination * sheet.name[ncodeunits(selected)+1:end]
            push!(sheet_names, mapped)
        end
    end

    sheet_map = Dict{String,String}()
    for name in selected_sheets
        any(selected -> startswith(name, selected * "/"), active_folders) && continue
        destination = sibling_duplicate_path(name, true, sheet_names, folder_names, entry)
        push!(sheet_names, destination)
        sheet_map[name] = destination
    end
    for sheet in s.sheets
        for selected in active_folders
            startswith(sheet.name, selected * "/") || continue
            destination = folder_map[selected]
            sheet_map[sheet.name] = destination * sheet.name[ncodeunits(selected)+1:end]
            break
        end
    end
    return duplicate_sheets_and_folders!(s; sheet_map, folder_map)
end

"""
    add_folder!(s, name)

Add an empty solution folder under `src/`. The folder persists in the entry
file and is created on disk on save. This runs no user code.
"""
function add_folder!(s::Session, name::AbstractString)
    folder = validate_folder_path(String(strip(name)))
    folder in s.project.folders && throw(ArgumentError(
        "Folder $(repr(folder)) already exists.",
    ))
    project = project_with(s.project; folders=vcat(s.project.folders, String[folder]))
    validate_project_order(project, "<session>")
    s.project = project
    s.stats = SessionStats()
    return s
end

"""
    delete_folder!(s, name; recursive=false)

Delete a solution folder and its child folders. With `recursive=false`, a
folder that still contains sheets is rejected. With `recursive=true`, the
contained sheets are deleted in one change and their dependents rerun.
"""
function delete_folder!(s::Session, name::AbstractString; recursive::Bool=false)
    folder = validate_folder_path(String(strip(name)))
    folder in s.project.folders || throw(ArgumentError(
        "Unknown folder $(repr(folder)).",
    ))
    prefix = folder * "/"
    contained = String[sheet for sheet in s.project.includes
        if startswith(sheet, prefix)]
    if !isempty(contained) && !recursive
        throw(ArgumentError(
            "Folder $(repr(folder)) contains sheets. Confirm deletion of its sheets first.",
        ))
    end
    folders = String[candidate for candidate in s.project.folders
        if candidate != folder && !startswith(candidate, prefix)]
    if isempty(contained)
        project = project_with(s.project; folders=folders)
        validate_project_order(project, "<session>")
        s.project = project
        s.stats = SessionStats()
        return s
    end

    removed_sheets = SheetFile[]
    remaining_sheets = SheetFile[]
    for sheet in s.sheets
        startswith(sheet.name, prefix) ?
            push!(removed_sheets, sheet) : push!(remaining_sheets, sheet)
    end
    remaining_includes = String[sheet for sheet in s.project.includes
        if !startswith(sheet, prefix)]
    remaining_disabled = Set{String}(
        name for name in s.project.disabled_sheets if !startswith(name, prefix)
    )
    project = project_with(s.project; includes=remaining_includes, folders=folders,
        disabled_sheets=remaining_disabled)
    validate_project_order(project, "<session>")
    seeds = Set{UUID}(cell.id for sheet in removed_sheets for cell in sheet.cells)
    return apply_change!(s; project=project, sheets=remaining_sheets, seeds=seeds)
end

function outermost_solution_folders(folders::Vector{String})
    active = String[]
    for folder in sort(copy(folders); by=length)
        any(parent -> startswith(folder, parent * "/"), active) && continue
        push!(active, folder)
    end
    return active
end

function moved_folder_path(path::String, folder_map::Dict{String,String},
    active_folders::Vector{String},
)
    for selected in active_folders
        if path == selected || startswith(path, selected * "/")
            suffix = path == selected ? "" : path[ncodeunits(selected)+1:end]
            return folder_map[selected] * suffix
        end
    end
    return path
end

"""
    delete_solution_items!(s; sheets=String[], folders=String[])

Delete selected sheets and folders in one change. A selected folder deletes
its child folders and contained sheets. Return the removed sheet names in
sheet order.
"""
function delete_solution_items!(s::Session; sheets=String[], folders=String[])
    sheet_names = String[]
    for raw in sheets
        name = String(raw)
        sheet_index(s, name)
        name in sheet_names || push!(sheet_names, name)
    end
    folder_names = String[]
    for raw in folders
        folder = validate_folder_path(String(strip(raw)))
        folder in s.project.folders || throw(ArgumentError(
            "Unknown folder $(repr(folder)).",
        ))
        folder in folder_names || push!(folder_names, folder)
    end
    isempty(sheet_names) && isempty(folder_names) && return String[]

    folder_prefixes = String[folder * "/" for folder in folder_names]
    removed_names = Set{String}(sheet_names)
    for sheet in s.sheets
        any(prefix -> startswith(sheet.name, prefix), folder_prefixes) &&
            push!(removed_names, sheet.name)
    end
    removed_folders = Set{String}(folder_names)
    for folder in s.project.folders
        any(selected -> folder == selected || startswith(folder, selected * "/"),
            folder_names) && push!(removed_folders, folder)
    end

    remaining_sheets = SheetFile[sheet for sheet in s.sheets if !(sheet.name in removed_names)]
    remaining_includes = String[name for name in s.project.includes if !(name in removed_names)]
    remaining_folders = String[folder for folder in s.project.folders
        if !(folder in removed_folders)]
    remaining_disabled = Set{String}(
        name for name in s.project.disabled_sheets if !(name in removed_names)
    )
    project = project_with(s.project; includes=remaining_includes,
        folders=remaining_folders, disabled_sheets=remaining_disabled)
    validate_project_order(project, "<session>")

    removed_sheets = String[sheet.name for sheet in s.sheets if sheet.name in removed_names]
    if isempty(removed_sheets)
        s.project = project
        s.stats = SessionStats()
        return String[]
    end
    seeds = Set{UUID}(cell.id for sheet in s.sheets
        if sheet.name in removed_names for cell in sheet.cells)
    apply_change!(s; project=project, sheets=remaining_sheets, seeds=seeds)
    return removed_sheets
end

"""
    move_solution_items!(s; sheets=String[], folders=String[], folder="")

Move selected sheets and folders into `folder` under `src/`, or to the `src/`
root when `folder` is empty. Folders move with their contents. Return a map of
old sheet path to new sheet path for every sheet whose path changed.
"""
function move_solution_items!(s::Session; sheets=String[], folders=String[],
    folder::AbstractString="",
)
    target = String(strip(folder))
    isempty(target) || validate_folder_path(target)

    selected_sheets = String[]
    for raw in sheets
        name = String(raw)
        sheet_index(s, name)
        name in selected_sheets || push!(selected_sheets, name)
    end
    selected_folders = String[]
    for raw in folders
        folder_path = validate_folder_path(String(strip(raw)))
        folder_path in s.project.folders || throw(ArgumentError(
            "Unknown folder $(repr(folder_path)).",
        ))
        folder_path in selected_folders || push!(selected_folders, folder_path)
    end

    active_folders = outermost_solution_folders(selected_folders)
    for selected in active_folders
        if !isempty(target) &&
           (target == selected || startswith(target, selected * "/"))
            throw(ArgumentError(
                "Cannot move folder $(repr(selected)) into itself or one of its subfolders.",
            ))
        end
    end

    folder_map = Dict{String,String}()
    for selected in active_folders
        base = split(selected, '/')[end]
        folder_map[selected] = isempty(target) ? base : target * "/" * base
    end

    new_folders = String[]
    seen_folders = Set{String}()
    for folder_path in s.project.folders
        mapped = moved_folder_path(folder_path, folder_map, active_folders)
        mapped in seen_folders && throw(ArgumentError(
            "Folders share the destination path $(repr(mapped)).",
        ))
        push!(seen_folders, mapped)
        push!(new_folders, mapped)
    end

    sheet_map = Dict{String,String}()
    for sheet in s.sheets
        sheet_map[sheet.name] = moved_folder_path(sheet.name, folder_map, active_folders)
    end
    for name in selected_sheets
        any(selected -> startswith(name, selected * "/"), active_folders) && continue
        base = split(name, '/')[end]
        sheet_map[name] = isempty(target) ? base : target * "/" * base
    end

    changed = Dict{String,String}()
    root = dirname(joinpath(abspath(s.root), "src"))
    entry = s.project.name * ".jl"
    destination_paths = String[]
    for (old, new) in sheet_map
        old == new && continue
        changed[old] = new
        validate_sheet_path(new)
        if new == entry || startswith(new, entry * "/") || startswith(entry, new * "/")
            throw(ArgumentError(
                "Sheet $(repr(new)) conflicts with source file $(repr(entry)).",
            ))
        end
        path = joinpath(root, "src", new)
        if isfile(path) && !(new in s.saved_sheets)
            throw(ArgumentError(
                "Cannot move to $(repr(new)). The destination file already exists.",
            ))
        end
        push!(destination_paths, path)
    end
    isempty(destination_paths) || validate_write_paths(destination_paths, root)

    new_sheets = SheetFile[]
    for sheet in s.sheets
        new_name = get(sheet_map, sheet.name, sheet.name)
        if new_name == sheet.name
            push!(new_sheets, sheet)
            continue
        end
        cells = Cell[copy_cell(cell; sheet=new_name) for cell in sheet.cells]
        push!(new_sheets, SheetFile(new_name; version=sheet.version, kind=sheet.kind,
            metadata=sheet.metadata, cells=cells,
            display_order=copy(sheet.display_order)))
    end
    new_includes = String[get(sheet_map, name, name) for name in s.project.includes]
    new_disabled = Set{String}(
        get(sheet_map, name, name) for name in s.project.disabled_sheets
    )
    project = project_with(s.project; includes=new_includes, folders=new_folders,
        disabled_sheets=new_disabled)
    validate_project_order(project, "<session>")
    if isempty(changed) && project == s.project
        return Dict{String,String}()
    end
    apply_change!(s; project=project, sheets=new_sheets)
    return changed
end

set_imports!(s::Session, imports::AbstractString) = set_imports!(s, [imports])

"""
    set_imports!(s, imports)

Replace the module-level `using` and `import` lines. The session runs the new
imports and all runnable cells in a fresh workspace, so no old imports remain.
"""
function set_imports!(s::Session, imports)
    lines = normalize_import_lines(imports)
    lines == s.project.imports && return s

    project = project_with(s.project; imports=lines)
    return apply_change!(s; project, reimport=true)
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
        ordered_sheet_names(s),
        Dict{String,Symbol}(sheet.name => sheet.kind for sheet in s.sheets),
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
        cell_effect(cell),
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
    if is_remote(s)
        try
            return (true, value(s, name))
        catch
            return (false, nothing)
        end
    end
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
    if is_remote(s)
        response = runner_call_or_error(s, SourcebooksRunner.ValueRequest(name))
        response isa SourcebooksRunner.ValueResponse ||
            throw(ValueUnavailableError(name, status, "The runner did not return a value."))
        return response.value
    end
    has_value, symbol_value = workspace_binding(s, name)
    has_value || throw(ValueUnavailableError(
        name, status, "Cell $(id) is :ok but the workspace has no binding for $(repr(name)).",
    ))
    return symbol_value
end

function Base.show(io::IO, s::Session)
    print(io, "Session(", s.project.name, ", ", project_status(s), ")")
end
