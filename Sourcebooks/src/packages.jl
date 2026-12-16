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

"""
    available_registries(; depots=Base.DEPOT_PATH)

Return the reachable package registries. Every Pkg registry call goes through
this helper so a Pkg upgrade changes one file.
"""
function available_registries(; depots=Base.DEPOT_PATH)
    registries = try
        Pkg.Registry.reachable_registries(; depots=depots)
    catch
        return Pkg.Registry.RegistryInstance[]
    end
    return registries
end

function reset_registry_cache!()
    lock(REGISTRY_NAMES_LOCK) do
        REGISTRY_NAMES[] = nothing
    end
    return nothing
end

function registry_package_names()
    return lock(REGISTRY_NAMES_LOCK) do
        if REGISTRY_NAMES[] === nothing
            names = String[]
            # Registry contents change when the user updates packages. A running
            # session keeps the list it saw at the first request.
            for registry in available_registries()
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
function registry_package_info(name::AbstractString; depots=Base.DEPOT_PATH)
    for registry in available_registries(depots=depots)
        uuids = Pkg.Registry.uuids_from_name(registry, String(name))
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
    registry_package_versions(name; depots=Base.DEPOT_PATH)

Return one entry for every reachable registry entry that shares `name`. A name
can map to more than one UUID, and several registries can list the same UUID.
Each entry carries the UUID, registry name, repository, newest-first release
list without yanked versions, and the latest release.
"""
function registry_package_versions(name::AbstractString; depots=Base.DEPOT_PATH)
    entries = Dict{String,Any}[]
    for registry in available_registries(depots=depots)
        uuids = Pkg.Registry.uuids_from_name(registry, String(name))
        isempty(uuids) && continue
        for uuid in uuids
            pkg = get(registry.pkgs, uuid, nothing)
            pkg === nothing && continue
            info = Pkg.Registry.registry_info(registry, pkg)
            versions = sort!(
                [v for (v, entry) in info.version_info if !entry.yanked];
                rev=true,
            )
            push!(entries, Dict{String,Any}(
                "name" => String(name),
                "uuid" => string(uuid),
                "registry" => string(registry.name),
                "repo" => something(info.repo, ""),
                "versions" => [string(v) for v in versions],
                "latest" => isempty(versions) ? "" : string(first(versions)),
            ))
        end
    end
    return entries
end

const PACKAGE_COMPAT_NAME = r"^[A-Za-z][A-Za-z0-9_]*$"

"""
    validate_compat_range(range)

Check one `[compat]` value with Pkg's semver parser and return it unchanged.
An invalid value throws `ArgumentError` before any file is touched.
"""
function validate_compat_range(range::AbstractString)
    text = String(range)
    isempty(strip(text)) && throw(ArgumentError("The compat range cannot be empty."))
    try
        Pkg.Types.semver_spec(text)
    catch err
        err isa InterruptException && rethrow()
        throw(ArgumentError("Invalid compat range $(repr(text))."))
    end
    return text
end

"""
    validate_project_toml_text(text)

Check that `text` parses as TOML and that every `[compat]` entry uses a valid
semver range. Return `text` unchanged or throw `ArgumentError`.
"""
function validate_project_toml_text(text::AbstractString)
    data = try
        TOML.parse(String(text))
    catch err
        err isa InterruptException && rethrow()
        throw(ArgumentError("Project.toml is not valid TOML: $(sprint(showerror, err))"))
    end
    compat = get(data, "compat", nothing)
    if compat isa AbstractDict
        for (name, range) in compat
            range isa AbstractString || throw(ArgumentError(
                "The compat entry for $(name) must be a string.",
            ))
            validate_compat_range(String(range))
        end
    elseif compat !== nothing
        throw(ArgumentError("The [compat] section must be a table."))
    end
    return String(text)
end

"""
    project_compat_entries(root)

Read the direct `[compat]` entries from `Project.toml`. A missing or malformed
file yields an empty map.
"""
function project_compat_entries(root::AbstractString)
    path = joinpath(root, "Project.toml")
    isfile(path) || return Dict{String,String}()
    data = try
        TOML.parsefile(path)
    catch
        return Dict{String,String}()
    end
    compat = get(data, "compat", nothing)
    compat isa AbstractDict || return Dict{String,String}()
    return Dict{String,String}(
        String(name) => String(range) for (name, range) in compat
        if range isa AbstractString
    )
end

function project_compat(root::AbstractString, name::AbstractString)
    return get(project_compat_entries(root), String(name), nothing)
end

function project_compat_text(text::AbstractString, name::AbstractString)
    data = try
        TOML.parse(String(text))
    catch
        return nothing
    end
    compat = get(data, "compat", nothing)
    compat isa AbstractDict || return nothing
    range = get(compat, String(name), nothing)
    return range isa AbstractString ? String(range) : nothing
end

"""
    compat_is_custom(range)

A picker-chosen version is written as one exact entry such as `=1.6.1`. Any
other non-empty range was written by hand or by another tool, so the picker
must show it as custom and leave it alone until the user clears it.
"""
function compat_is_custom(range::Union{Nothing,AbstractString})
    range === nothing && return false
    text = strip(String(range))
    isempty(text) && return false
    return !occursin(r"^=\s*\d+(?:\.\d+)*$", text)
end

function toml_string_literal(text::AbstractString)
    escaped = replace(String(text), '\\' => "\\\\", '"' => "\\\"")
    return '"' * escaped * '"'
end

"""
    project_text_with_compat(text, name, compat)

Return `Project.toml` text with one `[compat]` entry set to `compat`, or
removed when `compat` is `nothing`. The rest of the file, including comments
and key order, stays in place. Other metadata makes this edit fail with
`ArgumentError`.
"""
function project_text_with_compat(text::AbstractString, name::AbstractString,
    compat::Union{Nothing,AbstractString},
)
    occursin(PACKAGE_COMPAT_NAME, name) ||
        throw(ArgumentError("Invalid package name $(repr(name))."))
    if compat !== nothing
        validate_compat_range(compat)
    end
    source = String(text)
    lines = split(source, '\n'; keepempty=true)
    header = findfirst(line -> occursin(r"^\s*\[compat\]\s*(?:#.*)?$", line), lines)
    section_end = length(lines) + 1
    if header !== nothing
        for index in (header + 1):length(lines)
            if occursin(r"^\s*\[", lines[index])
                section_end = index
                break
            end
        end
    end
    key_pattern = Regex("^\\s*" * name * "\\s*=")
    if compat === nothing
        header === nothing && return source
        filtered = String[]
        removed = 0
        for (index, line) in enumerate(lines)
            if header < index < section_end && occursin(key_pattern, line)
                removed += 1
                continue
            end
            push!(filtered, line)
        end
        new_end = section_end - removed
        section_empty = all(isempty(strip(filtered[index]))
            for index in (header + 1):(new_end - 1))
        if section_empty
            deleteat!(filtered, header:(new_end - 1))
        end
        updated = join(filtered, '\n')
        return validate_project_toml_text(updated)
    end

    entry_line = name * " = " * toml_string_literal(compat)
    if header === nothing
        base = source
        isempty(base) || endswith(base, '\n') || (base *= "\n")
        separator = isempty(base) || endswith(base, "\n\n") ? "" : "\n"
        updated = base * separator * "[compat]\n" * entry_line * "\n"
        return validate_project_toml_text(updated)
    end
    existing = findfirst(
        index -> header < index < section_end && occursin(key_pattern, lines[index]),
        eachindex(lines),
    )
    if existing === nothing
        insert!(lines, section_end, entry_line)
    else
        lines[existing] = entry_line
    end
    updated = join(lines, '\n')
    return validate_project_toml_text(updated)
end

"""
    compat_choice_text(text, name, action; value="")

Apply one picker choice to `Project.toml` text. `action` is `"latest"`,
`"version"`, `"custom"`, or `"clear"`. `"latest"` removes only an exact
picker-written entry and refuses to touch a custom range. `"version"` writes
`=x.y.z`, and `"custom"` writes the validated text unchanged.
"""
function compat_choice_text(text::AbstractString, name::AbstractString,
    action::AbstractString; value::AbstractString="",
)
    current = project_compat_text(text, name)
    if action == "latest"
        compat_is_custom(current) && throw(ArgumentError(
            "The custom compat range $(repr(current)) must be cleared explicitly.",
        ))
        return project_text_with_compat(text, name, nothing)
    elseif action == "clear"
        return project_text_with_compat(text, name, nothing)
    elseif action == "version"
        version = try
            VersionNumber(strip(String(value)))
        catch err
            err isa InterruptException && rethrow()
            throw(ArgumentError("Invalid package version $(repr(value))."))
        end
        return project_text_with_compat(text, name, "=" * string(version))
    elseif action == "custom"
        validate_compat_range(value)
        return project_text_with_compat(text, name, String(value))
    end
    throw(ArgumentError("Unknown compat action $(repr(action))."))
end

"""
    project_writable(root)

Report whether the project environment files can be written. Both the directory
and `Project.toml` must be writable.
"""
function project_writable(root::AbstractString)
    project = joinpath(root, "Project.toml")
    return isfile(project) && iswritable(project) && iswritable(root)
end

"""
    package_versions_payload(root, name; depots=Base.DEPOT_PATH)

Collect the data that the version picker needs for one package.
"""
function package_versions_payload(root::AbstractString, name::AbstractString;
    depots=Base.DEPOT_PATH,
)
    clean = String(name)
    stdlib = clean in stdlib_package_names()
    entries = stdlib ? Dict{String,Any}[] :
        registry_package_versions(clean; depots=depots)
    compat = project_compat(root, clean)
    installed = get(project_dependency_versions(root), clean, "")
    return Dict{String,Any}(
        "name" => clean,
        "stdlib" => stdlib,
        "entries" => entries,
        "registry_installed" => !isempty(available_registries(depots=depots)),
        "compat" => something(compat, ""),
        "custom_compat" => compat_is_custom(compat),
        "version" => installed,
        "writable" => project_writable(root),
    )
end

"""
    environment_apply_command(root)

Build the child command that resolves and instantiates a project after its
environment files change.
"""
function environment_apply_command(root::AbstractString)
    expression = "using Pkg\nPkg.resolve()\nPkg.instantiate()"
    return `$(Base.julia_cmd()) --startup-file=no --color=yes --project=$(String(root)) -e $expression`
end

"""
    registry_add_command()

Build the child command that adds the General registry. The command uses the
user's default depot because registries are shared across projects.
"""
function registry_add_command()
    expression = "using Pkg\nPkg.Registry.add(\"General\")"
    return `$(Base.julia_cmd()) --startup-file=no --color=yes -e $expression`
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
            compat = project_compat(root, name)
            push!(entries, Dict{String,Any}("name" => name, "status" => "installed",
                "version" => dependencies[name], "repo" => "",
                "compat" => something(compat, ""),
                "custom_compat" => compat_is_custom(compat),
                "stdlib" => name in stdlibs))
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
    compat = project_compat_entries(root)
    stdlibs = stdlib_package_names()
    installed = [
        Dict{String,Any}(
            "name" => name,
            "version" => dependencies[name],
            "compat" => get(compat, name, ""),
            "custom_compat" => compat_is_custom(get(compat, name, nothing)),
            "stdlib" => name in stdlibs,
        )
        for name in sort!(collect(keys(dependencies)))
        if name != "Markdown"
    ]
    available = String[]
    for name in registry_package_names()
        haskey(dependencies, name) || push!(available, name)
    end
    return Dict{String,Any}(
        "installed" => installed,
        "available" => available,
        "writable" => project_writable(root),
        "registry_installed" => !isempty(available_registries()),
    )
end
