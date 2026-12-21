const THEME_SYSTEM = "system"

builtin_theme_dir(frontend_dir::AbstractString) = joinpath(String(frontend_dir), "themes")
builtin_theme_dir(state::ServerState) = builtin_theme_dir(state.frontend_dir)
themes_dir(state::ServerState) = joinpath(dirname(state.config_path), "themes")

function builtin_theme_id(filename::AbstractString)
    stem = filename[1:end-5]
    return stem == "light_vs" ? "light" : stem == "dark_vs" ? "dark" : stem
end

function builtin_theme_files(frontend_dir::AbstractString)
    directory = builtin_theme_dir(frontend_dir)
    isdir(directory) || return Dict{String,String}()
    files = Dict{String,String}()
    for name in readdir(directory)
        endswith(name, ".json") || continue
        isfile(joinpath(directory, name)) || continue
        files[builtin_theme_id(name)] = name
    end
    return files
end

builtin_theme_files(state::ServerState) = builtin_theme_files(state.frontend_dir)

"""
    valid_theme_selection(value, frontend_dir=default_frontend_dir())

Check a theme selection before it enters the config. The value is `system`,
one of the discovered built-in theme ids, or a flat `.json` file name in the
themes directory.
"""
function valid_theme_selection(value::AbstractString,
    frontend_dir::AbstractString=default_frontend_dir())
    value = String(value)
    value == THEME_SYSTEM && return true
    haskey(builtin_theme_files(frontend_dir), value) && return true
    return endswith(value, ".json") && basename(value) == value && value != ".json"
end

theme_roots(state::ServerState) = [themes_dir(state), builtin_theme_dir(state)]

function plain_json(value::AbstractDict)
    return Dict{String,Any}(string(key) => plain_json(item) for (key, item) in value)
end

function plain_json(value::AbstractVector)
    return Any[plain_json(item) for item in value]
end

plain_json(value) = value

"""
    strip_jsonc(text)

Remove `//` and `/* */` comments and trailing commas from JSON text. Strings
are preserved, including comment-like text and escaped quotes.
"""
function strip_jsonc(text::AbstractString)
    chars = collect(String(text))
    out = IOBuffer()
    index = 1
    in_string = false
    escaped = false
    while index <= length(chars)
        char = chars[index]
        if in_string
            print(out, char)
            if escaped
                escaped = false
            elseif char == '\\'
                escaped = true
            elseif char == '"'
                in_string = false
            end
            index += 1
        elseif char == '"'
            in_string = true
            print(out, char)
            index += 1
        elseif char == '/' && index < length(chars) && chars[index + 1] == '/'
            index += 2
            while index <= length(chars) && chars[index] != '\n'
                index += 1
            end
        elseif char == '/' && index < length(chars) && chars[index + 1] == '*'
            index += 2
            while index < length(chars) &&
                    !(chars[index] == '*' && chars[index + 1] == '/')
                index += 1
            end
            index = min(index + 2, length(chars) + 1)
        else
            print(out, char)
            index += 1
        end
    end
    return strip_trailing_commas(String(take!(out)))
end

function strip_trailing_commas(text::String)
    chars = collect(text)
    out = IOBuffer()
    index = 1
    in_string = false
    escaped = false
    while index <= length(chars)
        char = chars[index]
        if in_string
            print(out, char)
            if escaped
                escaped = false
            elseif char == '\\'
                escaped = true
            elseif char == '"'
                in_string = false
            end
            index += 1
        elseif char == '"'
            in_string = true
            print(out, char)
            index += 1
        elseif char == ','
            lookahead = index + 1
            while lookahead <= length(chars) && isspace(chars[lookahead])
                lookahead += 1
            end
            if lookahead <= length(chars) &&
                    (chars[lookahead] == '}' || chars[lookahead] == ']')
                index += 1
            else
                print(out, char)
                index += 1
            end
        else
            print(out, char)
            index += 1
        end
    end
    return String(take!(out))
end

"""
    parse_theme_document(text)

Parse one VS Code theme document. Comments and trailing commas are allowed.
"""
function parse_theme_document(text::AbstractString)
    parsed = try
        JSON.parse(strip_jsonc(text))
    catch err
        throw(ArgumentError(
            "The theme is not valid JSON with comments: $(sprint(showerror, err))",
        ))
    end
    parsed isa AbstractDict || throw(ArgumentError("The theme must be a JSON object."))
    return plain_json(parsed)
end

function parse_hex_color(value::AbstractString)
    text = lstrip(String(value), '#')
    length(text) in (3, 4, 6, 8) || return nothing
    length(text) in (3, 4) && (text = join((string(char, char) for char in text), ""))
    channels = try
        (
            parse(Int, text[1:2], base=16),
            parse(Int, text[3:4], base=16),
            parse(Int, text[5:6], base=16),
        )
    catch
        return nothing
    end
    return channels
end

function relative_luminance(rgb)
    function channel(value)
        scaled = value / 255
        return scaled <= 0.04045 ? scaled / 12.92 : ((scaled + 0.055) / 1.055)^2.4
    end
    red, green, blue = rgb
    return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
end

function infer_theme_type(colors::AbstractDict, fallback)
    background = get(colors, "editor.background", nothing)
    if background isa AbstractString
        rgb = parse_hex_color(background)
        if rgb !== nothing
            return relative_luminance(rgb) < 0.5 ? "dark" : "light"
        end
    end
    if fallback isa AbstractString && lowercase(fallback) in ("dark", "light")
        return lowercase(fallback)
    end
    return "light"
end

function theme_type(document::AbstractDict, colors::AbstractDict, fallback)
    value = get(document, "type", nothing)
    if value isa AbstractString && lowercase(value) in ("dark", "light")
        return lowercase(value)
    end
    return infer_theme_type(colors, fallback)
end

function theme_colors(document::AbstractDict)
    raw = get(document, "colors", nothing)
    raw === nothing && return Dict{String,Any}()
    raw isa AbstractDict || throw(ArgumentError("The theme colors must be an object."))
    colors = Dict{String,Any}()
    for (key, value) in raw
        value isa AbstractString ||
            throw(ArgumentError("Theme color $(repr(key)) must be text."))
        colors[string(key)] = String(value)
    end
    return colors
end

function theme_token_colors(document::AbstractDict)
    raw = get(document, "tokenColors", nothing)
    raw === nothing && return Any[]
    raw isa AbstractVector || throw(ArgumentError("The theme tokenColors must be a list."))
    tokens = Any[]
    for entry in raw
        entry isa AbstractDict ||
            throw(ArgumentError("Each theme token rule must be an object."))
        scope = get(entry, "scope", nothing)
        if scope !== nothing && !(scope isa AbstractString || scope isa AbstractVector)
            throw(ArgumentError("A theme token scope must be text or a list."))
        end
        settings = get(entry, "settings", nothing)
        settings isa AbstractDict ||
            throw(ArgumentError("Each theme token rule must have a settings object."))
        push!(tokens, plain_json(entry))
    end
    return tokens
end

function merge_theme_documents(parent, child::AbstractDict; fallback_type=nothing)
    colors = Dict{String,Any}()
    tokens = Any[]
    name = ""
    if parent !== nothing
        merge!(colors, parent["colors"])
        append!(tokens, parent["tokenColors"])
        name = parent["name"]
        fallback_type = parent["type"]
    end
    merge!(colors, theme_colors(child))
    append!(tokens, theme_token_colors(child))
    raw_name = get(child, "name", name)
    name = raw_name isa AbstractString ? String(raw_name) : String(name)
    type = theme_type(child, colors, fallback_type)
    return Dict{String,Any}(
        "name" => name,
        "type" => type,
        "colors" => colors,
        "tokenColors" => tokens,
    )
end

function canonical_theme_path(path::AbstractString)
    expanded = abspath(expanduser(String(path)))
    return ispath(expanded) ? realpath(expanded) : normpath(expanded)
end

function theme_path_allowed(path::AbstractString, roots)
    candidate = canonical_theme_path(path)
    separator = Base.Filesystem.path_separator
    for root in roots
        root_path = canonical_theme_path(root)
        if candidate == root_path || startswith(candidate, root_path * separator)
            return true
        end
    end
    return false
end

function resolve_theme_include(
    include::AbstractString,
    base_dir::AbstractString,
    roots;
    replacement=nothing,
)
    item = String(include)
    candidates = isabspath(item) ? [item] : [joinpath(base_dir, item)]
    if !isabspath(item) && length(roots) >= 2
        push!(candidates, joinpath(roots[2], item))
    end
    for candidate in candidates
        pending = replacement !== nothing && canonical_theme_path(candidate) == first(replacement)
        (pending || isfile(candidate)) || continue
        theme_path_allowed(candidate, roots) ||
            throw(ArgumentError("Theme include is outside the theme directories."))
        return candidate
    end
    throw(ArgumentError("Theme include not found: $(repr(item))."))
end

function load_theme_file(
    path::AbstractString,
    roots,
    seen::Set{String},
    fallback_type;
    replacement=nothing,
)
    resolved = canonical_theme_path(path)
    theme_path_allowed(resolved, roots) ||
        throw(ArgumentError("Theme path is outside the theme directories."))
    resolved in seen && throw(ArgumentError("Theme include cycle at $(basename(resolved))."))

    text = if replacement !== nothing && resolved == first(replacement)
        last(replacement)
    else
        isfile(resolved) || throw(ArgumentError("Theme file not found: $(basename(resolved))."))
        read(resolved, String)
    end
    document = parse_theme_document(text)
    parent = nothing
    include = get(document, "include", nothing)
    if include !== nothing
        includes = if include isa AbstractString
            [include]
        elseif include isa AbstractVector
            include
        else
            throw(ArgumentError("The theme include must be a path or a list of paths."))
        end
        for item in includes
            item isa AbstractString ||
                throw(ArgumentError("The theme include must be a path or a list of paths."))
            parent_path = resolve_theme_include(item, dirname(resolved), roots; replacement)
            branch_seen = copy(seen)
            push!(branch_seen, resolved)
            loaded = load_theme_file(parent_path, roots, branch_seen, fallback_type; replacement)
            parent = parent === nothing ? loaded : merge_theme_documents(parent, loaded)
        end
    end
    return merge_theme_documents(parent, document; fallback_type)
end

function builtin_theme_fallback_type(filename::AbstractString)
    lower = lowercase(filename)
    return startswith(lower, "dark") || startswith(lower, "hc_black") ? "dark" : "light"
end

function load_builtin_theme(
    state::ServerState,
    id::AbstractString,
    errors::Vector{String},
)
    filename = get(builtin_theme_files(state), id, nothing)
    if filename === nothing
        push!(errors, "Built-in theme $(repr(id)) was not found.")
        return nothing
    end
    path = joinpath(builtin_theme_dir(state), filename)
    theme = try
        load_theme_file(path, theme_roots(state), Set{String}(),
            builtin_theme_fallback_type(filename))
    catch err
        err isa InterruptException && rethrow()
        push!(errors, "Could not load the $(id) theme: $(sprint(showerror, err))")
        return nothing
    end
    theme["id"] = String(id)
    label = theme["name"]
    theme["label"] = isempty(label) ? String(id) : label
    return theme
end

function load_custom_theme(state::ServerState, filename::AbstractString)
    path = joinpath(themes_dir(state), filename)
    theme = load_theme_file(path, theme_roots(state), Set{String}(), "light")
    theme["id"] = String(filename)
    theme["label"] = String(filename)
    return theme
end

function imported_theme_names(state::ServerState)
    dir = themes_dir(state)
    isdir(dir) || return String[]
    return sort!([
        name for name in readdir(dir)
        if endswith(name, ".json") && isfile(joinpath(dir, name))
    ])
end

"""
    theme_payload(state)

The active theme, the discovered built-ins, the picker choices, and any load
error. For `system`, `theme` is `nothing` and the client picks light or dark.
"""
function theme_payload(state::ServerState)
    mode = state.options.theme
    errors = String[]
    files = builtin_theme_files(state)
    loaded = Dict{String,Any}()
    for id in sort!(collect(keys(files)))
        theme = load_builtin_theme(state, id, errors)
        theme === nothing || (loaded[id] = theme)
    end
    light = get(loaded, "light", nothing)
    dark = get(loaded, "dark", nothing)

    active = if mode == THEME_SYSTEM
        nothing
    elseif haskey(files, mode)
        get(loaded, mode, nothing)
    else
        try
            load_custom_theme(state, mode)
        catch err
            err isa InterruptException && rethrow()
            push!(errors, "Could not load theme $(repr(mode)): $(sprint(showerror, err))")
            nothing
        end
    end

    builtins = sort!([
        Dict("id" => id, "label" => theme["label"], "type" => theme["type"])
        for (id, theme) in loaded
    ], by=entry -> lowercase(entry["label"]))
    return Dict{String,Any}(
        "mode" => mode,
        "theme" => active,
        "light" => light,
        "dark" => dark,
        "builtins" => builtins,
        "imported" => imported_theme_names(state),
        "error" => isempty(errors) ? nothing : join(errors, " "),
    )
end

function persist_theme!(state::ServerState, value::String; accompanying_files=())
    data = read_config_data(state.config_path)
    data["theme"] = value
    write_config_data(data, state.config_path; accompanying_files)
    lock(state.lock) do
        options = state.options
        state.options = SourcebooksOptions(;
            host=options.host,
            port=options.port,
            port_hint=options.port_hint,
            launch_browser=options.launch_browser,
            recent_limit=options.recent_limit,
            theme=value,
        )
    end
    return nothing
end

"""
    set_theme!(state, selection)

Validate and persist one theme selection. A broken or missing theme file throws
before the config changes, so the previous theme stays active.
"""
function set_theme!(state::ServerState, selection::AbstractString)
    value = String(selection)
    valid_theme_selection(value, state.frontend_dir) ||
        throw(ArgumentError("Unknown theme $(repr(value))."))
    # Recent project updates use the same lock because both actions write config.toml.
    lock(state.load_lock) do
        if value != THEME_SYSTEM
            if haskey(builtin_theme_files(state), value)
                load_builtin_theme(state, value, String[])
            else
                load_custom_theme(state, value)
            end
        end
        persist_theme!(state, value)
    end
    return nothing
end

"""
    import_theme!(state, name, content)

Validate one uploaded theme and move it into the themes directory. A broken
theme throws and leaves the previous theme and the directory unchanged.
"""
function import_theme!(
    state::ServerState,
    name::AbstractString,
    content::AbstractString,
)
    filename = String(name)
    (endswith(filename, ".json") && basename(filename) == filename && filename != ".json") ||
        throw(ArgumentError("The theme name must be a .json file name."))
    lock(state.load_lock) do
        target = joinpath(themes_dir(state), filename)
        (islink(target) || (ispath(target) && !isfile(target))) &&
            throw(ArgumentError("Cannot replace the theme file at $target."))
        # Resolve includes against the destination so a replacement cannot inherit from itself.
        replacement = canonical_theme_path(target) => String(content)
        load_theme_file(target, theme_roots(state), Set{String}(), "light"; replacement)
        persist_theme!(state, filename; accompanying_files=(replacement,))
    end
    return nothing
end
