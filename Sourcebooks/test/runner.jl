# Test items for the runner area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=runner julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testitem "runner: package dependency boundary" tags=[:runner, :fast] begin
    using TOML

    runner_root = normpath(joinpath(@__DIR__, "..", "..", "SourcebooksRunner"))
    project = TOML.parsefile(joinpath(runner_root, "Project.toml"))
    deps = Set(String(name) for name in keys(get(project, "deps", Dict())))

    forbidden = Set((
        "HTTP", "Malt", "Pkg", "JSON", "MIMEs", "MsgPack", "RelocatableFolders",
        "Sourcebooks", "SourcebooksEngine",
    ))
    @test isempty(intersect(deps, forbidden))

    for file in readdir(joinpath(runner_root, "src"); join=true)
        endswith(file, ".jl") || continue
        source = read(file, String)
        @test !occursin(r"^\s*(?:using|import)\s+Sourcebooks\b"m, source)
        @test !occursin("SourcebooksEngine", source)
    end
end
