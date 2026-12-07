"""
    ProjectFile

The `src/<Name>.jl` entry file of a Sourcebooks package. `imports` holds the
shared `using` and `import` lines in source order. `includes` holds the sheet
files in include order. `sheet_order` holds the sheet files in UI tab order.
"""
struct ProjectFile
    name::String
    version::String
    imports::Vector{String}
    includes::Vector{String}
    sheet_order::Vector{String}
end

function ProjectFile(name::AbstractString;
    version::AbstractString="0.1.0",
    imports=String[],
    includes=String[],
    sheet_order=includes,
)
    return ProjectFile(
        String(name),
        String(version),
        String[String(line) for line in imports],
        String[String(file) for file in includes],
        String[String(file) for file in sheet_order],
    )
end

"""
    SheetFile

One sheet `.jl` file. `cells` holds the cells in file order. `display_order`
holds cell UUIDs in UI display order. The `folded` flag on each cell controls
the footer marker.
"""
struct SheetFile
    name::String
    version::String
    cells::Vector{Cell}
    display_order::Vector{UUID}
end

function SheetFile(name::AbstractString;
    version::AbstractString="0.20.0",
    cells=Cell[],
    display_order=[cell.id for cell in cells],
)
    return SheetFile(
        String(name),
        String(version),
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
           a.sheet_order == b.sheet_order
end

Base.hash(project::ProjectFile, h::UInt) = hash(project.name, h)

function Base.:(==)(a::SheetFile, b::SheetFile)
    return a.name == b.name &&
           a.version == b.version &&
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
    length(unique(project.sheet_order)) == length(project.sheet_order) || throw(ArgumentError(
        "$filename: duplicate sheet in sheet order",
    ))

    for sheet in project.sheet_order
        sheet in project.includes || throw(ArgumentError(
            "$filename: sheet order names unknown sheet $sheet",
        ))
    end
    for sheet in project.includes
        sheet in project.sheet_order || throw(ArgumentError(
            "$filename: sheet order omits sheet $sheet",
        ))
    end

    return project
end

const UUID_PATTERN = "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
const CELL_HEADER_RE = Regex("^#\\s*╔═╡\\s*($UUID_PATTERN)\\s*\$")
const CELL_ORDER_ENTRY_RE = Regex("^#\\s*(╠═|╟─)\\s*($UUID_PATTERN)\\s*\$")
const CELL_ORDER_HEADER = "# ╔═╡ Cell order:"
const SHEET_ORDER_HEADER = "# ╔═╡ Sheet order:"
const INCLUDED_SHEET_RE = r"^\s*include\(\"([^\"]+)\"\)\s*$"

source_lines(text::AbstractString) = [rstrip(line, '\r') for line in split(String(text), '\n')]

function source_version(lines, stop::Int)
    for line in lines[1:stop]
        matched = match(r"^#\s*v([0-9][^\s]*)\s*$", line)
        matched === nothing || return String(matched.captures[1])
    end
    return nothing
end

"""
    parse_project(text; filename="<project>")

Parse the text of a `src/<Name>.jl` entry file. The parser reads the module
name, version, imports, sheet includes, and UI sheet order. It does not run the
module or any cell.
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
    for line in lines[(module_index + 1):(module_end - 1)]
        stripped = strip(line)
        isempty(stripped) && continue

        included = match(INCLUDED_SHEET_RE, line)
        if included !== nothing
            push!(includes, String(included.captures[1]))
        elseif startswith(stripped, "using ") || startswith(stripped, "import ")
            push!(imports, stripped)
        end
    end

    version = something(source_version(lines, module_index - 1), "0.1.0")

    sheet_order = String[]
    order_index = findfirst(line -> strip(line) == SHEET_ORDER_HEADER, lines)
    if order_index !== nothing
        for line in lines[(order_index + 1):end]
            stripped = strip(line)
            isempty(stripped) && continue

            matched = match(r"^#\s*[╠╟][─═]\s*(.+)$", stripped)
            matched === nothing && throw(ArgumentError(
                "$filename: invalid sheet order line $(repr(stripped))",
            ))
            push!(sheet_order, String(matched.captures[1]))
        end
    end

    if isempty(sheet_order)
        append!(sheet_order, includes)
    end

    project = ProjectFile(name; version=version, imports=imports, includes=includes,
        sheet_order=sheet_order)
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

    append!(lines, project.imports)
    isempty(project.imports) || push!(lines, "")

    for included in project.includes
        push!(lines, "include(\"$included\")")
    end
    isempty(project.includes) || push!(lines, "")

    push!(lines, "end")
    push!(lines, "")
    push!(lines, SHEET_ORDER_HEADER)
    for sheet in project.sheet_order
        push!(lines, "# ╠═$sheet")
    end

    return join(lines, "\n") * "\n"
end

"""
    parse_sheet(text; name="sheet.jl", filename=name)

Parse the text of one Pluto-format sheet file. The parser reads cell UUIDs,
code, layer metadata, disabled blocks, extra metadata, and display order. It
does not parse or run the cell code. Leading and trailing blank lines in cell
code may be trimmed.
"""
function parse_sheet(text::AbstractString; name::AbstractString="sheet.jl",
    filename::AbstractString=name)
    lines = source_lines(text)
    (!isempty(lines) && lines[1] == "### A Pluto.jl notebook ###") || throw(ArgumentError(
        "$filename: not a Pluto.jl notebook",
    ))

    order_index = findfirst(line -> strip(line) == CELL_ORDER_HEADER, lines)
    footer_index = something(order_index, length(lines) + 1)

    header_indices = Int[]
    for (index, line) in enumerate(lines)
        index >= footer_index && break
        occursin(CELL_HEADER_RE, line) && push!(header_indices, index)
    end

    version_stop = isempty(header_indices) ? footer_index - 1 : header_indices[1] - 1
    version = something(source_version(lines, version_stop), "0.20.0")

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

        if length(code_lines) >= 2 &&
           strip(first(code_lines)) == "#=╠═╡" &&
           strip(last(code_lines)) == "╠═╡ =#"
            # This wrapper also marks static-error cells, so it does not set `disabled`.
            code_lines = code_lines[2:(end - 1)]
        end
        code = join(code_lines, "\n")

        layer_value = pop!(metadata, "layer", "transform")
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

    return SheetFile(name; version=version, cells=cells, display_order=display_order)
end

function cell_metadata_lines(cell::Cell)
    metadata = Dict{String,Any}()
    cell.layer === :transform || (metadata["layer"] = String(cell.layer))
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

Write a `SheetFile` as canonical Pluto-format sheet text. Wrap disabled cells
and cell IDs in `commented` in block comments. The footer records display order
and folded state.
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

    lines = String["### A Pluto.jl notebook ###", "# v$(sheet.version)", ""]

    for cell in sheet.cells
        push!(lines, "# ╔═╡ $(cell.id)")
        append!(lines, cell_metadata_lines(cell))

        if cell.disabled || cell.id in commented
            body = isempty(cell.code) ? "" : cell.code * "\n"
            wrapped = "#=╠═╡\n$(body)╠═╡ =#"
            # Julia recognizes nested comment delimiters even inside quoted text.
            all(arg -> arg isa LineNumberNode, Meta.parseall(wrapped).args) || throw(ArgumentError(
                "Cannot comment out cell $(cell.id) in $(sheet.name). Check its block comment delimiters.",
            ))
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
    write_sheet_file(path, sheet; commented=())

Write one sheet file as canonical text. Cell IDs in `commented` are wrapped in
block comments.
"""
function write_sheet_file(path::AbstractString, sheet::SheetFile; commented=())
    mkpath(dirname(path))
    write(path, format_sheet(sheet; commented))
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

"""
    write_project_files(source, root=source.root; commented=())

Write the entry file and every parsed sheet under `root/src`. Cell IDs in
`commented` are wrapped in block comments in their sheet file.
"""
function write_project_files(source::ProjectSource, root::AbstractString=source.root;
    commented=())
    root = abspath(root)
    src = joinpath(root, "src")
    mkpath(src)

    write_project_file(joinpath(src, source.project.name * ".jl"), source.project)
    for sheet in source.sheets
        write_sheet_file(joinpath(src, sheet.name), sheet; commented)
    end

    return root
end
