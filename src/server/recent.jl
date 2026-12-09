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

"""
    SourcebooksOptions

Typed launcher options. `port` is an exact port, and `nothing` lets the server
choose one. `port_hint` is the first port to try when `port` is `nothing`.
`recent_limit` caps the recent projects list. `theme` is `system`, `light`,
`dark`, or an imported theme file name. Options come from the config file, and
a `run` keyword overrides the matching option.
"""
Base.@kwdef struct SourcebooksOptions
    host::String = "127.0.0.1"
    port::Union{Nothing,Int} = nothing
    port_hint::Int = 1234
    launch_browser::Bool = true
    recent_limit::Int = RECENT_LIMIT
    theme::String = "system"
end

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
default location. The file holds the launcher options and the recent projects
list.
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
    config_option(data, config_path, key, default, valid, expected)

Return one validated config value. A missing key returns `default`. A bad value
logs a warning that names the file and the key, then returns `default`.
"""
function config_option(data, config_path::AbstractString, key::AbstractString, default, valid, expected)
    haskey(data, key) || return default
    raw = data[key]
    valid(raw) && return raw
    @warn "Ignoring invalid Sourcebooks option `$key`. Using the default." path=abspath(String(config_path)) key=key value=raw expected=expected default=default
    return default
end

"""
    load_options(config_path=default_config_path())

Read the launcher options from the config file. A missing file uses the
defaults. An invalid value falls back to its default and logs a warning, and a
malformed file falls back to all defaults, so a broken config never stops the
server.
"""
function load_options(config_path::AbstractString=default_config_path())
    defaults = SourcebooksOptions()
    isfile(config_path) || return defaults
    data = try
        TOML.parsefile(config_path)
    catch err
        @warn "Could not read the Sourcebooks config. Using default options." path=abspath(String(config_path)) exception=(err, catch_backtrace())
        return defaults
    end
    data isa AbstractDict || return defaults

    host = config_option(data, config_path, "host", defaults.host,
        value -> value isa AbstractString && !isempty(value), "a non-empty string")
    port = config_option(data, config_path, "port", defaults.port,
        value -> value isa Integer && 0 <= value <= 65535, "an integer from 0 to 65535")
    port_hint = config_option(data, config_path, "port_hint", defaults.port_hint,
        value -> value isa Integer && 0 <= value <= 65535, "an integer from 0 to 65535")
    launch_browser = config_option(data, config_path, "launch_browser", defaults.launch_browser,
        value -> value isa Bool, "true or false")
    recent_limit = config_option(data, config_path, "recent_limit", defaults.recent_limit,
        value -> value isa Integer && value >= 1, "an integer of at least 1")
    theme = config_option(data, config_path, "theme", defaults.theme,
        value -> value isa AbstractString && valid_theme_selection(String(value)),
        "system, light, dark, or a theme file name")

    return SourcebooksOptions(;
        host=String(host),
        port=port === nothing ? nothing : Int(port),
        port_hint=Int(port_hint),
        launch_browser=Bool(launch_browser),
        recent_limit=Int(recent_limit),
        theme=String(theme),
    )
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

function read_config_data(config_path::AbstractString)
    isfile(config_path) || return Dict{String,Any}()
    data = try
        TOML.parsefile(config_path)
    catch
        return Dict{String,Any}()
    end
    return data isa AbstractDict ? Dict{String,Any}(data) : Dict{String,Any}()
end

function write_config_data(data::AbstractDict, config_path::AbstractString)
    isdir(config_path) && throw(ArgumentError("The config path is a directory: $config_path."))
    mkpath(dirname(config_path))
    text = sprint(io -> TOML.print(io, data; sorted=true))
    temp = "$(config_path).$(uuid4()).tmp"
    try
        open(temp, "w") do io
            write(io, text)
        end
        Base.rename(temp, config_path)
    catch
        rm(temp; force=true)
        rethrow()
    end
    return data
end

function write_recent(recent::Vector{RecentProject}, config_path::AbstractString)
    data = read_config_data(config_path)
    data["recent"] = [
        Dict(
            "name" => entry.name,
            "root" => entry.root,
            "last_opened" => entry.last_opened,
        )
        for entry in recent
    ]
    write_config_data(data, config_path)
    return recent
end

"""
    clear_recent!(; config_path=default_config_path())

Replace the recent projects list with an empty list. Other config keys stay.
"""
function clear_recent!(; config_path::AbstractString=default_config_path())
    write_recent(RecentProject[], config_path)
    return RecentProject[]
end

"""
    forget_recent!(root; config_path=default_config_path())

Remove one project from the recent list. A missing entry leaves the list
unchanged, so a repeated forget request succeeds.
"""
function forget_recent!(root::AbstractString;
    config_path::AbstractString=default_config_path(),
)
    path = canonical_path(root)
    recent = RecentProject[
        entry for entry in read_recent(config_path)
        if !same_path(entry.root, path)
    ]
    write_recent(recent, config_path)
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
    record_recent!(root; name=project_name(root), config_path=default_config_path(),
        limit=RECENT_LIMIT, now=Dates.now())

Move one project to the top of the recent list and save the config. A repeated
project replaces its old entry. `limit` caps the number of entries.
"""
function record_recent!(root::AbstractString;
    name=project_name(root),
    config_path::AbstractString=default_config_path(),
    limit::Integer=RECENT_LIMIT,
    now::Dates.DateTime=Dates.now(),
)
    path = canonical_path(root)
    entry = RecentProject(String(name), path, Dates.format(now, TIMESTAMP_FORMAT))
    recent = RecentProject[
        other for other in read_recent(config_path)
        if !same_path(other.root, path)
    ]
    pushfirst!(recent, entry)
    length(recent) > limit && resize!(recent, limit)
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
