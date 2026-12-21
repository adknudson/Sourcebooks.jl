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
export add_sheet!, rename_sheet!, delete_sheet!, duplicate_sheet!, duplicate_folder!, set_sheet_disabled!, add_folder!, delete_folder!, set_imports!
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
    analyze(cells; include_hint=["sheet1.jl", "report.jl"])
    syntax_diagnostics("x = (1 + 2")
    format_cell_code("x=1+2")
    example_root = joinpath(@__DIR__, "..", "examples", "reactive_project")
    if isdir(example_root)
        for (dir, _, files) in walkdir(example_root), file in files
            include_dependency(joinpath(dir, file))
        end
        example_copy = mktempdir()
        for entry in readdir(example_root)
            cp(joinpath(example_root, entry), joinpath(example_copy, entry);
                force=true)
        end
        session = prepare_remote_session(example_copy)
        workspace_module = SourcebooksRunner.create_workspace_module(
            "PrecompileProject"; parent=@__MODULE__)
        workspace = SourcebooksRunner.Workspace(
            example_copy,
            "PrecompileProject",
            workspace_module,
            Dict{UUID,Set{Method}}(),
            Dict{UUID,String}(),
            Dict{UUID,Any}(),
        )
        SourcebooksRunner.RUNNER_STATE.workspace = workspace
        evaluate_import_lines(workspace.mod, session.project.imports,
            joinpath(example_copy, "src", session.project.name * ".jl"))
        backend = request -> SourcebooksRunner.handle_request(request)
        set_backend!(session, backend)
        apply_change!(session; sheets=session.sheets,
            seeds=Set(keys(session.cells)))
        cache = PayloadCache()
        payload_id = UUID("00000000-0000-4000-8000-000000000000")
        payload = session_state_payload(payload_id, session; cache=cache)
        pack_msgpack(Dict("type" => "session", "session" => payload))
        running = RunningSession(example_copy, nothing)
        running.session = session
        running.runner_status = :ready
        install_payload!(running, payload)
        state_lock = ReentrantLock()
        state = ServerState(
            SourcebooksOptions(),
            0,
            "",
            "",
            FRONTEND_DIR,
            Dict{UUID,RunningSession}(payload_id => running),
            Dict{String,RunningSession}(),
            Dict{UUID,ClientConnection}(),
            state_lock,
            Threads.Condition(state_lock),
            ReentrantLock(),
            nothing,
        )
        client = ClientConnection(uuid4(), nothing, ReentrantLock(), payload_id)
        update = Dict{String,Any}(
            "type" => "update_cell",
            "request_id" => "precompile",
            "session_id" => string(payload_id),
            "cell_id" => "10000000-0000-4000-8000-000000000003",
            "code" => "weight = 2",
            "force_run" => true,
        )
        reply = execute_editor_action(state, client, "update_cell", update,
            "precompile")
        pack_msgpack(unpack_msgpack(pack_msgpack(reply)))
        SourcebooksRunner.RUNNER_STATE.workspace = nothing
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
