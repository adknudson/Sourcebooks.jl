const MAX_TEXT_BYTES = 1_048_576
const MAX_PROJECT_TREE_ENTRIES = 5_000
const HIDDEN_PROJECT_NAMES = Set((".git", ".sourcebooks.user"))
const HEAVY_PROJECT_NAMES = Set(("node_modules", ".CondaPkg", ".venv", "venv", "__pycache__", ".cache"))

"""
    safe_project_path(root, relative)

Turn a project-relative path into an absolute path, or throw when the path is
absolute, leaves the root, or passes through a symbolic link.
"""
function safe_project_path(root::AbstractString, relative::AbstractString)
    root = canonical_path(root)
    raw = String(relative)
    isempty(raw) && return root
    occursin('\0', raw) && throw(ArgumentError("Invalid file path."))
    isabspath(raw) && throw(ArgumentError("File paths must be relative to the project."))
    parts = split(replace(raw, '\\' => '/'), '/')
    any(part -> part in ("", ".", ".."), parts) && throw(ArgumentError("Invalid file path."))
    candidate = normpath(joinpath(root, parts...))
    separator = string(Base.Filesystem.path_separator)
    (candidate == normpath(root) || startswith(candidate, normpath(root) * separator)) ||
        throw(ArgumentError("File paths must stay inside the project."))

    current = normpath(root)
    for part in parts
        current = joinpath(current, part)
        islink(current) && throw(ArgumentError("Symbolic links are not supported."))
    end
    return candidate
end

function file_mtime(path::AbstractString)
    return Dates.format(Dates.unix2datetime(stat(path).mtime), TIMESTAMP_FORMAT)
end

function relative_project_path(root::AbstractString, path::AbstractString)
    path == root && return ""
    relative = relpath(path, root)
    return replace(relative, '\\' => '/')
end

function build_project_tree(root, path, show_hidden, counter, limit, truncated)
    islink(path) && return nothing
    relative = relative_project_path(root, path)
    if isdir(path)
        entry = Dict{String,Any}(
            "name" => path == root ? basename(root) : basename(path),
            "path" => relative,
            "kind" => "dir",
            "children" => Any[],
        )
        names = try
            readdir(path)
        catch
            String[]
        end
        paths = [joinpath(path, name) for name in names]
        sort!(paths; by=child -> (isdir(child) ? 0 : 1, lowercase(basename(child))))
        for child in paths
            name = basename(child)
            islink(child) && continue
            if isdir(child)
                (name in HEAVY_PROJECT_NAMES || (!show_hidden && startswith(name, "."))) && continue
            elseif !show_hidden && (startswith(name, ".") || name in HEAVY_PROJECT_NAMES)
                continue
            end
            counter[] >= limit && (truncated[] = true; break)
            counter[] += 1
            built = build_project_tree(root, child, show_hidden, counter, limit, truncated)
            built === nothing || push!(entry["children"], built)
        end
        return entry
    elseif isfile(path)
        stats = try
            stat(path)
        catch
            return nothing
        end
        return Dict{String,Any}(
            "name" => basename(path),
            "path" => relative,
            "kind" => "file",
            "size" => Int(stats.size),
            "mtime" => Dates.format(Dates.unix2datetime(stats.mtime), TIMESTAMP_FORMAT),
        )
    end
    return nothing
end

"""
    project_file_tree(root; show_hidden=false, limit=MAX_PROJECT_TREE_ENTRIES)

List one project as a sorted tree. Directories come first, symbolic links are
skipped, and the entry cap reports `truncated` instead of failing.
"""
function project_file_tree(root::AbstractString; show_hidden::Bool=false,
    limit::Integer=MAX_PROJECT_TREE_ENTRIES,
)
    clean = canonical_path(root)
    isdir(clean) || throw(ArgumentError("Project directory not found: $clean."))
    counter = Ref(0)
    truncated = Ref(false)
    tree = build_project_tree(clean, clean, show_hidden, counter, limit, truncated)
    return Dict{String,Any}("tree" => tree, "truncated" => truncated[])
end

function decode_text_bytes(bytes)
    raw = String(bytes)
    isvalid(raw) && return raw, false
    # Julia strings can hold invalid UTF-8. Replace each invalid character so
    # the browser always receives valid JSON text.
    output = IOBuffer()
    for char in raw
        print(output, isvalid(char) ? char : '\ufffd')
    end
    return String(take!(output)), true
end

"""
    read_text_file_payload(root, relative; limit=MAX_TEXT_BYTES)

Read one project file as UTF-8 text. The read is capped, binary content is
reported without text, and a file that changes during the read raises a retry
error.
"""
function read_text_file_payload(root::AbstractString, relative::AbstractString;
    limit::Integer=MAX_TEXT_BYTES,
)
    path = safe_project_path(root, relative)
    isfile(path) || throw(ArgumentError("File not found: $(relative)."))
    before = try
        stat(path)
    catch
        throw(ArgumentError("File not found: $(relative)."))
    end
    size = Int(before.size)
    bytes = open(path, "r") do io
        read(io, min(size, limit))
    end
    after = try
        stat(path)
    catch
        throw(ArgumentError("The file changed while it was read. Try again."))
    end
    (size == Int(after.size) && before.mtime == after.mtime) || throw(ArgumentError(
        "The file changed while it was read. Try again.",
    ))

    binary = any(==(0x00), bytes)
    text = ""
    invalid_utf8 = false
    if !binary
        text, invalid_utf8 = decode_text_bytes(bytes)
    end
    return Dict{String,Any}(
        "path" => replace(String(relative), '\\' => '/'),
        "text" => text,
        "size" => size,
        "mtime" => Dates.format(Dates.unix2datetime(before.mtime), TIMESTAMP_FORMAT),
        "truncated" => size > limit,
        "binary" => binary,
        "invalid_utf8" => invalid_utf8,
    )
end
