"""
    RecentProject

One entry in the local recent projects list. `root` is the absolute project
directory, `name` is the package name, and `last_opened` is an ISO 8601
timestamp.
"""
struct RecentProject
    name::String
    root::String
    last_opened::String
end

const RECENT_LIMIT = 20
const TIMESTAMP_FORMAT = dateformat"yyyy-mm-ddTHH:MM:SS"

function canonical_path(root::AbstractString)
    expanded = abspath(expanduser(String(root)))
    # Strip trailing separators while keeping filesystem roots valid.
    return normpath(dirname(joinpath(expanded, "Project.toml")))
end

function same_path(left::AbstractString, right::AbstractString)
    a = canonical_path(left)
    b = canonical_path(right)
    if ispath(a) && ispath(b)
        try
            return realpath(a) == realpath(b)
        catch
            # Fall back to normalized text when realpath fails on broken links.
        end
    end
    return a == b
end

"""
    default_config_path()

Return the path of the user config file. `SOURCEBOOKS_CONFIG` overrides the
default location. The file holds the recent projects list.
"""
function default_config_path()
    override = get(ENV, "SOURCEBOOKS_CONFIG", "")
    isempty(override) || return abspath(expanduser(override))

    base = if Sys.iswindows()
        appdata = get(ENV, "APPDATA", "")
        isempty(appdata) ? joinpath(homedir(), "AppData", "Roaming") : appdata
    elseif Sys.isapple()
        joinpath(homedir(), "Library", "Application Support")
    else
        xdg = get(ENV, "XDG_CONFIG_HOME", "")
        isempty(xdg) ? joinpath(homedir(), ".config") : xdg
    end
    return joinpath(base, "Sourcebooks", "config.toml")
end

"""
    read_recent(config_path=default_config_path())

Read the recent projects list. A missing or malformed file reads as an empty
list, so a broken config never stops the server.
"""
function read_recent(config_path::AbstractString=default_config_path())
    isfile(config_path) || return RecentProject[]
    config = try
        TOML.parsefile(config_path)
    catch
        return RecentProject[]
    end

    entries = get(config, "recent", Any[])
    entries isa AbstractVector || return RecentProject[]
    recent = RecentProject[]
    for entry in entries
        entry isa AbstractDict || continue
        # Older files used `path` for the project directory.
        root = get(entry, "root", get(entry, "path", nothing))
        root isa AbstractString || continue
        clean_root = canonical_path(root)
        raw_name = get(entry, "name", nothing)
        name = raw_name isa AbstractString && !isempty(raw_name) ? String(raw_name) : basename(clean_root)
        raw_opened = get(entry, "last_opened", nothing)
        opened = raw_opened isa AbstractString ? String(raw_opened) : ""
        push!(recent, RecentProject(name, clean_root, opened))
    end
    return recent
end

function write_recent(recent::Vector{RecentProject}, config_path::AbstractString)
    mkpath(dirname(config_path))
    data = Dict(
        "recent" => [
            Dict(
                "name" => entry.name,
                "root" => entry.root,
                "last_opened" => entry.last_opened,
            )
            for entry in recent
        ],
    )
    text = sprint(io -> TOML.print(io, data; sorted=true))
    temp = "$(config_path).$(uuid4()).tmp"
    try
        open(temp, "w") do io
            write(io, text)
        end
        mv(temp, config_path; force=true)
    catch
        rm(temp; force=true)
        rethrow()
    end
    return recent
end

"""
    project_name(root)

Read the package name from `Project.toml`. Fall back to the directory name.
"""
function project_name(root::AbstractString)
    clean = canonical_path(root)
    project_toml = joinpath(clean, "Project.toml")
    if isfile(project_toml)
        config = try
            TOML.parsefile(project_toml)
        catch
            nothing
        end
        name = config === nothing ? nothing : get(config, "name", nothing)
        name isa AbstractString && !isempty(name) && return String(name)
    end
    return basename(clean)
end

"""
    record_recent!(root; name=project_name(root), config_path=default_config_path(), now=Dates.now())

Move one project to the top of the recent list and save the config. A repeated
project replaces its old entry.
"""
function record_recent!(root::AbstractString;
    name=project_name(root),
    config_path::AbstractString=default_config_path(),
    now::Dates.DateTime=Dates.now(),
)
    path = canonical_path(root)
    entry = RecentProject(String(name), path, Dates.format(now, TIMESTAMP_FORMAT))
    recent = RecentProject[
        other for other in read_recent(config_path)
        if !same_path(other.root, path)
    ]
    pushfirst!(recent, entry)
    length(recent) > RECENT_LIMIT && resize!(recent, RECENT_LIMIT)
    write_recent(recent, config_path)
    return entry
end

function recent_payload(entry::RecentProject)
    return Dict(
        "name" => entry.name,
        "root" => entry.root,
        "last_opened" => entry.last_opened,
    )
end
