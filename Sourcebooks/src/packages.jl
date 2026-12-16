"""
    project_dependency_versions(root)

Read the direct dependencies from `Project.toml` and their versions from
`Manifest.toml`. A missing or malformed file yields an empty map, so the
imports pane still opens.
"""
function project_dependency_versions(root::AbstractString)
    project_path = joinpath(root, "Project.toml")
    isfile(project_path) || return Dict{String,String}()
    project = try
        TOML.parsefile(project_path)
    catch
        return Dict{String,String}()
    end
    deps = get(project, "deps", nothing)
    deps isa AbstractDict || return Dict{String,String}()
    versions = manifest_versions(root)
    return Dict{String,String}(String(name) => get(versions, String(name), "") for name in keys(deps))
end

function manifest_versions(root::AbstractString)
    manifest_path = joinpath(root, "Manifest.toml")
    isfile(manifest_path) || return Dict{String,String}()
    manifest = try
        TOML.parsefile(manifest_path)
    catch
        return Dict{String,String}()
    end
    versions = Dict{String,String}()
    deps = get(manifest, "deps", nothing)
    if deps isa AbstractDict
        for (name, entry) in deps
            # Julia 1.13 writes `[[deps.Name]]`, so TOML gives a one-item list.
            entry isa AbstractVector && !isempty(entry) && (entry = first(entry))
            entry isa AbstractDict || continue
            haskey(entry, "version") && (versions[String(name)] = string(entry["version"]))
        end
    end
    for (_, entries) in manifest
        entries isa AbstractVector || continue
        for entry in entries
            entry isa AbstractDict || continue
            haskey(entry, "name") && haskey(entry, "version") || continue
            versions[String(entry["name"])] = string(entry["version"])
        end
    end
    return versions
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

const REGISTRY_NAMES = Ref{Union{Nothing,Vector{String}}}(nothing)
const REGISTRY_NAMES_LOCK = ReentrantLock()

function registry_package_names()
    return lock(REGISTRY_NAMES_LOCK) do
        if REGISTRY_NAMES[] === nothing
            names = String[]
            # Registry contents change when the user updates packages. A running
            # session keeps the list it saw at the first request.
            registries = try
                Pkg.Registry.reachable_registries()
            catch
                Pkg.Registry.RegistryInstance[]
            end
            for registry in registries
                for entry in values(registry.pkgs)
                    push!(names, entry.name)
                end
            end
            REGISTRY_NAMES[] = sort!(unique!(names))
        end
        return copy(REGISTRY_NAMES[])
    end
end

function collect_import_package_names!(names, expr)
    expr isa Expr || return nothing
    if expr.head in (:using, :import)
        for item in expr.args
            path = Meta.isexpr(item, (:(:), :as)) ? first(item.args) : item
            Meta.isexpr(path, :.) && !isempty(path.args) || continue
            root = first(path.args)
            root isa Symbol || continue
            name = String(root)
            Base.isidentifier(name) && push!(names, name)
        end
    elseif expr.head !== :quote
        for arg in expr.args
            collect_import_package_names!(names, arg)
        end
    end
    return nothing
end

"""
    import_package_names(lines)

Return the root module name of every package that the import lines name, once
each, in the order they appear. The parser accepts `using A`, `using A, B`,
`using A: x, y`, `import A.B`, and `import A as B`. A relative import names no
package.
"""
import_package_names(lines) = import_package_names(join(lines, "\n"))
import_package_names(text::AbstractString) = import_package_names(Meta.parseall(text))

function import_package_names(expr::Expr)
    names = String[]
    collect_import_package_names!(names, expr)
    return unique!(names)
end

const STDLIB_NAMES = Ref{Union{Nothing,Set{String}}}(nothing)
const STDLIB_NAMES_LOCK = ReentrantLock()

function stdlib_package_names()
    return lock(STDLIB_NAMES_LOCK) do
        if STDLIB_NAMES[] === nothing
            names = Set(String(name) for (_, (name, _)) in Pkg.Types.stdlibs())
            STDLIB_NAMES[] = union!(names, ("Base", "Core"))
        end
        return STDLIB_NAMES[]
    end
end

"""
    registry_package_info(name)

Return the registry entry for one package name, or `nothing` when no reachable
registry lists it.
"""
function registry_package_info(name::AbstractString)
    registries = try
        Pkg.Registry.reachable_registries()
    catch
        return nothing
    end
    for registry in registries
        uuids = Pkg.Registry.uuids_from_name(registry, name)
        isempty(uuids) && continue
        entry = get(registry.pkgs, first(uuids), nothing)
        entry === nothing && continue
        return Pkg.Registry.registry_info(registry, entry)
    end
    return nothing
end

function latest_registry_version(info)
    versions = [v for (v, entry) in info.version_info if !entry.yanked]
    return isempty(versions) ? "" : string(maximum(versions))
end

"""
    import_status(root, lines)

Describe every package that the import lines name. `status` is `installed` for
a direct dependency, `stdlib` for a standard library, `missing` for a registry
package that the project does not list, and `unknown` for a name that no
registry lists. A missing entry carries the latest registered release and the
repository URL. Pkg picks a compatible release on Apply.
"""
function import_status(root::AbstractString, lines)
    dependencies = project_dependency_versions(root)
    stdlibs = stdlib_package_names()
    entries = Dict{String,Any}[]
    for name in import_package_names(lines)
        if haskey(dependencies, name)
            push!(entries, Dict{String,Any}("name" => name, "status" => "installed",
                "version" => dependencies[name], "repo" => ""))
        elseif name in stdlibs
            push!(entries, Dict{String,Any}("name" => name, "status" => "stdlib",
                "version" => "", "repo" => ""))
        else
            info = registry_package_info(name)
            if info === nothing
                push!(entries, Dict{String,Any}("name" => name, "status" => "unknown",
                    "version" => "", "repo" => ""))
            else
                push!(entries, Dict{String,Any}("name" => name, "status" => "missing",
                    "version" => latest_registry_version(info),
                    "repo" => something(info.repo, "")))
            end
        end
    end
    return entries
end

const PROJECT_SCAN_SKIP = Set((".git", ".svn", ".hg", "node_modules"))

"""
    project_entry_file(root)

The module entry file that the engine writes, `src/<Name>.jl`, or `nothing`
when `Project.toml` has no name.
"""
function project_entry_file(root::AbstractString)
    project_path = joinpath(root, "Project.toml")
    isfile(project_path) || return nothing
    project = try
        TOML.parsefile(project_path)
    catch
        return nothing
    end
    name = get(project, "name", nothing)
    name isa AbstractString || return nothing
    return normpath(joinpath(root, "src", name * ".jl"))
end

"""
    project_import_references(root, lines)

Every package name that the import lines or any `.jl` file in the project
mentions. The scan covers files that the engine does not manage, such as
`test/` and helper code. The module entry file is skipped, because it holds the
import lines that this Apply is about to replace.
"""
function project_import_references(root::AbstractString, lines)
    names = Set(import_package_names(lines))
    entry_file = project_entry_file(root)
    for (directory, dirs, files) in walkdir(root; onerror=throw)
        filter!(dir -> !(dir in PROJECT_SCAN_SKIP), dirs)
        for file in files
            endswith(file, ".jl") || continue
            path = normpath(joinpath(directory, file))
            path == entry_file && continue
            text = read(path, String)
            if startswith(text, SHEET_HEADER)
                sheet = parse_sheet(text; name=relpath(path, root), filename=path)
                for cell in sheet.cells
                    union!(names, import_package_names(cell.code))
                end
            else
                expr = Meta.parseall(text; filename=path)
                find_parse_error(expr) === nothing || return nothing
                union!(names, import_package_names(expr))
            end
        end
    end
    return names
end

function project_protected_dependencies(root::AbstractString)
    project_path = joinpath(root, "Project.toml")
    isfile(project_path) || return Set{String}()
    project = try
        TOML.parsefile(project_path)
    catch
        return Set{String}()
    end
    # Markdown is a runtime dependency even without a user import line.
    protected = Set{String}(("Markdown",))
    for section in ("extras", "weakdeps")
        entries = get(project, section, nothing)
        entries isa AbstractDict || continue
        for name in keys(entries)
            push!(protected, String(name))
        end
    end
    return protected
end

"""
    unreferenced_dependencies(root, lines)

Direct dependencies that nothing in the project references. A name in
`[extras]` or `[weakdeps]` is never removed, because a test or a weak
dependency target can need it without a sheet using it. Markdown is never
removed because every workbook uses it at runtime.
"""
function unreferenced_dependencies(root::AbstractString, lines)
    dependencies = project_dependency_versions(root)
    isempty(dependencies) && return String[]
    protected = project_protected_dependencies(root)
    referenced = project_import_references(root, lines)
    referenced === nothing && return String[]
    return sort!([name for name in keys(dependencies)
        if !(name in protected) && !(name in referenced)])
end

"""
    import_sync_command(root, additions, removals)

Build the child command that removes unused dependencies, adds the missing
ones, writes a `~M.m.p` compat entry for each addition, then resolves and
instantiates the project.
"""
function import_sync_command(root::AbstractString, additions, removals)
    add = "[" * join(repr.(String.(additions)), ", ") * "]"
    remove = "[" * join(repr.(String.(removals)), ", ") * "]"
    steps = String[]
    isempty(removals) || push!(steps, "Pkg.rm($remove)")
    if !isempty(additions)
        push!(steps, "Pkg.add($add)")
        push!(steps, """
            deps = Pkg.dependencies()
            for name in $add
                version = deps[Pkg.project().dependencies[name]].version
                Pkg.compat(name, "~" * string(Base.thispatch(version)))
            end
            """)
    end
    push!(steps, "Pkg.resolve()")
    push!(steps, "Pkg.instantiate()")
    expression = "using Pkg\n" * join(steps, "\n")
    return `$(Base.julia_cmd()) --startup-file=no --color=yes --project=$(joinpath(root, "Project.toml")) -e $expression`
end

"""
    package_inventory(root)

Return the direct dependencies and the registry names that are not yet in the
project. The result feeds the Imports pane completion list and its status
icons. The automatic Markdown dependency is omitted because users do not manage
it in the Imports pane.
"""
function package_inventory(root::AbstractString)
    dependencies = project_dependency_versions(root)
    installed = [
        Dict{String,Any}("name" => name, "version" => dependencies[name])
        for name in sort!(collect(keys(dependencies)))
        if name != "Markdown"
    ]
    available = String[]
    for name in registry_package_names()
        haskey(dependencies, name) || push!(available, name)
    end
    return Dict{String,Any}("installed" => installed, "available" => available)
end
