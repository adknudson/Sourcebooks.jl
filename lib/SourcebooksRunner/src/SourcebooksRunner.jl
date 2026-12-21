module SourcebooksRunner

using Base64
using HypertextLiteral: @htl
using SourcebooksVisualEditorInterface
using UUIDs
using PrecompileTools: @compile_workload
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
export REPORT_TABLE_ROWS, TABLE_PREVIEW_COLUMNS, TABLE_FIELD_BYTES
export TREE_MIME, TREE_DISPLAY_LIMIT, TREE_MAX_DEPTH, TREE_FIELD_BYTES
export OUTPUT_MIMES, MAX_OUTPUT_BYTES, MAX_REPORT_OUTPUT_BYTES, MAX_FUNCTION_METHODS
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
export OpenWorkspace, CellSpec, RunCells, ClearWorkspace
export CloseWorkspace, Ping, CompleteRequest, DocsRequest, OutputPageRequest
export ValueRequest, FormatCellRequest
export WorkspaceOpened, WorkspaceCleared, WorkspaceClosed, Pong
export CellResult, WorkspaceValue, RunResponse, CompleteResponse, DocsResponse, OutputPageResponse
export ValueResponse, FormatCellResponse
export handle_request

@compile_workload begin
    # Keep this workload free of side effects. It precompiles workspace
    # evaluation, output formatting, queries, cleanup, and protocol handling.
    root = mktempdir(; prefix="sourcebooks-runner-workload-")
    workspace = Workspace("PrecompileWorkspace"; root=root)
    RUNNER_STATE.workspace = workspace
    path = joinpath(root, "src", "PrecompileWorkspace.jl")
    ids = [UUID("00000000-0000-4000-8000-00000000000$i") for i in 0:9]
    specs = CellSpec[
        CellSpec(ids[1], "left = [2, 3]", path, Vector{Vector{Symbol}}(), [:left]),
        CellSpec(ids[2], "right = [5, 7]", path, Vector{Vector{Symbol}}(), [:right]),
        CellSpec(ids[3], "weight = 1", path, Vector{Vector{Symbol}}(), [:weight]),
        CellSpec(ids[4], "weighted_sum(xs, w) = w * sum(xs)", path,
            [[:weighted_sum]], [:weighted_sum]),
        CellSpec(ids[5], "left_sum = weighted_sum(left, weight)", path,
            Vector{Vector{Symbol}}(), [:left_sum]),
        CellSpec(ids[6], "right_sum = sum(right)", path,
            Vector{Vector{Symbol}}(), [:right_sum]),
        CellSpec(ids[7], "total = left_sum + right_sum", path,
            Vector{Vector{Symbol}}(), [:total]),
        CellSpec(ids[8],
            "summary_table = (rows = [(branch = :left, subtotal = left_sum), (branch = :right, subtotal = right_sum)], total = total)",
            path, Vector{Vector{Symbol}}(), [:summary_table]),
        CellSpec(ids[9], "headline = \"Total across branches: \$(total)\"", path,
            Vector{Vector{Symbol}}(), [:headline]),
        CellSpec(ids[10],
            "precompile_table = (value = collect(1:25), square = [i^2 for i in 1:25])",
            path, Vector{Vector{Symbol}}(), [:precompile_table]),
    ]
    handle_request(RunCells(specs))
    handle_request(CompleteRequest("wei", 3))
    handle_request(DocsRequest(""))
    handle_request(OutputPageRequest(ids[10], 1))
    handle_request(FormatCellRequest(ids[8], TABLE_PAGE_ROWS))
    handle_request(FormatCellRequest(ids[10], REPORT_TABLE_ROWS; mode=:report))
    handle_request(ValueRequest(:total))
    handle_request(ClearWorkspace(; symbols=[:left], cells=[ids[1]]))
    handle_request(CloseWorkspace())
    handle_request(Ping())
end


end
