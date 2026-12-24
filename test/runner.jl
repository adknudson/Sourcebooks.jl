# Test items for the runner area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=runner julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'

@testitem "runner: package dependency boundary" tags=[:runner, :fast] begin
    using TOML

    runner_root = normpath(joinpath(@__DIR__, "..", "lib", "SourcebooksRunner"))
    project = TOML.parsefile(joinpath(runner_root, "Project.toml"))
    deps = Set(String(name) for name in keys(get(project, "deps", Dict())))

    forbidden = Set((
        "HTTP", "Malt", "Pkg", "JSON", "MIMEs", "MsgPack", "RelocatableFolders",
        "Sourcebooks",
    ))
    @test isempty(intersect(deps, forbidden))

    for file in readdir(joinpath(runner_root, "src"); join=true)
        endswith(file, ".jl") || continue
        source = read(file, String)
        @test !occursin(r"^\s*(?:using|import)\s+Sourcebooks\b"m, source)
    end
end

@testitem "runner: workspace runs cells, tracks state, and resets" tags=[:runner, :fast] begin
    using UUIDs
    using SourcebooksRunner

    root = mktempdir()
    mkpath(joinpath(root, "src"))
    ws = SourcebooksRunner.Workspace("RunnerWorkspaceTest"; root=root)
    path = joinpath(root, "src", "sheet.jl")

    x_id = uuid4()
    first = SourcebooksRunner.evaluate_cell!(ws, x_id, "x = 1", path)
    @test first.status === :ok
    @test first.output == 1
    @test first.runtime >= 0
    @test ws.outputs_by_cell[x_id] == 1

    summaries = SourcebooksRunner.workspace_value_summaries(ws, [:x])
    @test [summary.name for summary in summaries] == [:x]
    @test summaries[1].value_type === Int

    SourcebooksRunner.evaluate_cell!(ws, uuid4(), "v = [1, 2]", path)
    SourcebooksRunner.evaluate_cell!(ws, uuid4(), "m = [1 2; 3 4]", path)
    SourcebooksRunner.evaluate_cell!(ws, uuid4(), "d = Dict(\"a\" => 1)", path)
    container_summaries = SourcebooksRunner.workspace_value_summaries(ws, [:v, :m, :d])
    @test [summary.value_type for summary in container_summaries] == Any[
        Vector{Int}, Matrix{Int}, Dict{String,Int},
    ]

    y_id = uuid4()
    second = SourcebooksRunner.evaluate_cell!(ws, y_id, "y = x + 1", path)
    @test second.output == 2

    log_id = uuid4()
    logged = SourcebooksRunner.evaluate_cell!(ws, log_id,
        "begin; @info \"runner log\"; z = 3; end", path)
    @test logged.status === :ok
    @test [log.message for log in logged.logs] == ["runner log"]

    f_id = uuid4()
    defined = SourcebooksRunner.evaluate_cell!(ws, f_id, "f(v) = v + 1", path,
        [[:f]])
    @test defined.status === :ok
    @test !isempty(ws.methods_by_cell[f_id])
    called = SourcebooksRunner.evaluate_cell!(ws, uuid4(), "f(x) + y", path)
    @test called.output == 4

    table_id = uuid4()
    table = SourcebooksRunner.evaluate_cell!(ws, table_id,
        "page_table = (value = collect(1:25),)", path)
    @test table.status === :ok
    page = SourcebooksRunner.output_page(ws, table_id, 1)
    @test page["body"]["page"] == 1
    @test length(page["body"]["rows"]) == 10
    @test page["body"]["has_more"]
    @test_throws ArgumentError SourcebooksRunner.output_page(ws, table_id, -1)

    SourcebooksRunner.clear_workspace!(ws;
        symbols=Set{Symbol}((:x,)), cells=Set{UUID}((x_id,)))
    @test !isdefined(ws.mod, :x)
    @test !haskey(ws.outputs_by_cell, x_id)
    @test !haskey(ws.code_by_cell, x_id)

    SourcebooksRunner.reset_workspace!(ws; name="RunnerWorkspaceTest")
    @test !isdefined(ws.mod, :y)
    @test isempty(ws.methods_by_cell)
    @test isempty(ws.outputs_by_cell)
end

@testitem "runner: typed requests round-trip through serialization" tags=[:runner, :fast] begin
    using Serialization
    using UUIDs
    using SourcebooksRunner

    import SourcebooksRunner: CellSpec, RunCells, OutputPageRequest

    id = uuid4()
    request = RunCells([
        CellSpec(id, "x = 1", "/tmp/sheet.jl", [[:f, :g]]),
    ])
    buffer = IOBuffer()
    serialize(buffer, request)
    seekstart(buffer)
    restored = deserialize(buffer)
    @test restored isa RunCells
    @test length(restored.cells) == 1
    spec = restored.cells[1]
    @test spec.cell_id == id
    @test spec.code == "x = 1"
    @test spec.method_paths == [[:f, :g]]

    response = OutputPageResponse(Dict("mime" => "application/vnd.sourcebooks.table"))
    buffer = IOBuffer()
    serialize(buffer, response)
    seekstart(buffer)
    @test deserialize(buffer).output["mime"] == "application/vnd.sourcebooks.table"
end
