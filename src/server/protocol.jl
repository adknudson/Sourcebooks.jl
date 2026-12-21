"""
    source_hash(code)

Return the FNV-1a 64-bit hash of the UTF-8 bytes of `code`, as 16 lowercase hex
characters. The browser uses the same function to decide whether a value frame
belongs to the text the user is editing.
"""
const FNV64_OFFSET_BASIS = UInt64(0xcbf29ce484222325)
const FNV64_PRIME = UInt64(0x100000001b3)

function source_hash(code::AbstractString)
    hash = FNV64_OFFSET_BASIS
    for byte in codeunits(String(code))
        hash = (hash ⊻ UInt64(byte)) * FNV64_PRIME
    end
    return string(hash; base=16, pad=16)
end

"""
    PayloadFingerprint

The comparable state of one session payload. A revision compares two
fingerprints to choose a frame kind and to find the cells that changed.
"""
struct PayloadFingerprint
    cells::Dict{String,Any}
    includes::Vector{String}
    imports::Vector{String}
    folders::Vector{String}
    sheets::Vector{Any}
end

function payload_fingerprint(payload::AbstractDict)
    cells = Dict{String,Any}()
    for (id, cell) in payload["cells"]
        cells[String(id)] = (
            code = cell["code"],
            sheet = cell["sheet"],
            layer = cell["layer"],
            folded = cell["folded"],
            disabled = cell["disabled"],
            metadata = cell["metadata"],
            status = cell["status"],
            error = cell["error"],
            runtime = cell["runtime_ns"],
            output = cell["output"],
            logs = cell["logs"],
            stale = get(cell, "stale", false),
        )
    end
    sheets = Any[
        Dict(
            "name" => sheet["name"],
            "kind" => sheet["kind"],
            "disabled" => get(sheet, "disabled", false),
            "display_order" => sheet["display_order"],
        )
        for sheet in payload["sheets"]
    ]
    return PayloadFingerprint(
        cells,
        String[string(name) for name in payload["include_order"]],
        String[string(line) for line in payload["imports"]],
        String[string(folder) for folder in get(payload, "folders", String[])],
        sheets,
    )
end

"""
    is_structural_change(before, after)

Report whether a revision changed the cell set, the sheet set or order, or the
module imports. A structural change makes the client reconcile the full
session.
"""
function is_structural_change(before::PayloadFingerprint, after::PayloadFingerprint)
    return keys(before.cells) != keys(after.cells) ||
        before.includes != after.includes ||
        before.imports != after.imports ||
        before.folders != after.folders ||
        before.sheets != after.sheets
end

"""
    revision_kind(before, after)

Name the frame for one revision. `structural` carries the full session,
`value` carries cells whose code, output, or status changed, and `status`
carries cells whose output is unchanged.
"""
function revision_kind(before::PayloadFingerprint, after::PayloadFingerprint)
    is_structural_change(before, after) && return "structural"

    for (id, current) in after.cells
        previous = get(before.cells, id, nothing)
        previous === nothing && return "value"
        previous == current && continue
        changed = previous.runtime != current.runtime ||
            previous.output != current.output ||
            previous.logs != current.logs ||
            previous.error != current.error ||
            previous.code != current.code ||
            previous.layer != current.layer ||
            previous.sheet != current.sheet ||
            previous.metadata != current.metadata ||
            previous.disabled != current.disabled ||
            previous.stale != current.stale
        changed && return "value"
    end
    return "status"
end

"""
    SessionFrame

One revision of a live session. `seq` increases with every revision, and
`version` increases only when the structure changes.
"""
struct SessionFrame
    kind::String
    seq::Int
    version::Int
    session::Dict{String,Any}
end

function changed_cell_ids(before::PayloadFingerprint, after::PayloadFingerprint)
    return Set{String}(
        id for (id, current) in after.cells
        if get(before.cells, id, nothing) != current
    )
end

function session_patch_payload(id::UUID, running, after_payload::AbstractDict,
    before::PayloadFingerprint, after::PayloadFingerprint, kind::String,
)
    changed = changed_cell_ids(before, after)
    cells = Dict{String,Any}()
    for (cell_id, payload) in after_payload["cells"]
        cell_id in changed || continue
        entry = Dict{String,Any}(payload)
        entry["source_hash"] = source_hash(entry["code"])
        kind == "status" && delete!(entry, "output")
        cells[cell_id] = entry
    end

    return Dict{String,Any}(
        "id" => string(id),
        "name" => after_payload["name"],
        "root" => after_payload["root"],
        "status" => after_payload["status"],
        "opened_at" => running.opened_at,
        "last_saved" => running.last_saved,
        "version" => running.version,
        "sheets" => after_payload["sheets"],
        "cells" => cells,
        "catalog" => after_payload["catalog"],
        "stats" => after_payload["stats"],
        "runner_status" => after_payload["runner_status"],
        "stale" => after_payload["stale"],
    )
end

"""
    begin_revision!(id, running, before, after)

Build the frame for one revision and advance the session counters. Call this
function under the session lock. The server stamps its own fields on `after`
before it builds the frame.
"""
function begin_revision!(id::UUID, running, before::AbstractDict, after::AbstractDict)
    before_print = payload_fingerprint(before)
    stamp_payload!(running, after)
    after_print = payload_fingerprint(after)
    kind = revision_kind(before_print, after_print)
    kind == "structural" && (running.version += 1)
    running.seq += 1

    stamp_payload!(running, after)
    running.payload = after

    payload = kind == "structural" ?
        after : session_patch_payload(id, running, after, before_print, after_print, kind)
    return SessionFrame(kind, running.seq, running.version, payload)
end

function stamp_payload!(running::RunningSession, payload::Dict{String,Any})
    payload["version"] = running.version
    payload["last_saved"] = running.last_saved
    payload["opened_at"] = running.opened_at
    payload["layout"] = running.layout
    payload["layout_version"] = running.layout_version
    if running.runner_status === :ready
        empty!(running.stale_cells)
        payload["runner_status"] = "ready"
        payload["stale"] = false
        for cell in values(payload["cells"])
            cell["stale"] = false
        end
    else
        payload["runner_status"] = string(running.runner_status)
        payload["stale"] = !isempty(running.stale_cells)
        for (id, cell) in payload["cells"]
            cell["stale"] = UUID(id) in running.stale_cells
        end
    end
    return payload
end

function install_payload!(running::RunningSession, payload::Dict{String,Any})
    stamp_payload!(running, payload)
    running.payload = payload
    return payload
end

"""
    current_session_frame(id, running)

The structural frame a client receives when it subscribes or reconnects. It
does not advance the counters because it reports state, not a new revision.
"""
function current_session_frame(id::UUID, running)
    return lock(running.lock) do
        current_session_frame_unlocked(id, running)
    end
end

current_session_frame_unlocked(id::UUID, running) = SessionFrame(
    "structural", running.seq, running.version, running.payload,
)

function session_reply(
    type::AbstractString,
    frame::SessionFrame;
    request_id=nothing,
    extra::Union{Nothing,AbstractDict}=nothing,
)
    payload = Dict{String,Any}(
        "type" => String(type),
        "kind" => frame.kind,
        "seq" => frame.seq,
        "version" => frame.version,
        "session" => frame.session,
    )
    extra === nothing || merge!(payload, extra)
    return with_request_id(payload, request_id)
end
