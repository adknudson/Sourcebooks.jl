using Test
using UUIDs
using SourcebooksRunner

@testset "SourcebooksRunner package" begin
    root = mktempdir()
    mkpath(joinpath(root, "src"))
    workspace = Workspace("RunnerPackageTest"; root=root)
    path = joinpath(root, "src", "RunnerPackageTest.jl")

    x_id = uuid4()
    result = evaluate_cell!(workspace, x_id, "x = 1", path)
    @test result.status === :ok
    @test result.output == 1

    y_id = uuid4()
    result = evaluate_cell!(workspace, y_id, "y = x + 2", path)
    @test result.output == 3

    SourcebooksRunner.RUNNER_STATE.workspace = workspace
    response = handle_request(Ping())
    @test response isa Pong
    @test response.pid == getpid()

    cleared = handle_request(ClearWorkspace(; symbols=[:x], cells=[x_id]))
    @test cleared isa WorkspaceCleared
    @test !isdefined(workspace.mod, :x)

    reset_workspace!(workspace; name="RunnerPackageTest")
    @test !isdefined(workspace.mod, :y)
    SourcebooksRunner.RUNNER_STATE.workspace = nothing
end
