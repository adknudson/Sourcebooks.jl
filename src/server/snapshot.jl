const SNAPSHOT_VERSION = 1
const MAX_SNAPSHOT_BYTES = 512 * 1024
const SNAPSHOT_FILENAME = "snapshot.json"
const SNAPSHOT_OUTPUT_FLAGS = ("truncated", "docstring", "function_output")
const SNAPSHOT_WRITE_LOCK = ReentrantLock()

"""
    SnapshotCell

One stored cell render result. `source_hash` identifies the cell source that
produced the output. `mime` and `body` hold the render payload, and `flags`
holds optional display fields such as `truncated`.
"""
struct SnapshotCell
    source_hash::String
    mime::String
    body::Any
    flags::Dict{String,Bool}
end

function SnapshotCell(source_hash::AbstractString, mime::AbstractString, body,
    flags::AbstractDict=Dict{String,Bool}(),
)
    clean_flags = Dict{String,Bool}()
    for (key, value) in flags
        key isa AbstractString || throw(ArgumentError("Snapshot flag keys must be strings."))
        value isa Bool || throw(ArgumentError("Snapshot flag values must be booleans."))
        clean_flags[String(key)] = value
    end
    return SnapshotCell(String(source_hash), String(mime), body, clean_flags)
end

function snapshot_output(entry::SnapshotCell)
    output = Dict{String,Any}(
        "mime" => entry.mime,
        "body" => deepcopy(entry.body),
    )
    for (key, value) in entry.flags
        key in SNAPSHOT_OUTPUT_FLAGS && (output[key] = value)
    end
    return output
end

function snapshot_json_cell(entry::SnapshotCell)
    cell = Dict{String,Any}(
        "source_hash" => entry.source_hash,
        "mime" => entry.mime,
        "body" => entry.body,
    )
    for (key, value) in entry.flags
        key in SNAPSHOT_OUTPUT_FLAGS && (cell[key] = value)
    end
    return cell
end

function parse_snapshot_cell(raw)
    raw isa AbstractDict || return nothing
    source_hash = get(raw, "source_hash", nothing)
    mime = get(raw, "mime", nothing)
    haskey(raw, "body") || return nothing
    (source_hash isa AbstractString && !isempty(source_hash) &&
        ncodeunits(source_hash) <= 128) || return nothing
    (mime isa AbstractString && !isempty(mime) && ncodeunits(mime) <= 128) ||
        return nothing
    flags = Dict{String,Bool}()
    for key in SNAPSHOT_OUTPUT_FLAGS
        haskey(raw, key) || continue
        value = raw[key]
        value isa Bool || return nothing
        flags[key] = value
    end
    return SnapshotCell(String(source_hash), String(mime), raw["body"], flags)
end

"""
    snapshot_path(config_path, root)

The per-project snapshot file under the user config directory. The directory
uses the same project key as the stored layout, so snapshots never live in the
project tree and never need a `.gitignore` entry.
"""
function snapshot_path(config_path::AbstractString, root::AbstractString)
    return joinpath(project_state_dir(config_path, root), SNAPSHOT_FILENAME)
end

"""
    snapshot_cells_from_payload(payload)

Collect compact render entries for the successful cells in a ready session
payload. Cells without output or in a non-`ok` state produce no entry, so a
rewritten snapshot also drops old outputs for edited or failed cells.
"""
function snapshot_cells_from_payload(payload::AbstractDict)
    cells = Dict{UUID,SnapshotCell}()
    payload_cells = get(payload, "cells", nothing)
    payload_cells isa AbstractDict || return cells
    for (raw_id, cell) in payload_cells
        cell isa AbstractDict || continue
        id = try
            raw_id isa UUID ? raw_id : UUID(String(raw_id))
        catch
            continue
        end
        get(cell, "status", nothing) == "ok" || continue
        code = get(cell, "code", nothing)
        code isa AbstractString || continue
        output = get(cell, "output", nothing)
        output isa AbstractDict || continue
        mime = get(output, "mime", nothing)
        (mime isa AbstractString && !isempty(mime)) || continue
        haskey(output, "body") || continue
        flags = Dict{String,Bool}()
        for key in SNAPSHOT_OUTPUT_FLAGS
            value = get(output, key, nothing)
            value isa Bool && (flags[key] = value)
        end
        cells[id] = SnapshotCell(source_hash(code), String(mime), output["body"], flags)
    end
    return cells
end

"""
    apply_snapshot!(payload, snapshot, stale_cells=nothing)

Copy matching stored outputs into a session payload. A snapshot entry applies
only when the cell still has status `ok` and its source hash matches the
current code. `stale_cells` limits the copy to cells that still wait for live
values. Return the number of applied cells.
"""
function apply_snapshot!(payload::AbstractDict,
    snapshot::Union{Nothing,AbstractDict},
    stale_cells::Union{Nothing,AbstractSet{UUID}}=nothing,
)
    snapshot === nothing && return 0
    payload_cells = get(payload, "cells", nothing)
    payload_cells isa AbstractDict || return 0
    applied = 0
    for (raw_id, cell) in payload_cells
        cell isa AbstractDict || continue
        id = try
            raw_id isa UUID ? raw_id : UUID(String(raw_id))
        catch
            continue
        end
        stale_cells === nothing || id in stale_cells || continue
        get(cell, "status", nothing) == "ok" || continue
        code = get(cell, "code", nothing)
        code isa AbstractString || continue
        entry = get(snapshot, id, nothing)
        entry isa SnapshotCell || continue
        entry.source_hash == source_hash(code) || continue
        cell["output"] = snapshot_output(entry)
        cell["stale"] = true
        applied += 1
    end
    return applied
end

function snapshot_document(root::AbstractString,
    cells::AbstractDict{UUID,SnapshotCell}, saved_at::AbstractString,
)
    serialized = Dict{String,Any}()
    for (id, entry) in cells
        serialized[string(id)] = snapshot_json_cell(entry)
    end
    return Dict{String,Any}(
        "version" => SNAPSHOT_VERSION,
        "renderer_version" => OUTPUT_RENDERER_VERSION,
        "root" => canonical_path(root),
        "saved_at" => String(saved_at),
        "cells" => serialized,
    )
end

function bounded_snapshot_cells(root::AbstractString,
    cells::AbstractDict{UUID,SnapshotCell}, saved_at::AbstractString,
)
    isempty(cells) && return Dict{UUID,SnapshotCell}()
    full = JSON.json(snapshot_document(root, cells, saved_at))
    ncodeunits(full) <= MAX_SNAPSHOT_BYTES && return cells

    kept = Dict{UUID,SnapshotCell}()
    used = ncodeunits(JSON.json(snapshot_document(root, kept, saved_at)))
    for id in sort!(collect(keys(cells)); by=string)
        fragment = JSON.json(Dict(string(id) => snapshot_json_cell(cells[id])))
        delta = isempty(kept) ? ncodeunits(fragment) - 2 : ncodeunits(fragment) - 1
        if used + delta <= MAX_SNAPSHOT_BYTES
            kept[id] = cells[id]
            used += delta
        end
    end
    text = JSON.json(snapshot_document(root, kept, saved_at))
    while ncodeunits(text) > MAX_SNAPSHOT_BYTES && !isempty(kept)
        delete!(kept, last(sort!(collect(keys(kept)); by=string)))
        text = JSON.json(snapshot_document(root, kept, saved_at))
    end
    return kept
end

"""
    write_snapshot(config_path, root, cells; saved_at=timestamp())

Write one project snapshot atomically. The writer keeps whole cell entries in
cell order until the encoded file reaches `MAX_SNAPSHOT_BYTES`, so one large
cell cannot push the file past the cap. Return the number of stored cells.
"""
function write_snapshot(config_path::AbstractString, root::AbstractString,
    cells::AbstractDict{UUID,SnapshotCell};
    saved_at::AbstractString=timestamp(),
)
    bounded = bounded_snapshot_cells(root, cells, saved_at)
    text = JSON.json(snapshot_document(root, bounded, saved_at))
    sizeof(text) <= MAX_SNAPSHOT_BYTES || throw(ArgumentError(
        "The project snapshot is larger than $(MAX_SNAPSHOT_BYTES) bytes.",
    ))
    path = snapshot_path(config_path, root)
    lock(SNAPSHOT_WRITE_LOCK) do
        replace_files([path => text])
    end
    return length(bounded)
end

"""
    read_snapshot(config_path, root)

Read one project snapshot. A missing, unreadable, malformed, oversized, or
foreign snapshot returns `nothing`, so a broken file never blocks a project
open. The stored root must match `root` so one project never shows another
project's outputs.
"""
function read_snapshot(config_path::AbstractString, root::AbstractString)
    path = snapshot_path(config_path, root)
    isfile(path) || return nothing
    try
        filesize(path) <= MAX_SNAPSHOT_BYTES || return nothing
        data = JSON.parse(String(read(path)))
        data isa AbstractDict || return nothing
        get(data, "version", nothing) == SNAPSHOT_VERSION || return nothing
        get(data, "renderer_version", nothing) == OUTPUT_RENDERER_VERSION ||
            return nothing
        stored_root = get(data, "root", nothing)
        stored_root isa AbstractString || return nothing
        same_path(String(stored_root), root) || return nothing
        raw_cells = get(data, "cells", nothing)
        raw_cells isa AbstractDict || return nothing
        cells = Dict{UUID,SnapshotCell}()
        for (key, raw) in raw_cells
            key isa AbstractString || continue
            id = try
                UUID(String(key))
            catch
                continue
            end
            entry = parse_snapshot_cell(raw)
            entry === nothing && continue
            cells[id] = entry
        end
        return cells
    catch err
        err isa InterruptException && rethrow()
        return nothing
    end
end
