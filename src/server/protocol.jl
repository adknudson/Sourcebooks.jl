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
    SessionFingerprint

The cheap, comparable state of one session. A revision compares two
fingerprints to choose a frame kind and to find the cells that changed.
"""
struct SessionFingerprint
    cells::Dict{UUID,NamedTuple}
    sheet_order::Vector{String}
    includes::Vector{String}
    imports::Vector{String}
    sheets::Vector{Tuple{String,Symbol,Vector{UUID}}}
    cell_ids::Set{UUID}
end

function session_fingerprint(session::Session)
    cells = Dict{UUID,NamedTuple}()
    for cell in ordered_cells(session)
        output = get(session.outputs, cell.id, nothing)
        status = get(session.statuses, cell.id, :error)
        cells[cell.id] = (
            code = cell.code,
            sheet = cell.sheet,
            layer = cell.layer,
            folded = cell.folded,
            disabled = cell.disabled,
            metadata = cell.metadata,
            status = status,
            error = cell_error_payload(session, cell, status),
            runtime = get(session.runtimes, cell.id, nothing),
            output = output === nothing ? zero(UInt) : objectid(output),
            logs = haskey(session.logs, cell.id) ? objectid(session.logs[cell.id]) : zero(UInt),
        )
    end
    sheets = Tuple{String,Symbol,Vector{UUID}}[
        (sheet.name, sheet.kind, copy(sheet.display_order))
        for sheet in ordered_sheets(session)
    ]
    return SessionFingerprint(
        cells,
        copy(session.project.sheet_order),
        copy(session.project.includes),
        copy(session.project.imports),
        sheets,
        Set(cell.id for cell in ordered_cells(session)),
    )
end

"""
    is_structural_change(before, after)

Report whether a revision changed the cell set, the sheet set or order, or the
module imports. A structural change makes the client reconcile the full
session.
"""
function is_structural_change(before::SessionFingerprint, after::SessionFingerprint)
    return before.cell_ids != after.cell_ids ||
        before.sheet_order != after.sheet_order ||
        before.includes != after.includes ||
        before.imports != after.imports ||
        before.sheets != after.sheets
end

"""
    revision_kind(before, after)

Name the frame for one revision. `structural` carries the full session,
`value` carries cells whose code, output, or status changed, and `status`
carries cells whose output is unchanged.
"""
function revision_kind(before::SessionFingerprint, after::SessionFingerprint)
    is_structural_change(before, after) && return "structural"

    for (id, current) in after.cells
        previous = get(before.cells, id, nothing)
        previous === nothing && return "value"
        previous == current && continue

        # Folding and a blocked status need a repaint of the cell chrome, not
        # of its output. Every other field change can change what a cell shows.
        changed = previous.runtime != current.runtime ||
            previous.output != current.output ||
            previous.logs != current.logs ||
            previous.error != current.error ||
            previous.code != current.code ||
            previous.layer != current.layer ||
            previous.sheet != current.sheet ||
            previous.metadata != current.metadata ||
            previous.disabled != current.disabled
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

function changed_cell_ids(before::SessionFingerprint, after::SessionFingerprint)
    return Set{UUID}(
        id for (id, current) in after.cells
        if get(before.cells, id, nothing) != current
    )
end

function session_sheets_payload(session::Session)
    return [
        Dict(
            "name" => sheet.name,
            "kind" => string(sheet.kind),
            "display_order" => [string(cell_id) for cell_id in sheet.display_order],
            "status" => sheet_status(session, sheet),
        )
        for sheet in ordered_sheets(session)
    ]
end

function session_stats_payload(session::Session)
    return Dict(
        "cells_analyzed" => session.stats.cells_analyzed,
        "cells_evaluated" => session.stats.cells_evaluated,
        "topology_time" => session.stats.topology_time,
        "evaluation_time" => session.stats.evaluation_time,
    )
end

function session_patch_payload_unlocked(
    id::UUID,
    running::RunningSession,
    before::SessionFingerprint,
    after::SessionFingerprint,
    kind::String,
)
    session = running.session
    changed = changed_cell_ids(before, after)
    cells = Dict{String,Any}()
    for cell in ordered_cells(session)
        cell.id in changed || continue
        payload = cell_state_payload(session, cell; include_output=kind != "status")
        payload["source_hash"] = source_hash(cell.code)
        cells[string(cell.id)] = payload
    end

    return Dict{String,Any}(
        "id" => string(id),
        "name" => session.project.name,
        "root" => session.root,
        "status" => string(project_status(session)),
        "opened_at" => running.opened_at,
        "last_saved" => running.last_saved,
        "version" => running.version,
        "sheets" => session_sheets_payload(session),
        "cells" => cells,
        "catalog" => catalog_state_payload(session),
        "stats" => session_stats_payload(session),
    )
end

"""
    begin_revision!(id, running, before, after)

Build the frame for one revision and advance the session counters. It must run
under the session lock.
"""
function begin_revision!(
    id::UUID,
    running::RunningSession,
    before::SessionFingerprint,
    after::SessionFingerprint,
)
    kind = revision_kind(before, after)
    kind == "structural" && (running.version += 1)
    running.seq += 1
    payload = kind == "structural" ?
        session_state_payload_unlocked(id, running) :
        session_patch_payload_unlocked(id, running, before, after, kind)
    return SessionFrame(kind, running.seq, running.version, payload)
end

"""
    current_session_frame(id, running)

The structural frame a client receives when it subscribes or reconnects. It
does not advance the counters because it reports state, not a new revision.
"""
function current_session_frame(id::UUID, running::RunningSession)
    return lock(running.lock) do
        current_session_frame_unlocked(id, running)
    end
end

current_session_frame_unlocked(id::UUID, running::RunningSession) = SessionFrame(
    "structural", running.seq, running.version, session_state_payload_unlocked(id, running),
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
