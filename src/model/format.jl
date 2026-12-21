"""
    validate_folder_path(name)

Validate one folder path under `src/`.
"""
function validate_folder_path(name::AbstractString)
    text = String(name)
    isempty(text) && throw(ArgumentError("Folder path cannot be empty."))
    components = split(text, '/')
    if isabspath(text) ||
       any(part -> isempty(part) || part in (".", "..") || part != strip(part), components) ||
       any(c -> iscntrl(c) || c in ('\\', '"', '$', ':'), text)
        throw(ArgumentError("Invalid folder path $(repr(text)). Use a relative folder path under src/."))
    end
    return text
end

function ordered_folder_paths(folders, includes=String[])
    ordered = String[]
    seen = Set{String}()
    add_path = function (path::String)
        parts = split(path, '/')
        for index in 1:length(parts)
            prefix = join(parts[1:index], "/")
            prefix in seen && continue
            push!(ordered, prefix)
            push!(seen, prefix)
        end
    end
    for folder in folders
        add_path(validate_folder_path(String(folder)))
    end
    for sheet in includes
        parts = split(String(sheet), '/')
        length(parts) > 1 || continue
        add_path(join(parts[1:end-1], "/"))
    end
    return ordered
end

"""
    ProjectFile

The `src/<Name>.jl` entry file of a Sourcebooks package. `imports` holds the
shared `using` and `import` lines in source order. `includes` holds the sheet
files in dependency order. `disabled_sheets` names the sheets whose include
line is commented out. `folders` holds the solution folders under `src/`,
including empty folders.
"""
struct ProjectFile
    name::String
    version::String
    imports::Vector{String}
    includes::Vector{String}
    folders::Vector{String}
    disabled_sheets::Set{String}
end

function ProjectFile(name::AbstractString;
    version::AbstractString="0.1.0",
    imports=String[],
    includes=String[],
    folders=String[],
    disabled_sheets=String[],
)
    include_list = String[String(file) for file in includes]
    disabled = Set{String}(String(file) for file in disabled_sheets)
    return ProjectFile(
        String(name),
        String(version),
        String[String(line) for line in imports],
        include_list,
        ordered_folder_paths(folders, include_list),
        disabled,
    )
end

"""
    SHEET_KINDS

The two allowed Sourcebooks sheet types. Calculation sheets hold `:calculation`
cells, and summary sheets hold `:summary` cells.
"""
const SHEET_KINDS = (:calculation, :summary)

function allowed_layers(kind::Symbol)
    kind in SHEET_KINDS || throw(ArgumentError(
        "sheet kind must be one of $(join(SHEET_KINDS, ", ")), got $(repr(kind))",
    ))
    return (kind,)
end

default_cell_layer(kind::Symbol) = only(allowed_layers(kind))

function validate_sheet_metadata(metadata::AbstractDict)
    checked = Dict{String,Any}()
    for (key, value) in metadata
        name = string(key)
        name == "kind" && throw(ArgumentError("Sheet metadata cannot set reserved key \"kind\"."))
        if name in ("title", "date")
            value isa AbstractString || throw(ArgumentError("Sheet $name must be text."))
            checked[name] = String(value)
        elseif name == "authors"
            (value isa AbstractVector && all(item -> item isa AbstractString, value)) ||
                throw(ArgumentError("Sheet authors must be a list of text values."))
            checked[name] = String[String(item) for item in value]
        elseif name == "contents"
            value isa Bool || throw(ArgumentError("Sheet contents must be a boolean."))
            checked[name] = value
        elseif name == "report_order"
            (value isa Integer && !(value isa Bool)) ||
                throw(ArgumentError("Sheet report_order must be an integer."))
            checked[name] = Int(value)
        else
            checked[name] = value
        end
    end
    try
        TOML.print(devnull, checked)
    catch err
        err isa ErrorException || rethrow()
        throw(ArgumentError("Sheet metadata must contain only TOML values."))
    end
    return checked
end

"""
    SheetFile

One sheet `.jl` file. `kind` is `:calculation` or `:summary`. `cells` holds the
cells in file order, and `display_order` holds cell UUIDs in UI display order.
`metadata` holds extra sheet header TOML keys such as report settings. The
`folded` flag on each cell controls the footer marker.
"""
struct SheetFile
    name::String
    version::String
    kind::Symbol
    metadata::Dict{String,Any}
    cells::Vector{Cell}
    display_order::Vector{UUID}
end

function SheetFile(name::AbstractString;
    version::AbstractString=string(SOURCEBOOKS_VERSION),
    kind::Union{Symbol,AbstractString}=:calculation,
    metadata::AbstractDict=Dict{String,Any}(),
    cells=Cell[],
    display_order=[cell.id for cell in cells],
)
    sheet_kind = Symbol(kind)
    sheet_kind in SHEET_KINDS || throw(ArgumentError(
        "sheet kind must be one of $(join(SHEET_KINDS, ", ")), got $(repr(sheet_kind))",
    ))
    return SheetFile(
        String(name),
        String(version),
        sheet_kind,
        validate_sheet_metadata(metadata),
        collect(Cell, cells),
        collect(UUID, display_order),
    )
end

"""
    ProjectSource

A parsed Sourcebooks project. `root` is the project directory, `project` is the
entry file, and `sheets` holds each included sheet in include order.
"""
struct ProjectSource
    root::String
    project::ProjectFile
    sheets::Vector{SheetFile}
end

function Base.:(==)(a::ProjectFile, b::ProjectFile)
    return a.name == b.name &&
           a.version == b.version &&
           a.imports == b.imports &&
           a.includes == b.includes &&
           a.folders == b.folders &&
           a.disabled_sheets == b.disabled_sheets
end

Base.hash(project::ProjectFile, h::UInt) = hash(project.name, h)

function Base.:(==)(a::SheetFile, b::SheetFile)
    return a.name == b.name &&
           a.version == b.version &&
           a.kind == b.kind &&
           a.metadata == b.metadata &&
           a.cells == b.cells &&
           a.display_order == b.display_order
end

Base.hash(sheet::SheetFile, h::UInt) = hash(sheet.name, h)

function Base.:(==)(a::ProjectSource, b::ProjectSource)
    return a.root == b.root && a.project == b.project && a.sheets == b.sheets
end

Base.hash(source::ProjectSource, h::UInt) = hash(source.root, h)

function validate_project_order(project::ProjectFile, filename::AbstractString="<project>")
    length(unique(project.includes)) == length(project.includes) || throw(ArgumentError(
        "$filename: duplicate sheet include",
    ))
    length(unique(project.folders)) == length(project.folders) || throw(ArgumentError(
        "$filename: duplicate solution folder",
    ))
    issubset(project.disabled_sheets, project.includes) || throw(ArgumentError(
        "$filename: disabled sheet is not in the include list",
    ))
    for folder in project.folders
        validate_folder_path(folder)
        for included in project.includes
            if folder == included || startswith(folder, included * "/")
                throw(ArgumentError(
                    "$filename: folder $folder conflicts with sheet $included",
                ))
            end
        end
    end
    return project
end

const UUID_PATTERN = "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
const CELL_HEADER_RE = Regex("^#\\s*╔═╡\\s*($UUID_PATTERN)\\s*\$")
const CELL_ORDER_ENTRY_RE = Regex("^#\\s*(╠═|╟─)\\s*($UUID_PATTERN)\\s*\$")
const SHEET_HEADER = "### A Sourcebooks.jl sheet ###"
const CELL_ORDER_HEADER = "# ╔═╡ Cell order:"
const SOLUTION_FOLDERS_HEADER = "# ╔═╡ Solution folders:"
const INCLUDED_SHEET_RE = r"^\s*include\(\"([^\"]+)\"\)\s*$"
const DISABLED_SHEET_RE = r"^\s*#=\s*disabled\s+include\(\"([^\"]+)\"\)\s*=\#\s*$"
const COMMENTED_CELL_HEADER = "#=╠═╡"
const ESCAPED_CELL_HEADER = "#=╠═╡ escaped"
const COMMENTED_CELL_END = "╠═╡ =#"

source_lines(text::AbstractString) = [rstrip(line, '\r') for line in split(String(text), '\n')]

function source_version(lines, stop::Int)
    for line in lines[1:stop]
        matched = match(r"^#\s*v([0-9][^\s]*)\s*$", line)
        matched === nothing || return String(matched.captures[1])
    end
    return nothing
end

const MARKDOWN_STDLIB_UUID = "d6f4376e-aef5-505a-96c1-9c027394607a"
const MARKDOWN_RUNTIME_IMPORT = "using Markdown"
const MARKDOWN_SCOPED_IMPORT = "using ._SourcebooksMarkdown: @md_str"

"""
    automatic_project_preamble(name)

Return the entry-file lines that make Markdown available to the workbook in
plain Julia. A module named `Markdown` cannot import the standard library under
its own name, so it loads the standard library module into a private alias.
The parser and formatter treat these lines as runtime plumbing, not user
imports.
"""
function automatic_project_preamble(name::AbstractString)
    if name == "Markdown"
        return String[
            "const _SourcebooksMarkdown = Base.require(Base.PkgId(Base.UUID(\"$MARKDOWN_STDLIB_UUID\"), \"Markdown\"))",
            MARKDOWN_SCOPED_IMPORT,
        ]
    end
    return String[MARKDOWN_RUNTIME_IMPORT]
end

is_automatic_markdown_import(line::AbstractString) =
    strip(line) in (MARKDOWN_RUNTIME_IMPORT, MARKDOWN_SCOPED_IMPORT)

"""
    parse_project(text; filename="<project>")

Parse the text of a `src/<Name>.jl` entry file. The parser reads the module
name, version, imports, and sheet includes. It does not run the module or any
cell. Automatic Markdown runtime lines stay out of the parsed imports.
"""
function parse_project(text::AbstractString; filename::AbstractString="<project>")
    lines = source_lines(text)

    module_index = findfirst(line -> occursin(r"^\s*module\s+\S+\s*$", line), lines)
    module_index === nothing && throw(ArgumentError("$filename: no module line"))

    module_match = match(r"^\s*module\s+(\S+)\s*$", lines[module_index])
    name = String(module_match.captures[1])

    module_end = 0
    for index in (module_index + 1):length(lines)
        if strip(lines[index]) == "end"
            module_end = index
            break
        end
    end
    module_end == 0 && throw(ArgumentError("$filename: module $name has no end"))

    imports = String[]
    includes = String[]
    disabled_sheets = Set{String}()
    for line in lines[(module_index + 1):(module_end - 1)]
        stripped = strip(line)
        isempty(stripped) && continue

        included = match(INCLUDED_SHEET_RE, line)
        if included !== nothing
            push!(includes, String(included.captures[1]))
            continue
        end
        disabled = match(DISABLED_SHEET_RE, line)
        if disabled !== nothing
            sheet_name = String(disabled.captures[1])
            push!(includes, sheet_name)
            push!(disabled_sheets, sheet_name)
            continue
        end
        if (startswith(stripped, "using ") || startswith(stripped, "import ")) &&
               !is_automatic_markdown_import(stripped)
            push!(imports, stripped)
        end
    end

    version = something(source_version(lines, module_index - 1), "0.1.0")

    folders = String[]
    folder_index = findfirst(line -> strip(line) == SOLUTION_FOLDERS_HEADER, lines)
    if folder_index !== nothing
        for line in lines[(folder_index + 1):end]
            stripped = strip(line)
            isempty(stripped) && continue
            matched = match(r"^#\s*[╠╟][─═]\s*(.+)$", stripped)
            matched === nothing && throw(ArgumentError(
                "$filename: invalid solution folder line $(repr(stripped))",
            ))
            push!(folders, String(matched.captures[1]))
        end
    end

    project = ProjectFile(name; version=version, imports=imports, includes=includes,
        folders=folders, disabled_sheets=disabled_sheets)
    return validate_project_order(project, filename)
end

"""
    format_project(project)

Write a `ProjectFile` as canonical entry file text.
"""
function format_project(project::ProjectFile)
    validate_project_order(project, "<project>")
    lines = String[
        "### A Sourcebooks.jl project ###",
        "# v$(project.version)",
        "",
        "module $(project.name)",
        "",
    ]

    append!(lines, automatic_project_preamble(project.name))
    push!(lines, "")

    imports = String[line for line in project.imports if !is_automatic_markdown_import(line)]
    append!(lines, imports)
    isempty(imports) || push!(lines, "")

    for included in project.includes
        if included in project.disabled_sheets
            push!(lines, "#= disabled include(\"$included\") =#")
        else
            push!(lines, "include(\"$included\")")
        end
    end
    isempty(project.includes) || push!(lines, "")

    push!(lines, "end")
    if !isempty(project.folders)
        push!(lines, "")
        push!(lines, SOLUTION_FOLDERS_HEADER)
        for folder in project.folders
            push!(lines, "# ╠═$folder")
        end
    end

    return join(lines, "\n") * "\n"
end

"""
    parse_sheet(text; name="sheet.jl", filename=name)

Parse the text of one Sourcebooks sheet file. The parser reads cell UUIDs,
code, layer metadata, disabled blocks, extra metadata, and display order. It
does not parse or run the cell code. Leading and trailing blank lines in cell
code may be trimmed.
"""
function parse_sheet(text::AbstractString; name::AbstractString="sheet.jl",
    filename::AbstractString=name)
    lines = source_lines(text)
    (!isempty(lines) && lines[1] == SHEET_HEADER) || throw(ArgumentError(
        "$filename: not a Sourcebooks.jl sheet",
    ))

    order_index = findlast(line -> strip(line) == CELL_ORDER_HEADER, lines)
    footer_index = something(order_index, length(lines) + 1)

    header_indices = Int[]
    for (index, line) in enumerate(lines)
        index >= footer_index && break
        occursin(CELL_HEADER_RE, line) && push!(header_indices, index)
    end

    version_stop = isempty(header_indices) ? footer_index - 1 : header_indices[1] - 1
    version = something(source_version(lines, version_stop), string(SOURCEBOOKS_VERSION))

    sheet_metadata_lines = String[]
    for line in lines[2:version_stop]
        stripped = strip(line)
        startswith(stripped, "# ╠═╡") || continue
        push!(sheet_metadata_lines, strip(chopprefix(stripped, "# ╠═╡")))
    end
    sheet_metadata = Dict{String,Any}()
    if !isempty(sheet_metadata_lines)
        sheet_metadata = try
            TOML.parse(join(sheet_metadata_lines, "\n"))
        catch error
            throw(ArgumentError(
                "$filename: invalid sheet header metadata: $(sprint(showerror, error))",
            ))
        end
    end
    kind_value = pop!(sheet_metadata, "kind", "calculation")
    if !(kind_value isa AbstractString || kind_value isa Symbol)
        throw(ArgumentError("$filename: sheet has a non-string kind"))
    end
    sheet_kind = Symbol(kind_value)
    sheet_kind in SHEET_KINDS || throw(ArgumentError(
        "$filename: unknown sheet kind $(repr(kind_value))",
    ))
    default_layer = String(default_cell_layer(sheet_kind))

    parts = NamedTuple[]
    seen_ids = Set{UUID}()
    for (position, start) in enumerate(header_indices)
        stop = position < length(header_indices) ? header_indices[position + 1] : footer_index
        header_match = match(CELL_HEADER_RE, lines[start])
        id = UUID(header_match.captures[1])
        id in seen_ids && throw(ArgumentError("$filename: duplicate cell $id"))
        push!(seen_ids, id)

        block = lines[(start + 1):(stop - 1)]
        metadata = Dict{String,Any}()
        index = 1
        while index <= length(block) && isempty(strip(block[index]))
            index += 1
        end

        metadata_lines = String[]
        while index <= length(block)
            stripped = strip(block[index])
            startswith(stripped, "# ╠═╡") || break
            push!(metadata_lines, strip(chopprefix(stripped, "# ╠═╡")))
            index += 1
        end

        if !isempty(metadata_lines)
            metadata = try
                TOML.parse(join(metadata_lines, "\n"))
            catch error
                throw(ArgumentError(
                    "$filename: invalid metadata for cell $id: $(sprint(showerror, error))",
                ))
            end
        end

        while index <= length(block) && isempty(strip(block[index]))
            index += 1
        end

        code_lines = block[index:end]
        while !isempty(code_lines) && isempty(strip(last(code_lines)))
            pop!(code_lines)
        end

        escaped = false
        if length(code_lines) >= 2 && strip(last(code_lines)) == COMMENTED_CELL_END
            header = strip(first(code_lines))
            escaped = header == ESCAPED_CELL_HEADER
            if escaped || header == COMMENTED_CELL_HEADER
                code_lines = code_lines[2:(end - 1)]
            end
        end
        if escaped && length(code_lines) != 1
            throw(ArgumentError("$filename: expected one line of escaped source for cell $id"))
        end
        code = escaped ? unescape_string(only(code_lines)) : join(code_lines, "\n")

        layer_value = pop!(metadata, "layer", default_layer)
        if !(layer_value isa AbstractString || layer_value isa Symbol)
            throw(ArgumentError("$filename: cell $id has a non-string layer"))
        end
        layer = Symbol(layer_value)
        layer in CELL_LAYERS || throw(ArgumentError(
            "$filename: cell $id has unknown layer $(repr(layer_value))",
        ))

        disabled_value = pop!(metadata, "disabled", false)
        if !(disabled_value isa Bool)
            throw(ArgumentError("$filename: cell $id has a non-boolean disabled flag"))
        end

        push!(parts, (
            id=id,
            code=code,
            layer=layer,
            disabled=disabled_value,
            metadata=metadata,
        ))
    end

    folded_ids = Set{UUID}()
    display_order = UUID[]
    if order_index !== nothing
        for line in lines[(order_index + 1):end]
            stripped = strip(line)
            isempty(stripped) && continue

            matched = match(CELL_ORDER_ENTRY_RE, stripped)
            matched === nothing && throw(ArgumentError(
                "$filename: invalid cell order line $(repr(stripped))",
            ))
            id = UUID(matched.captures[2])
            push!(display_order, id)
            matched.captures[1] == "╟─" && push!(folded_ids, id)
        end
    end

    if isempty(display_order)
        append!(display_order, (part.id for part in parts))
    end

    display_ids = Set(display_order)
    length(display_ids) == length(display_order) || throw(ArgumentError(
        "$filename: duplicate cell in display order",
    ))

    part_ids = Set(part.id for part in parts)
    for id in display_order
        id in part_ids || throw(ArgumentError(
            "$filename: display order names unknown cell $id",
        ))
    end
    for part in parts
        if !(part.id in display_ids)
            push!(display_order, part.id)
            push!(display_ids, part.id)
        end
    end

    cells = Cell[
        Cell(part.code; id=part.id, sheet=name, layer=part.layer,
            folded=part.id in folded_ids, disabled=part.disabled,
            metadata=part.metadata)
        for part in parts
    ]

    return SheetFile(name; version=version, kind=sheet_kind, metadata=sheet_metadata,
        cells=cells, display_order=display_order)
end

function cell_metadata_lines(cell::Cell, default_layer::Symbol)
    metadata = Dict{String,Any}()
    cell.layer === default_layer || (metadata["layer"] = String(cell.layer))
    cell.disabled && (metadata["disabled"] = true)
    for (key, value) in cell.metadata
        key in ("layer", "disabled") && continue
        metadata[key] = value
    end
    isempty(metadata) && return String[]

    text = strip(sprint(io -> TOML.print(io, metadata; sorted=true)))
    isempty(text) && return String[]
    return ["# ╠═╡ $line" for line in split(text, '\n')]
end

"""
    format_sheet(sheet; commented=())

Write a `SheetFile` as canonical Sourcebooks sheet text. Wrap disabled cells
and cell IDs in `commented` in block comments. Escape code if Julia cannot skip
it inside a block comment. The footer records display order and folded state.
"""
function format_sheet(sheet::SheetFile; commented=())
    cells_by_id = Dict{UUID,Cell}()
    for cell in sheet.cells
        haskey(cells_by_id, cell.id) && throw(ArgumentError(
            "$(sheet.name): duplicate cell id",
        ))
        cells_by_id[cell.id] = cell
    end

    display_ids = Set(sheet.display_order)
    length(display_ids) == length(sheet.display_order) || throw(ArgumentError(
        "$(sheet.name): duplicate cell in display order",
    ))

    for id in sheet.display_order
        haskey(cells_by_id, id) || throw(ArgumentError(
            "$(sheet.name): display order names unknown cell $id",
        ))
    end
    for cell in sheet.cells
        cell.id in display_ids || throw(ArgumentError(
            "$(sheet.name): display order omits cell $(cell.id)",
        ))
    end

    lines = String[SHEET_HEADER, "# v$(sheet.version)"]
    header_metadata = Dict{String,Any}()
    sheet.kind === :calculation || (header_metadata["kind"] = String(sheet.kind))
    for (key, value) in sheet.metadata
        key == "kind" && continue
        header_metadata[key] = value
    end
    if !isempty(header_metadata)
        text = strip(sprint(io -> TOML.print(io, header_metadata; sorted=true)))
        for line in split(text, '\n')
            push!(lines, "# ╠═╡ $line")
        end
    end
    push!(lines, "")

    default_layer = default_cell_layer(sheet.kind)
    for cell in sheet.cells
        push!(lines, "# ╔═╡ $(cell.id)")
        append!(lines, cell_metadata_lines(cell, default_layer))

        if cell.disabled || cell.id in commented
            body = isempty(cell.code) ? "" : cell.code * "\n"
            wrapped = "$COMMENTED_CELL_HEADER\n$body$COMMENTED_CELL_END"
            # Julia recognizes nested comment delimiters even inside quoted text.
            if !all(arg -> arg isa LineNumberNode, Meta.parseall(wrapped).args)
                escaped = replace(escape_string(cell.code), "#" => "\\x23")
                wrapped = "$ESCAPED_CELL_HEADER\n$escaped\n$COMMENTED_CELL_END"
            end
            push!(lines, wrapped)
        else
            append!(lines, isempty(cell.code) ? String[] : split(cell.code, '\n'))
        end

        push!(lines, "")
    end

    push!(lines, CELL_ORDER_HEADER)
    for id in sheet.display_order
        marker = cells_by_id[id].folded ? "# ╟─" : "# ╠═"
        push!(lines, marker * string(id))
    end

    return join(lines, "\n") * "\n"
end

"""
    read_project_file(path)

Read and parse one entry file.
"""
read_project_file(path::AbstractString) =
    parse_project(read(path, String); filename=path)

"""
    read_sheet_file(path; name=basename(path))

Read and parse one sheet file.
"""
read_sheet_file(path::AbstractString; name::AbstractString=basename(path)) =
    parse_sheet(read(path, String); name=name, filename=path)

"""
    write_project_file(path, project)

Write one entry file as canonical text.
"""
function write_project_file(path::AbstractString, project::ProjectFile)
    mkpath(dirname(path))
    write(path, format_project(project))
    return path
end

"""
    write_sheet_file(path, sheet)

Write one sheet file as canonical text.
"""
function write_sheet_file(path::AbstractString, sheet::SheetFile)
    mkpath(dirname(path))
    write(path, format_sheet(sheet))
    return path
end

"""
    read_project_files(root)

Read `Project.toml` and every included sheet under `root`. The result keeps the
sheet include order from `src/<Name>.jl`.
"""
function read_project_files(root::AbstractString)
    root = abspath(root)
    src = joinpath(root, "src")
    project_toml = joinpath(root, "Project.toml")

    name = if isfile(project_toml)
        data = TOML.parsefile(project_toml)
        haskey(data, "name") || throw(ArgumentError("$project_toml has no name"))
        String(data["name"])
    else
        entries = filter(file -> endswith(file, ".jl"), readdir(src))
        length(entries) == 1 || throw(ArgumentError(
            "$src must hold one entry file when $project_toml is missing",
        ))
        splitext(only(entries))[1]
    end

    project = read_project_file(joinpath(src, name * ".jl"))
    sheets = SheetFile[
        read_sheet_file(joinpath(src, included); name=included)
        for included in project.includes
    ]

    return ProjectSource(root, project, sheets)
end

function validate_sheet_path(name::String)
    components = split(name, '/')
    if !endswith(name, ".jl") || isabspath(name) ||
       any(part -> isempty(part) || part in (".", "..") || part != strip(part), components) ||
       any(c -> iscntrl(c) || c in ('\\', '"', '$', ':'), name)
        throw(ArgumentError("Invalid sheet path $(repr(name)). Use a relative .jl path under src/."))
    end
end

function project_file_contents(source::ProjectSource, root::AbstractString; commented=())
    src = joinpath(root, "src")
    entry = source.project.name * ".jl"
    validate_sheet_path(entry)
    files = Pair{String,String}[joinpath(src, entry) => format_project(source.project)]
    for sheet in source.sheets
        validate_sheet_path(sheet.name)
        push!(files, joinpath(src, sheet.name) => format_sheet(sheet; commented))
    end
    return files
end

function validate_write_paths(paths, root)
    unique_paths = Set(paths)
    length(unique_paths) == length(paths) || throw(ArgumentError("Project files share a path."))
    for path in paths
        if islink(path) || (ispath(path) && !(isfile(path) && iswritable(path)))
            throw(ArgumentError("Cannot write project file at $path."))
        end
        parent = dirname(path)
        while parent != root
            if parent in unique_paths || islink(parent) || (ispath(parent) && !isdir(parent))
                throw(ArgumentError("Cannot write a project file under $parent."))
            end
            parent = dirname(parent)
        end
    end
end

function replace_files(changes)
    staged = Tuple{String,String,Bool,Bool}[]
    published = 0
    retained = Set{String}()
    try
        for (path, text) in changes
            existing = isfile(path)
            removing = text === nothing
            parent = mkpath(dirname(path))
            staging = mktempdir(parent; prefix=".sourcebooks-", cleanup=false)
            push!(staged, (path, staging, existing, removing))
            next = joinpath(staging, "next")
            removing || write(next, text)
            if existing
                previous = joinpath(staging, "previous")
                cp(path, previous)
                mode = filemode(path) & 0o777
                chmod(previous, mode)
                removing || chmod(next, mode)
            end
        end
        for (path, staging, _, removing) in staged
            if removing
                Base.Filesystem.unlink(path)
            else
                Base.rename(joinpath(staging, "next"), path)
            end
            published += 1
        end
    catch err
        failures = CompositeException()
        push!(failures, err)
        for (path, staging, existing, _) in Iterators.reverse(@view staged[1:published])
            try
                if existing
                    Base.rename(joinpath(staging, "previous"), path)
                else
                    rm(path)
                end
            catch failure
                push!(retained, staging)
                push!(failures, failure)
            end
        end
        length(failures) == 1 && rethrow()
        throw(failures)
    finally
        for (_, staging) in staged
            staging in retained || rm(staging; recursive=true, force=true)
        end
    end
end

const PROJECT_WRITE_LOCK = ReentrantLock()

"""
    write_project_files(source, root=source.root; commented=(), removed=())

Write the entry file and every parsed sheet under `root/src`. Wrap cell IDs in
`commented` in block comments. Remove the obsolete sheets named in `removed`.
Prepare every change before publishing any of them.
"""
function write_project_files(source::ProjectSource, root::AbstractString=source.root;
    commented=(), removed=())
    target = dirname(joinpath(abspath(root), "src"))
    files = project_file_contents(source, target; commented)
    lock(PROJECT_WRITE_LOCK) do
        # The entry file must name existing sheets throughout the save.
        changes = Pair{String,Union{String,Nothing}}[file for file in Iterators.reverse(files)]
        for name in removed
            validate_sheet_path(name)
            path = joinpath(target, "src", name)
            if ispath(path) || islink(path)
                push!(changes, path => nothing)
            end
        end
        validate_write_paths(first.(changes), target)
        replace_files(changes)
    end
    return target
end

"""
    project_text_with_markdown_dependency(text, project_name)

Return updated `Project.toml` text that declares Markdown as a dependency, or
`nothing` when the file already has it or the workbook module is named
`Markdown`. Other metadata and comments stay in place when possible.
"""
function project_text_with_markdown_dependency(text::AbstractString,
    project_name::AbstractString,
)
    project_name == "Markdown" && return nothing
    data = try
        TOML.parse(text)
    catch
        return nothing
    end
    toml_name = get(data, "name", nothing)
    toml_name isa AbstractString && toml_name == "Markdown" && return nothing

    deps = get(data, "deps", nothing)
    deps isa AbstractDict && haskey(deps, "Markdown") && return nothing

    lines = split(String(text), '\n'; keepempty=true)
    header = findfirst(line -> occursin(r"^\s*\[deps\]\s*(#.*)?$", line), lines)
    dependency_line = "Markdown = \"$MARKDOWN_STDLIB_UUID\""
    if header !== nothing
        insert!(lines, header + 1, dependency_line)
        return join(lines, '\n')
    end

    if deps isa AbstractDict
        updated = Dict{String,Any}(data)
        merged = Dict{String,Any}(String(name) => value for (name, value) in deps)
        merged["Markdown"] = MARKDOWN_STDLIB_UUID
        updated["deps"] = merged
        return sprint(io -> TOML.print(io, updated; sorted=true))
    end

    base = String(text)
    isempty(base) || endswith(base, "\n") || (base *= "\n")
    separator = isempty(base) || endswith(base, "\n\n") ? "" : "\n"
    return base * separator * "[deps]\n$dependency_line\n"
end

"""
    ensure_project_markdown_dependency(root, project_name)

Add Markdown to the `Project.toml` dependencies under `root` when needed. A
missing `Project.toml` is left absent so export folders keep their layout.
"""
function ensure_project_markdown_dependency(root::AbstractString,
    project_name::AbstractString,
)
    project_toml = joinpath(String(root), "Project.toml")
    isfile(project_toml) || return false
    original = read(project_toml, String)
    updated = project_text_with_markdown_dependency(original, project_name)
    updated === nothing && return false
    replace_files([project_toml => updated])
    return true
end
