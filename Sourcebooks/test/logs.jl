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
end
