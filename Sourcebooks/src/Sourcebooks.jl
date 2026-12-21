module Sourcebooks

using UUIDs
using TOML
using Dates
using Random
using PrecompileTools: @compile_workload
using RelocatableFolders: @path
using ExpressionExplorer
using PlutoDependencyExplorer
using SourcebooksVisualEditorInterface
using SourcebooksRunner
import Base64
import HTTP
import JSON
import Logging
import Malt
import Markdown
import MIMEs
import MsgPack
import JuliaSyntax
import Pkg
import REPL
import Runic
import Tables

include_dependency("../Project.toml")
const SOURCEBOOKS_VERSION = pkgversion(@__MODULE__)

include("model/model.jl")
include("packages.jl")
include("server/server.jl")

export Cell
export CellEffect, cell_effect, PURE, EVERYWHERE, RESOURCE, VOLATILE, IMPURE
export ProjectTopology, analyze
export CyclicReferenceError, MultipleDefinitionsError, LayerError, SheetLayerError, SheetCycleError, CellParseError, MultipleExpressionsError
export Session, SessionStats, open_project, new_project, normalize_module_name, save_project, inspect, value
export restart!
export add_cell!, update_cell!, format_cell!, delete_cell!, move_cell!, set_disabled!, set_folded!
export CellFormatError
export add_sheet!, rename_sheet!, delete_sheet!, move_sheet!, set_imports!
export ProjectInspection, CellInspection, SymbolInspection, ValueUnavailableError
export CatalogEntry, catalog, has_visual_editor

@compile_workload begin
    # Keep this workload free of side effects. It precompiles the wire format.
    # Starting a server would bind a port.
    pack_msgpack(Dict(
        "type" => "session",
        "session" => Dict(
            "id" => "00000000-0000-4000-8000-000000000000",
            "name" => "Project",
            "status" => "ready",
            "opened_at" => Dates.now(),
            "cells" => Dict(
                "00000000-0000-4000-8000-000000000001" => Dict(
                    "code" => "x = 1",
                    "status" => "ok",
                    "runtime_ns" => 1000,
                    "output" => Dict("mime" => "text/plain", "body" => "1"),
                ),
            ),
            "stats" => Dict(
                "cells_analyzed" => 1,
                "cells_evaluated" => 1,
                "topology_time" => 0.001,
                "evaluation_time" => 0.001,
            ),
        ),
    ))
end

@compile_workload begin
    # Keep this workload free of side effects. It precompiles server project
    # reading, topology analysis, payload creation, revision frames, and saving.
    cells = [
        Cell("x = 1"; sheet="sheet1.jl"),
        Cell("y = x + 1"; sheet="sheet1.jl"),
        Cell("table = (left = [1, 2], right = [3, 4])"; sheet="report.jl", layer=:summary),
    ]
    analyze(cells; sheet_order=["sheet1.jl", "report.jl"])
    syntax_diagnostics("x = (1 + 2")
    format_cell_code("x=1+2")
    example_root = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")
    if isdir(example_root)
        for (dir, _, files) in walkdir(example_root), file in files
            include_dependency(joinpath(dir, file))
        end
        session = prepare_remote_session(example_root)
        cache = PayloadCache()
        payload_id = UUID("00000000-0000-4000-8000-000000000000")
        payload = session_state_payload(payload_id, session; cache=cache)
        pack_msgpack(Dict("type" => "session", "session" => payload))
        weight = get_cell(session, UUID("10000000-0000-4000-8000-000000000003"))
        edited = copy_cell(weight; code="weight = 2")
        sheets = SheetFile[
            SheetFile(file.name; version=file.version, kind=file.kind,
                cells=Cell[other.id == weight.id ? edited : other for other in file.cells],
                display_order=copy(file.display_order))
            for file in session.sheets
        ]
        plan_change(session; sheets=sheets)
        running = RunningSession(example_root, nothing)
        running.runner_status = :ready
        install_payload!(running, payload)
        session_action!(session, "move_cell", Dict{String,Any}(
            "cell_id" => "20000000-0000-4000-8000-000000000004",
            "index" => 1,
        ))
        next_payload = session_state_payload(payload_id, session; cache=cache)
        begin_revision!(payload_id, running, running.payload, next_payload)
        # A temporary target warms project saving without leaving files behind.
        mktempdir() do target
            save_project(session, target)
        end
    end
end

function maybe_show_welcome_banner()
    get(ENV, "JULIA_SOURCEBOOKS_SHOW_BANNER", "1") == "0" && return nothing
    get(ENV, "CI", "🍄") == "true" && return nothing
    isinteractive() || return nothing

    shown_dir = joinpath(dirname(default_config_path()), "banner_shown")
    marker = joinpath(shown_dir, string(SOURCEBOOKS_VERSION))
    isfile(marker) && return nothing

    @info """

      Welcome to Sourcebooks $(SOURCEBOOKS_VERSION) 🦊
      Start the workbook server using:

    julia> Sourcebooks.run()

      Have a look at the README:
      https://github.com/adknudson/Sourcebooks.jl

    """
    try
        mkpath(shown_dir)
        write(marker, "")
    catch
        # A read-only config directory must not stop the package from loading.
    end
    return nothing
end

function __init__()
    maybe_show_welcome_banner()
    return nothing
end

end
