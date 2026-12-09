const MAX_LAYOUT_BYTES = 64 * 1024

"""
    layout_key(root)

Build a stable directory name for one project root. The key uses FNV-1a over
the canonical path, so the same project always maps to the same directory and
the code needs no hash dependency.
"""
function layout_key(root::AbstractString)
    value = UInt64(0xcbf29ce484222325)
    for byte in codeunits(canonical_path(root))
        value = (value ⊻ byte) * 0x100000001b3
    end
    return string(value; base=16, pad=16)
end

"""
    project_state_dir(config_path, root)

The per-project state directory under the user config. It sits beside the
config file so `SOURCEBOOKS_CONFIG` also redirects tests and portable setups.
"""
function project_state_dir(config_path::AbstractString, root::AbstractString)
    return joinpath(dirname(abspath(String(config_path))), "projects", layout_key(root))
end

layout_path(config_path::AbstractString, root::AbstractString) =
    joinpath(project_state_dir(config_path, root), "layout.json")

"""
    read_layout(config_path, root)

Read the opaque layout string for one project. A missing, oversized, or
unreadable file returns `nothing`, so a broken layout never blocks a project.
The server does not parse the string; the browser owns the schema.
"""
function read_layout(config_path::AbstractString, root::AbstractString)
    path = layout_path(config_path, root)
    isfile(path) || return nothing
    try
        filesize(path) <= MAX_LAYOUT_BYTES || return nothing
        text = read(path, String)
        return isempty(text) ? nothing : text
    catch
        return nothing
    end
end

"""
    write_layout(config_path, root, text)

Write one opaque layout string with a staged rename. The size cap is enforced
before any file work.
"""
function write_layout(config_path::AbstractString, root::AbstractString, text::AbstractString)
    sizeof(text) <= MAX_LAYOUT_BYTES || throw(ArgumentError(
        "The layout is larger than $(MAX_LAYOUT_BYTES) bytes.",
    ))
    path = layout_path(config_path, root)
    replace_files([path => String(text)])
    return String(text)
end
