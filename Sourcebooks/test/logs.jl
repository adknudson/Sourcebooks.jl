# Test items for the logs area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=logs julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet LogsSetup begin
    using UUIDs
    using TOML
    using Sourcebooks

    const LOG_CELL_ID = UUID("40000000-0000-4000-8000-000000000001")

    function write_log_project(code::AbstractString; name::AbstractString="LogTemp")
        root = mktempdir()
        cell = Cell(code; id=LOG_CELL_ID, sheet="sheet1.jl")
        sheet = Sourcebooks.SheetFile("sheet1.jl"; kind=:calculation,
            cells=[cell], display_order=[cell.id])
        project = Sourcebooks.ProjectFile(name;
            includes=["sheet1.jl"], sheet_order=["sheet1.jl"])
        Sourcebooks.write_project_files(Sourcebooks.ProjectSource(root, project, [sheet]))
        write(joinpath(root, "Project.toml"), sprint(io -> TOML.print(io, Dict(
            "name" => name,
            "uuid" => string(uuid4()),
            "version" => "0.1.0",
        ))))
        return root
    end

end

@testitem "logs: cell logs" tags=[:logs, :fast] setup=[LogsSetup] begin
    root = write_log_project("""
    begin
        @debug "zero"
        @info "one"
        @warn "two"
        @error "three"
        logged = 1
    end
    """)
    session = open_project(root)
    logs = session.logs[LOG_CELL_ID]
    @test [log.level for log in logs] == [:debug, :info, :warn, :error]
    @test [log.message for log in logs] == ["zero", "one", "two", "three"]
    @test all(log -> log.time >= 0, logs)

    # A rerun replaces the buffer instead of appending to it.
    update_cell!(session, LOG_CELL_ID; code="begin; @info \"fresh\"; logged = 2; end")
    @test [log.message for log in session.logs[LOG_CELL_ID]] == ["fresh"]

    restart!(session)
    @test [log.message for log in session.logs[LOG_CELL_ID]] == ["fresh"]

    # The record still reaches the logger that was active before the cell ran.
    console_root = write_log_project("begin; @info \"seen\"; x = 1; end"; name="LogConsole")
    @test_logs (:info, "seen") open_project(console_root)

    # Only the newest 200 records stay in the buffer.
    many_root = write_log_project("""
    begin
        for i in 1:205
            @info "line \$i"
        end
        many = 1
    end
    """; name="LogMany")
    many = redirect_stdio(stderr=devnull) do
        open_project(many_root)
    end
    many_logs = many.logs[LOG_CELL_ID]
    @test length(many_logs) == 200
    @test first(many_logs).message == "line 6"
    @test last(many_logs).message == "line 205"

    # A task started by the cell does not own the cell buffer.
    task_root = write_log_project("""
    begin
        @sync begin
            @async @info "child"
        end
        parent = 1
    end
    """; name="LogTask")
    task_session = redirect_stdio(stderr=devnull) do
        open_project(task_root)
    end
    @test !any(log -> log.message == "child", task_session.logs[LOG_CELL_ID])

    # stdout and stderr are captured beside log records.
    stdio_root = write_log_project("""
    begin
        println("printed line")
        println(stderr, "stderr line")
        stdio = 1
    end
    """; name="LogStdio")
    stdio_session = redirect_stdio(stdout=devnull, stderr=devnull) do
        open_project(stdio_root)
    end
    stdio_logs = stdio_session.logs[LOG_CELL_ID]
    @test [log.level for log in stdio_logs] == [:info, :error]
    @test [log.message for log in stdio_logs] == ["printed line", "stderr line"]
end
