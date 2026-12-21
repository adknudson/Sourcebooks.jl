using Serialization
using Sourcebooks
using SourcebooksRunner
using UUIDs

const PROTOCOL_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "examples", "reactive_project")
const PROTOCOL_WEIGHT_ID = UUID("10000000-0000-4000-8000-000000000003")

serialized_size(value) = begin
    buffer = IOBuffer()
    serialize(buffer, value)
    return position(buffer)
end

function specs_for(session, plan)
    return SourcebooksRunner.CellSpec[
        Sourcebooks.remote_cell_spec(session, plan, cell)
        for cell in plan.execution.rerun
    ]
end

function protocol_workspace(root, session)
    workspace_module = SourcebooksRunner.create_workspace_module(
        "ProtocolBenchmark"; parent=@__MODULE__)
    workspace = SourcebooksRunner.Workspace(
        root,
        "ProtocolBenchmark",
        workspace_module,
        Dict{UUID,Set{Method}}(),
        Dict{UUID,String}(),
        Dict{UUID,Any}(),
    )
    SourcebooksRunner.evaluate_import_lines(workspace.mod, session.project.imports,
        joinpath(root, "src", session.project.name * ".jl"))
    return workspace
end

function main()
    session = Sourcebooks.prepare_remote_session(PROTOCOL_EXAMPLE_ROOT)
    all_plan = Sourcebooks.plan_change(session;
        sheets=session.sheets, seeds=Set(keys(session.cells)))
    all_specs = specs_for(session, all_plan)
    workspace = protocol_workspace(PROTOCOL_EXAMPLE_ROOT, session)
    SourcebooksRunner.RUNNER_STATE.workspace = workspace
    response = SourcebooksRunner.handle_request(SourcebooksRunner.RunCells(all_specs))
    SourcebooksRunner.RUNNER_STATE.workspace = nothing

    weight = Sourcebooks.get_cell(session, PROTOCOL_WEIGHT_ID)
    edited = Sourcebooks.copy_cell(weight; code="weight = 2")
    sheets = Sourcebooks.SheetFile[
        Sourcebooks.SheetFile(file.name; version=file.version, kind=file.kind,
            cells=Cell[other.id == weight.id ? edited : other for other in file.cells],
            display_order=copy(file.display_order))
        for file in session.sheets
    ]
    edit_plan = Sourcebooks.plan_change(session; sheets=sheets)
    edit_specs = specs_for(session, edit_plan)
    SourcebooksRunner.RUNNER_STATE.workspace = workspace
    edit_response = SourcebooksRunner.handle_request(
        SourcebooksRunner.RunCells(edit_specs))
    SourcebooksRunner.RUNNER_STATE.workspace = nothing

    opened = Sourcebooks.open_project(PROTOCOL_EXAMPLE_ROOT)
    payload_id = UUID("00000000-0000-4000-8000-000000000000")
    snapshot = Sourcebooks.session_state_payload(payload_id, opened)
    encoded_snapshot = length(Sourcebooks.pack_msgpack(Dict(
        "type" => "session", "session" => snapshot,
    )))

    println("Sourcebooks protocol payload sizes")
    println("Project: examples/reactive_project")
    println("Request and response sizes use Julia serialization. Snapshot size uses MessagePack.")
    println()
    println(rpad("item", 30), lpad("cells", 6), "  ", lpad("bytes", 10))
    for (label, cells, bytes) in (
        ("All cells run request", length(all_specs), serialized_size(
            SourcebooksRunner.RunCells(all_specs))),
        ("All cells run response", length(response.results), serialized_size(response)),
        ("Weight edit request", length(edit_specs), serialized_size(
            SourcebooksRunner.RunCells(edit_specs))),
        ("Weight edit response", length(edit_response.results), serialized_size(
            edit_response)),
        ("Full session snapshot", length(snapshot["cells"]), encoded_snapshot),
    )
        println(rpad(label, 30), lpad(string(cells), 6), "  ",
            lpad(string(bytes), 10))
    end
end

main()
