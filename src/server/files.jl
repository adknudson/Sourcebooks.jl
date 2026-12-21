const MAX_TEXT_BYTES = 1_048_576
const MAX_PROJECT_IMAGE_BYTES = 8 * 1_048_576
const PROJECT_IMAGE_EXTENSIONS = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".svg")
const MAX_PROJECT_TREE_ENTRIES = 5_000
const HEAVY_PROJECT_NAMES = Set(("node_modules", ".CondaPkg", ".venv", "venv", "__pycache__", ".cache"))

project_wire_path(path::AbstractString) = Sys.iswindows() ? replace(path, '\\' => '/') : String(path)

"""
    safe_project_path(root, relative)

Turn a project-relative path into an absolute path, or throw when the path is
absolute, leaves the root, or passes through a symbolic link.
"""
function safe_project_path(root::AbstractString, relative::AbstractString)
    root = canonical_path(root)
    raw = project_wire_path(relative)
    isempty(raw) && return root
    occursin('\0', raw) && throw(ArgumentError("Invalid file path."))
    isabspath(raw) && throw(ArgumentError("File paths must be relative to the project."))
    parts = split(raw, '/')
    any(part -> part in ("", ".", ".."), parts) && throw(ArgumentError("Invalid file path."))
    if Sys.iswindows() && (occursin(':', raw) || any(part -> endswith(part, '.') || endswith(part, ' '), parts))
        throw(ArgumentError("Invalid file path."))
    end

    current = root
    for part in parts
        current = joinpath(current, part)
        islink(current) && throw(ArgumentError("Symbolic links are not supported."))
    end
    return current
end

function with_project_directory(f, path)
    if Sys.islinux() && isdir("/proc/self/fd")
        fs = Base.Filesystem
        dir = fs.open(path, fs.JL_O_RDONLY | fs.JL_O_DIRECTORY | fs.JL_O_NOFOLLOW)
        # The descriptor keeps child lookups in the directory that we opened.
        try
            return f("/proc/self/fd/$(reinterpret(Cint, fd(dir)))")
        finally
            close(dir)
        end
    end
    before = lstat(path)
    resolved = realpath(path)
    if !isdir(before) || relpath(resolved, path) != "."
        throw(ArgumentError("Symbolic links are not supported."))
    end
    result = f(path)
    after = lstat(path)
    if !isdir(after) || after.device != before.device || after.inode != before.inode || realpath(path) != resolved
        throw(ArgumentError("The directory changed while it was read. Try again."))
    end
    return result
end

function with_project_parent(f, path, parts, i=1)
    return with_project_directory(path) do dir
        child = joinpath(dir, parts[i])
        return i == length(parts) ? f(child) : with_project_parent(f, child, parts, i + 1)
    end
end

file_mtime(stats) = Dates.format(Dates.unix2datetime(stats.mtime), TIMESTAMP_FORMAT)

function project_tree_children(path, relative, show_hidden, counter, limit, truncated)
    children = Any[]
    with_project_directory(path) do dir
        entries = Tuple{String,Base.StatStruct}[]
        for name in readdir(dir; sort=false)
            !show_hidden && startswith(name, ".") && continue
            stats = lstat(joinpath(dir, name))
            if !(isdir(stats) || isfile(stats)) || (isdir(stats) && name in HEAVY_PROJECT_NAMES)
                continue
            end
            push!(entries, (name, stats))
        end
        sort!(entries; by=((name, stats),) -> (isdir(stats) ? 0 : 1, lowercase(name), name))
        for (name, stats) in entries
            counter[] >= limit && (truncated[] = true; break)
            counter[] += 1
            child_path = isempty(relative) ? name : "$relative/$name"
            if isdir(stats)
                nested = try
                    project_tree_children(joinpath(dir, name), child_path, show_hidden, counter, limit, truncated)
                catch err
                    err isa Union{Base.IOError,SystemError,ArgumentError} || rethrow()
                    continue
                end
                push!(children, Dict("name" => name, "path" => child_path, "kind" => "dir", "children" => nested))
            else
                push!(children, Dict(
                    "name" => name, "path" => child_path, "kind" => "file",
                    "size" => Int(stats.size), "mtime" => file_mtime(stats),
                ))
            end
        end
    end
    return children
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
    children = project_tree_children(realpath(clean), "", show_hidden, counter, limit, truncated)
    tree = Dict("name" => basename(clean), "path" => "", "kind" => "dir", "children" => children)
    return Dict{String,Any}("tree" => tree, "truncated" => truncated[])
end

function incomplete_utf8(char)
    bytes = codeunits(string(char))
    lead = first(bytes)
    width = if 0xc2 <= lead <= 0xdf
        2
    elseif 0xe0 <= lead <= 0xef
        3
    elseif 0xf0 <= lead <= 0xf4
        4
    else
        return false
    end
    length(bytes) < width || return false
    # Complete the character to distinguish a partial character from invalid bytes.
    completed = UInt8[bytes...]
    if length(completed) == 1
        push!(completed, lead == 0xe0 ? 0xa0 : lead == 0xf0 ? 0x90 : 0x80)
    end
    append!(completed, fill(0x80, width - length(completed)))
    return isvalid(String(completed))
end

function decode_text_bytes(bytes, truncated)
    raw = String(bytes)
    isvalid(raw) && return raw, false
    output = IOBuffer()
    invalid = false
    for i in eachindex(raw)
        char = raw[i]
        if isvalid(char)
            print(output, char)
        elseif !(truncated && i == lastindex(raw) && incomplete_utf8(char))
            print(output, '\ufffd')
            invalid = true
        end
    end
    return String(take!(output)), invalid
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
    clean = realpath(canonical_path(root))
    path = safe_project_path(clean, relative)
    expected = lstat(path)
    isfile(expected) || throw(ArgumentError("File not found: $(relative)."))
    retry = ArgumentError("The file changed while it was read. Try again.")
    revision(stats) = (stats.device, stats.inode, stats.size, stats.mtime, stats.ctime)
    bytes, before = try
        with_project_parent(clean, split(project_wire_path(relative), '/')) do child
            fs = Base.Filesystem
            io = fs.open(child, fs.JL_O_RDONLY | fs.JL_O_NOFOLLOW | fs.JL_O_NONBLOCK)
            try
                before = stat(io)
                isfile(before) && revision(before) == revision(expected) || throw(retry)
                count = min(Int(before.size), limit)
                bytes = read(io, count)
                length(bytes) == count && revision(stat(io)) == revision(before) || throw(retry)
                return bytes, before
            finally
                close(io)
            end
        end
    catch err
        err isa Union{Base.IOError,SystemError,EOFError} || rethrow()
        throw(retry)
    end
    current = try
        lstat(safe_project_path(clean, relative))
    catch err
        err isa Union{Base.IOError,SystemError,ArgumentError} || rethrow()
        throw(retry)
    end
    revision(current) == revision(before) || throw(retry)
    size = Int(before.size)
    truncated = size > limit

    binary = any(==(0x00), bytes)
    text = ""
    invalid_utf8 = false
    if !binary
        text, invalid_utf8 = decode_text_bytes(bytes, truncated)
    end
    return Dict{String,Any}(
        "path" => project_wire_path(relative),
        "text" => text,
        "size" => size,
        "mtime" => file_mtime(before),
        "revision" => join(revision(before), ':'),
        "truncated" => truncated,
        "binary" => binary,
        "invalid_utf8" => invalid_utf8,
    )
end

"""
    project_image_file(root, relative; limit=MAX_PROJECT_IMAGE_BYTES)

Read one supported image from a project for a Markdown preview. The path stays
inside the project, symbolic links are rejected, and the size is capped.
"""
function project_image_file(root::AbstractString, relative::AbstractString;
    limit::Integer=MAX_PROJECT_IMAGE_BYTES,
)
    clean = realpath(canonical_path(root))
    wire = project_wire_path(relative)
    extension = lowercase(splitext(wire)[2])
    extension in PROJECT_IMAGE_EXTENSIONS || throw(ArgumentError("Unsupported image type."))
    path = safe_project_path(clean, wire)
    expected = lstat(path)
    isfile(expected) || throw(ArgumentError("File not found: $(relative)."))
    Int(expected.size) <= limit || throw(ArgumentError(
        "The image is larger than $(limit) bytes.",
    ))
    retry = ArgumentError("The image changed while it was read. Try again.")
    revision(stats) = (stats.device, stats.inode, stats.size, stats.mtime, stats.ctime)
    bytes = try
        with_project_parent(clean, split(wire, '/')) do child
            fs = Base.Filesystem
            io = fs.open(child, fs.JL_O_RDONLY | fs.JL_O_NOFOLLOW | fs.JL_O_NONBLOCK)
            try
                before = stat(io)
                isfile(before) && revision(before) == revision(expected) || throw(retry)
                count = Int(before.size)
                count <= limit || throw(ArgumentError(
                    "The image is larger than $(limit) bytes.",
                ))
                data = read(io, count)
                length(data) == count && revision(stat(io)) == revision(before) || throw(retry)
                return data
            finally
                close(io)
            end
        end
    catch err
        err isa Union{Base.IOError,SystemError,EOFError} || rethrow()
        throw(retry)
    end
    current = try
        lstat(safe_project_path(clean, wire))
    catch err
        err isa Union{Base.IOError,SystemError,ArgumentError} || rethrow()
        throw(retry)
    end
    revision(current) == revision(expected) || throw(retry)
    mime = MIMEs.mime_from_path(path)
    mime === nothing && throw(ArgumentError("Unsupported image type."))
    return Dict{String,Any}(
        "bytes" => bytes,
        "content_type" => String(MIMEs.contenttype_from_mime(mime)),
    )
end
