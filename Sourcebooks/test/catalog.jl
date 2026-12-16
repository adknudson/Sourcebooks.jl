# Test items for the catalog area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=catalog julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet CatalogSetup begin
    using UUIDs
    using Sourcebooks

    const CATALOG_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")
    const CATALOG_INPUT_WEIGHT_ID = UUID("10000000-0000-4000-8000-000000000003")

    function catalog_by_name(s::Session)
        return Dict(entry.name => entry for entry in catalog(s))
    end
end

@testitem "catalog: edits refresh types and statuses" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    s = open_project(CATALOG_EXAMPLE_ROOT)
    update_cell!(s, CATALOG_INPUT_WEIGHT_ID, "weight = 2.5")

    index = catalog_by_name(s)
    @test index[:weight].value_type === Float64
    @test index[:weight].status === :ok
    @test index[:left_sum].value_type === Float64
    @test value(s, :left_sum) == 12.5

    update_cell!(s, CATALOG_INPUT_WEIGHT_ID, "weight = \"two\"")

    index = catalog_by_name(s)
    @test index[:weight].value_type === String
    @test index[:weight].status === :ok
    @test index[:left_sum].status === :error
    @test index[:left_sum].value_type === nothing
    @test index[:total].status === :blocked
    @test index[:total].value_type === nothing
end
