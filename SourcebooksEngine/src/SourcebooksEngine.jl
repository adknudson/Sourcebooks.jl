module SourcebooksEngine

using UUIDs
using TOML
using ExpressionExplorer
using PlutoDependencyExplorer
using PrecompileTools: @compile_workload
using HypertextLiteral: @htl
using SourcebooksVisualEditorInterface
import Base64
import JuliaSyntax
import Logging
import Markdown
import REPL
import Runic
import Tables

include_dependency("../Project.toml")
const SOURCEBOOKS_VERSION = pkgversion(@__MODULE__)

include("cells.jl")
include("format.jl")
include("diagnostics.jl")
include("topology.jl")
include("logs.jl")
include("session.jl")
include("formatting.jl")
include("completions.jl")
include("math.jl")
include("catalog.jl")
include("visual_editors.jl")
include("docs.jl")
include("output.jl")
include("payload.jl")
include("actions.jl")
include("worker_host.jl")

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
export ProjectFile, SheetFile, ProjectSource
export parse_project, parse_sheet, format_project, format_sheet
export read_project_file, read_sheet_file, write_project_file, write_sheet_file
export read_project_files, write_project_files, replace_files
export same_sheet_cells, get_cell, project_with, normalize_sheet_name, normalize_import_lines
export validate_cell_metadata, MARKDOWN_STDLIB_UUID, SHEET_HEADER, find_parse_error
export syntax_diagnostics, utf16_offset
export format_cell_code, try_format_code, same_code_semantics
export PayloadCache, session_state_payload, session_action!, session_read
export render_cell_output, visible_cell_output, cell_error_payload, print_card_payload
export catalog_state_payload, cell_state_payload, session_sheets_payload
export TABLE_PAGE_ROWS, TREE_DISPLAY_LIMIT
export parse_uuid_value, optional_string_field, optional_bool_field, optional_int_field
export optional_dict_field, required_string, required_bool_field, required_int_field
export import_lines_field, update_multiple_cells!, suppresses_output
export SESSION_READ_ACTIONS, SESSION_WRITE_ACTIONS
export completions_payload, docs_payload, visual_edit_check, visual_edit_data
export visual_editor_payload, set_visual_value!
export worker_open, worker_apply, worker_read, worker_ping, worker_snapshot
export worker_set_project, worker_boot_project, WorkerSession

@compile_workload begin
    # Keep this workload free of side effects. It precompiles the parser, the
    # topology analysis, the first project open, and the first cell and sheet
    # reorder actions in a worker. Starting a server would bind a port.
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
        session = open_project(read_project_files(example_root))
        cache = PayloadCache()
        payload_id = UUID("00000000-0000-4000-8000-000000000000")
        session_state_payload(payload_id, session; cache=cache)
        session_action!(session, "move_cell", Dict{String,Any}(
            "cell_id" => "20000000-0000-4000-8000-000000000004",
            "index" => 1,
        ))
        session_action!(session, "move_sheet", Dict{String,Any}(
            "name" => "summary.jl",
            "index" => 1,
        ))
        session_state_payload(payload_id, session; cache=cache)
        # A temporary target warms project saving without leaving files behind.
        mktempdir() do target
            save_project(session, target)
        end
    end
end

end
