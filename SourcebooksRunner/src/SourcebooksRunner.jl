module SourcebooksRunner

using Base64
using HypertextLiteral: @htl
using SourcebooksVisualEditorInterface
using UUIDs
import Logging
import Markdown
import REPL
import Tables

include("math.jl")
include("completions.jl")
include("docs.jl")
include("output.jl")
include("logs.jl")
include("visual_editors.jl")
include("workspace.jl")
include("protocol.jl")
include("host.jl")

export CellDocstring, doc_cellstring_for_expression, doc_binding_output
export doc_macro_definition, is_function_signature
export clear_cell_docstring!, docs_payload
export CellLog, CellLogger, capture_cell_run
export completions_payload
export render_cell_output, table_output, tree_output, function_output
export compact_value_preview, TABLE_MIME, TABLE_PAGE_ROWS
export TABLE_PREVIEW_COLUMNS, TABLE_FIELD_BYTES
export TREE_MIME, TREE_DISPLAY_LIMIT, TREE_MAX_DEPTH, TREE_FIELD_BYTES
export OUTPUT_MIMES, MAX_OUTPUT_BYTES, MAX_FUNCTION_METHODS
export visual_editor_payload, visual_editor_kind
export visual_edit_unavailable, visual_scalar_kind, visual_scalar_range
export visual_type_literal, visual_type_symbol_matches, has_julia_comment
export top_level_statements, vector_literal_matches, matrix_literal_matches
export dict_literal_matches, untyped_dict_literal
export visual_coerce_value, visual_edit_source, visual_wire_value
export visual_scalar_literal, visual_literal
export visual_matrix_too_large, visual_value_too_large, MAX_VISUAL_EDIT_ITEMS
export Workspace, CellRunResult, evaluate_cell!, run_cell!, clear_workspace!
export reset_workspace!, output_page
export install_workspace_markdown!, create_workspace_module, evaluate_parsed_source
export evaluate_source, evaluate_import_lines, cell_methods
export clear_cell_methods!, clear_symbols!
export worker_boot_project, worker_set_project
export RunnerRequest, RunnerResponse, RunnerError, ErrorResponse
export OpenWorkspace, CellSpec, RunCells, ClearWorkspace, ResetWorkspace
export CloseWorkspace, Ping, CompleteRequest, DocsRequest, OutputPageRequest
export ValueRequest, FormatCellRequest
export WorkspaceOpened, WorkspaceReset, WorkspaceCleared, WorkspaceClosed, Pong
export CellResult, WorkspaceValue, RunResponse, CompleteResponse, DocsResponse, OutputPageResponse
export ValueResponse, FormatCellResponse
export handle_request

end
