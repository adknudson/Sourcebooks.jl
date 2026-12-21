const MAX_TEXT_BYTES = 1_048_576
const MAX_PROJECT_IMAGE_BYTES = 8 * 1_048_576
const PROJECT_IMAGE_EXTENSIONS = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".svg")
const MAX_PROJECT_TREE_ENTRIES = 5_000
const HEAVY_PROJECT_NAMES = Set(("node_modules", ".CondaPkg", ".venv", "venv", "__pycache__", ".cache"))

"""
    TextFileConflictError

A text file changed on disk since the editor loaded it. The save is refused
unless the caller explicitly overwrites the disk copy.
"""
struct TextFileConflictError <: Exception
    message::String
end

Base.showerror(io::IO, err::TextFileConflictError) = print(io, err.message)

text_file_revision(stats) = (stats.device, stats.inode, stats.size, stats.mtime, stats.ctime)

function protected_text_file_kind(session, relative::AbstractString)
    wire = project_wire_path(relative)
    wire == "Project.toml" && return :project_toml
    wire == "Manifest.toml" && return :manifest
    session === nothing && return :plain
    entry = "src/" * session.project.name * ".jl"
    wire == entry && return :entry
    if startswith(wire, "src/")
        sheet = chopprefix(wire, "src/")
        sheet in session.project.includes && return :sheet
    end
    return :plain
end

function protected_text_file_reason(kind::Symbol)
    if kind === :project_toml
        return "Project.toml controls package dependencies and compatibility. " *
            "Sourcebooks validates it and refreshes the package environment when the project is running."
    elseif kind === :manifest
        return "Manifest.toml pins exact package versions. " *
            "Sourcebooks refreshes the package environment when the project is running."
    elseif kind === :entry
        return "This module entry file controls workbook imports and sheet include order. " *
            "Sourcebooks refreshes workbook state after a raw edit."
    elseif kind === :sheet
        return "Workbook sheet files use Sourcebooks cell markers. " *
            "Raw edits can change cell IDs, layers, or code, and affected cells may rerun."
    end
    return nothing
end

function text_file_writable(root::AbstractString, relative::AbstractString)
    clean = realpath(canonical_path(root))
    path = safe_project_path(clean, relative)
    return isfile(path) && iswritable(path) && iswritable(dirname(path))
end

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
    bytes, before = try
        with_project_parent(clean, split(project_wire_path(relative), '/')) do child
            fs = Base.Filesystem
            io = fs.open(child, fs.JL_O_RDONLY | fs.JL_O_NOFOLLOW | fs.JL_O_NONBLOCK)
            try
                before = stat(io)
                isfile(before) && text_file_revision(before) == text_file_revision(expected) || throw(retry)
                count = min(Int(before.size), limit)
                bytes = read(io, count)
                length(bytes) == count && text_file_revision(stat(io)) == text_file_revision(before) || throw(retry)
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
    text_file_revision(current) == text_file_revision(before) || throw(retry)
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
        "revision" => join(text_file_revision(before), ':'),
        "truncated" => truncated,
        "binary" => binary,
        "invalid_utf8" => invalid_utf8,
    )
end

"""
    write_text_file_payload(root, relative, text; revision, overwrite=false, limit=MAX_TEXT_BYTES)

Save one text file atomically inside the project. The text must be valid UTF-8
and within the read limit. An unchanged revision is required unless `overwrite`
is true. Symbolic links and paths outside the project are rejected.
"""
function write_text_file_payload(root::AbstractString, relative::AbstractString,
    text::AbstractString;
    revision::Union{Nothing,AbstractString}=nothing,
    overwrite::Bool=false,
    limit::Integer=MAX_TEXT_BYTES,
)
    clean = realpath(canonical_path(root))
    path = safe_project_path(clean, relative)
    isfile(path) || throw(ArgumentError("File not found: $(relative)."))
    islink(path) && throw(ArgumentError("Symbolic links are not supported."))
    iswritable(path) && iswritable(dirname(path)) ||
        throw(ArgumentError("The file is read-only: $(relative)."))

    content = String(text)
    isvalid(content) || throw(ArgumentError("The file text is not valid UTF-8."))
    occursin('\0', content) && throw(ArgumentError("Text files cannot contain NUL bytes."))
    ncodeunits(content) <= limit || throw(ArgumentError(
        "The file is larger than $(limit) bytes.",
    ))

    return lock(PROJECT_WRITE_LOCK) do
        if !overwrite
            revision === nothing && throw(ArgumentError("Missing text field \"revision\"."))
            current = join(text_file_revision(lstat(path)), ':')
            current == String(revision) || throw(TextFileConflictError(
                "$(relative) changed on disk since it was opened. Reload it or overwrite the disk copy.",
            ))
        end
        replace_files([path => content])
        read_text_file_payload(clean, relative; limit=limit)
    end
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
    bytes = try
        with_project_parent(clean, split(wire, '/')) do child
            fs = Base.Filesystem
            io = fs.open(child, fs.JL_O_RDONLY | fs.JL_O_NOFOLLOW | fs.JL_O_NONBLOCK)
            try
                before = stat(io)
                isfile(before) && text_file_revision(before) == text_file_revision(expected) || throw(retry)
                count = Int(before.size)
                count <= limit || throw(ArgumentError(
                    "The image is larger than $(limit) bytes.",
                ))
                data = read(io, count)
                length(data) == count && text_file_revision(stat(io)) == text_file_revision(before) || throw(retry)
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
    text_file_revision(current) == text_file_revision(expected) || throw(retry)
    mime = MIMEs.mime_from_path(path)
    mime === nothing && throw(ArgumentError("Unsupported image type."))
    return Dict{String,Any}(
        "bytes" => bytes,
        "content_type" => String(MIMEs.contenttype_from_mime(mime)),
    )
end
