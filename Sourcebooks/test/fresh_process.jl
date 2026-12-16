# Test items for the fresh_process area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=fresh_process julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet FreshProcessSetup begin
    using Sourcebooks

    const FRESH_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")

    function fresh_example_copy()
        root = mktempdir()
        for entry in readdir(FRESH_EXAMPLE_ROOT)
            cp(joinpath(FRESH_EXAMPLE_ROOT, entry), joinpath(root, entry); force=true)
        end
        return root
    end

    function run_julia_process(root, code)
        command = `$(Base.julia_cmd()) --startup-file=no --project=$(root) -e $code`
        # Pkg.test narrows JULIA_LOAD_PATH for the test process. Drop it so the
        # child process finds stdlib packages such as Pkg again.
        command = addenv(command, "JULIA_LOAD_PATH" => nothing)
        output = IOBuffer()
        ok = success(pipeline(command; stdout=output, stderr=output))
        return ok, String(take!(output))
    end

end

@testitem "fresh_process: fresh process parity" tags=[:fresh_process, :fast] setup=[FreshProcessSetup] begin
    root = fresh_example_copy()
    s = open_project(root)

    grand_total = Cell("grand_total = total * 2")
    forbidden = Cell("forbidden = headline")
    blocked = Cell("blocked = forbidden + 1")
    add_cell!(s, "calculations.jl", grand_total)
    add_cell!(s, "calculations.jl", forbidden)
    add_cell!(s, "calculations.jl", blocked)

    @test inspect(s, grand_total.id).status === :ok
    @test value(s, :grand_total) == 34
    @test inspect(s, forbidden.id).status === :error
    @test inspect(s, forbidden.id).error isa LayerError
    @test inspect(s, blocked.id).status === :blocked
    rename_sheet!(s, "calculations.jl", "sheets/calculations")
    @test save_project(s) === s
    @test !ispath(joinpath(root, "src", "calculations.jl"))

    # Static-error and blocked cells save as comments. A plain Julia process
    # must load the module, define the valid cells, and skip the broken ones.
    script = """
        using ReactiveProject
        @assert ReactiveProject.left_sum == 5
        @assert ReactiveProject.right_sum == 12
        @assert ReactiveProject.total == 17
        @assert ReactiveProject.grand_total == 34
        @assert ReactiveProject.headline == "Total across branches: 17"
        @assert !isdefined(ReactiveProject, :forbidden)
        @assert !isdefined(ReactiveProject, :blocked)
        println("fresh process agrees")
        """
    ok, output = run_julia_process(root, script)
    @test ok
    @test occursin("fresh process agrees", output)

    ok, _ = run_julia_process(root, "using Pkg; Pkg.test()")
    @test ok
end
