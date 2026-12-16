# Test items for the restart area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=restart julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet RestartSetup begin
    using UUIDs

    # Cells refer to Main.RESTART_RUNS and Main.RESTART_GATE, so the counters live in Main.
    if !isdefined(Main, :RESTART_RUNS)
        Core.eval(Main, :(const RESTART_RUNS = Ref(0)))
        Core.eval(Main, :(const RESTART_GATE = Ref(false)))
    end
    const RESTART_RUNS = Main.RESTART_RUNS
    const RESTART_GATE = Main.RESTART_GATE

    function restart_test_session(prefix::AbstractString="RestartProject")
        root = mktempdir()
        return new_project(joinpath(root, prefix); name=prefix, imports=String[]), root
    end

    function file_snapshot(root::AbstractString)
        snapshot = Dict{String,Tuple{String,Float64,Integer}}()
        for (directory, _, files) in walkdir(root)
            for name in files
                path = joinpath(directory, name)
                stat_result = stat(path)
                snapshot[relpath(path, root)] = (read(path, String), stat_result.mtime,
                    stat_result.size)
            end
        end
        return snapshot
    end
end

@testitem "restart: restart reruns every runnable cell" tags=[:restart, :fast] setup=[RestartSetup] begin
    RESTART_RUNS[] = 0
    session, _ = restart_test_session()
    counter_id = uuid4()
    add_cell!(session, "sheet1.jl", "Main.RESTART_RUNS[] += 1"; id=counter_id)
    random_id = uuid4()
    add_cell!(session, "sheet1.jl", "restart_random = rand()"; id=random_id)

    @test RESTART_RUNS[] == 1
    first_random = value(session, :restart_random)
    analyzed = session.stats.cells_analyzed
    topology_time = session.stats.topology_time
    runnable = length(session.topology.execution_order)

    @test restart!(session) === session

    @test RESTART_RUNS[] == 2
    @test value(session, :restart_random) != first_random
    @test session.stats.cells_evaluated == runnable
    @test session.stats.cells_analyzed == analyzed
    @test session.stats.topology_time == topology_time
    @test session.stats.evaluation_time >= 0
end

@testitem "restart: restart keeps static state and disabled cells" tags=[:restart, :fast] setup=[RestartSetup] begin
    RESTART_RUNS[] = 0
    RESTART_GATE[] = false
    session, _ = restart_test_session()
    gate_id = uuid4()
    add_cell!(session, "sheet1.jl",
        "restart_gate = Main.RESTART_GATE[] ? 1 : error(\"gate closed\")";
        id=gate_id)
    dependent_id = uuid4()
    add_cell!(session, "sheet1.jl", "restart_dependent = restart_gate + 1";
        id=dependent_id)
    disabled_id = uuid4()
    add_cell!(session, "sheet1.jl", "restart_disabled = Main.RESTART_RUNS[]";
        id=disabled_id, disabled=true)

    @test session.statuses[gate_id] == :error
    @test session.statuses[dependent_id] == :blocked
    @test session.statuses[disabled_id] == :disabled
    @test RESTART_RUNS[] == 0

    restart!(session)
    @test session.statuses[gate_id] == :error
    @test session.statuses[dependent_id] == :blocked
    @test session.statuses[disabled_id] == :disabled
    @test RESTART_RUNS[] == 0
    @test !haskey(session.outputs, disabled_id)

    RESTART_GATE[] = true
    restart!(session)
    @test session.statuses[gate_id] == :ok
    @test session.statuses[dependent_id] == :ok
    @test session.statuses[disabled_id] == :disabled
    @test value(session, :restart_dependent) == 2
    @test RESTART_RUNS[] == 0
    @test session.stats.cells_evaluated == 2
end

@testitem "restart: restart writes no files" tags=[:restart, :fast] setup=[RestartSetup] begin
    session, root = restart_test_session()
    add_cell!(session, "sheet1.jl", "restart_value = 1 + 1")
    before = file_snapshot(root)
    restart!(session)
    @test file_snapshot(root) == before
end
