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

function Base.:(==)(a::SheetFile, b::SheetFile)
    return a.name == b.name &&
           a.version == b.version &&
           a.cells == b.cells &&
           a.display_order == b.display_order
end

function Base.:(==)(a::ProjectSource, b::ProjectSource)
    return a.root == b.root && a.project == b.project && a.sheets == b.sheets
end

const CELL_HEADER_RE = r"^#\s*╔═╡\s*([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s*$"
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

            matched = match(r"^#\s*[╠╟][─═]\s*(\S+)\s*$", stripped)
            matched === nothing && break
            push!(sheet_order, String(matched.captures[1]))
        end
    end

    if isempty(sheet_order)
        append!(sheet_order, includes)
    end

    return ProjectFile(name; version=version, imports=imports, includes=includes,
        sheet_order=sheet_order)
end

"""
    format_project(project)

Write a `ProjectFile` as canonical entry file text.
"""
function format_project(project::ProjectFile)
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
does not parse or run the cell code.
"""
function parse_sheet(text::AbstractString; name::AbstractString="sheet.jl",
    filename::AbstractString=name)
    lines = source_lines(text)
    version = something(source_version(lines, length(lines)), "0.20.0")

    order_index = findfirst(line -> strip(line) == CELL_ORDER_HEADER, lines)
    footer_index = something(order_index, length(lines) + 1)

    header_indices = Int[]
    for (index, line) in enumerate(lines)
        index >= footer_index && break
        occursin(CELL_HEADER_RE, line) && push!(header_indices, index)
    end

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
        while index <= length(block)
            stripped = strip(block[index])
            if isempty(stripped)
                index += 1
                continue
            end
            startswith(stripped, "# ╠═╡") || break

            payload = strip(chopprefix(stripped, "# ╠═╡"))
            if !isempty(payload)
                parsed = try
                    TOML.parse(payload)
                catch error
                    throw(ArgumentError(
                        "$filename: invalid metadata for cell $id: $(sprint(showerror, error))",
                    ))
                end
                merge!(metadata, parsed)
            end
            index += 1
        end

        code_lines = block[index:end]
        while !isempty(code_lines) && isempty(strip(last(code_lines)))
            pop!(code_lines)
        end

        disabled_block = false
        code = join(code_lines, "\n")
        if startswith(code, "#=╠═╡") && endswith(code, "╠═╡ =#")
            disabled_block = true
            code = chopsuffix(chopprefix(code, "#=╠═╡"), "╠═╡ =#")
            code = strip(code, '\n')
            code_lines = isempty(code) ? String[] : split(code, '\n')
        end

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
            disabled=disabled_block || disabled_value,
            metadata=metadata,
        ))
    end

    folded_ids = Set{UUID}()
    display_order = UUID[]
    if order_index !== nothing
        for line in lines[(order_index + 1):end]
            stripped = strip(line)
            isempty(stripped) && continue

            matched = match(r"^#\s*(╠═|╟─)\s*([0-9a-fA-F-]{36})\s*$", stripped)
            matched === nothing && break
            id = UUID(matched.captures[2])
            push!(display_order, id)
            matched.captures[1] == "╟─" && push!(folded_ids, id)
        end
    end

    if isempty(display_order)
        append!(display_order, (part.id for part in parts))
    end

    length(unique(display_order)) == length(display_order) || throw(ArgumentError(
        "$filename: duplicate cell in display order",
    ))

    part_ids = Set(part.id for part in parts)
    for id in display_order
        id in part_ids || throw(ArgumentError(
            "$filename: display order names unknown cell $id",
        ))
    end
    for part in parts
        part.id in display_order || push!(display_order, part.id)
    end

    cells = Cell[
        Cell(part.code; id=part.id, sheet=name, layer=part.layer,
            folded=part.id in folded_ids, disabled=part.disabled,
            metadata=part.metadata)
        for part in parts
    ]

    return SheetFile(name; version=version, cells=cells, display_order=display_order)
end

function toml_metadata_line(key::AbstractString, value)
    text = strip(sprint(TOML.print, Dict(String(key) => value)))
    return "# ╠═╡ $text"
end

function cell_metadata_lines(cell::Cell)
    lines = String[]
    if cell.layer !== :transform
        push!(lines, toml_metadata_line("layer", String(cell.layer)))
    end
    cell.disabled && push!(lines, toml_metadata_line("disabled", true))
    for key in sort!(collect(keys(cell.metadata)))
        key in ("layer", "disabled") && continue
        push!(lines, toml_metadata_line(key, cell.metadata[key]))
    end
    return lines
end

"""
    format_sheet(sheet)

Write a `SheetFile` as canonical Pluto-format sheet text. Disabled cells are
wrapped in a block comment. The footer records display order and folded state.
"""
function format_sheet(sheet::SheetFile)
    cell_ids = UUID[cell.id for cell in sheet.cells]
    length(unique(cell_ids)) == length(cell_ids) || throw(ArgumentError(
        "$(sheet.name): duplicate cell id",
    ))
    length(unique(sheet.display_order)) == length(sheet.display_order) || throw(ArgumentError(
        "$(sheet.name): duplicate cell in display order",
    ))

    cells_by_id = Dict(cell.id => cell for cell in sheet.cells)
    for id in sheet.display_order
        haskey(cells_by_id, id) || throw(ArgumentError(
            "$(sheet.name): display order names unknown cell $id",
        ))
    end

    lines = String["### A Pluto.jl notebook ###", "# v$(sheet.version)", ""]

    for cell in sheet.cells
        push!(lines, "# ╔═╡ $(cell.id)")
        append!(lines, cell_metadata_lines(cell))

        if cell.disabled
            push!(lines, "#=╠═╡")
            append!(lines, isempty(cell.code) ? String[] : split(cell.code, '\n'))
            push!(lines, "╠═╡ =#")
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

"""
    write_project_files(source, root=source.root)

Write the entry file and every parsed sheet under `root/src`.
"""
function write_project_files(source::ProjectSource, root::AbstractString=source.root)
    root = abspath(root)
    src = joinpath(root, "src")
    mkpath(src)

    write_project_file(joinpath(src, source.project.name * ".jl"), source.project)
    for sheet in source.sheets
        write_sheet_file(joinpath(src, sheet.name), sheet)
    end

    return root
end
