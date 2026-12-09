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

"""
    package_inventory(root)

Return the direct dependencies and the registry names that are not yet in the
project. The result feeds the Imports pane completion list and its status icons.
"""
function package_inventory(root::AbstractString)
    dependencies = project_dependency_versions(root)
    installed = [
        Dict{String,Any}("name" => name, "version" => dependencies[name])
        for name in sort!(collect(keys(dependencies)))
    ]
    available = String[]
    for name in registry_package_names()
        haskey(dependencies, name) || push!(available, name)
    end
    return Dict{String,Any}("installed" => installed, "available" => available)
end
