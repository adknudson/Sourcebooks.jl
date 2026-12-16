# Test items for the catalog area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=catalog julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet CatalogSetup begin
    using UUIDs
    using TOML
    using SourcebooksVisualEditorInterface

    # The workbook modules import Main.CatalogFixtures, so the fixtures must live in Main
    # rather than in the test item module.
    if !isdefined(Main, :CatalogFixtures)
        Core.eval(Main, :(module CatalogFixtures
            struct Editable
                value::Int
            end
            struct Plain
                value::Int
            end
            struct LateEditable end
            function editable_label end
        end))
        Core.eval(SourcebooksVisualEditorInterface,
            :(visual_editor(::Type{Main.CatalogFixtures.Editable}) = ScalarEditor()))
    end

    using Main: CatalogFixtures

    const CATALOG_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")

    const CATALOG_INPUT_WEIGHT_ID = UUID("10000000-0000-4000-8000-000000000003")
    const CATALOG_LEFT_SUM_ID = UUID("20000000-0000-4000-8000-000000000002")
    const CATALOG_TOTAL_ID = UUID("20000000-0000-4000-8000-000000000004")

    """
        write_catalog_project(sheets; imports, name)

    Write a throwaway project under a fresh temporary directory and return its root.
    """
    function write_catalog_project(sheets::Vector{Sourcebooks.SheetFile};
        imports=String[], name="CatalogTemp")
        root = mktempdir()
        project = Sourcebooks.ProjectFile(name;
            imports=imports,
            includes=[sheet.name for sheet in sheets],
            sheet_order=[sheet.name for sheet in sheets],
        )
        Sourcebooks.write_project_files(Sourcebooks.ProjectSource(root, project, sheets))
        write(joinpath(root, "Project.toml"), sprint(io -> TOML.print(io, Dict(
            "name" => name,
            "uuid" => string(uuid4()),
            "version" => "0.1.0",
        ))))
        return root
    end

    function catalog_by_name(s::Session)
        return Dict(entry.name => entry for entry in catalog(s))
    end
end

@testsnippet PluginSetup begin
    using TOML

    const VISUAL_EDITOR_PLUGIN_ROOT = joinpath(@__DIR__, "fixtures", "VisualEditorPlugin")

    if !isdefined(Main, :VisualEditorPlugin)
        VISUAL_EDITOR_PLUGIN_ROOT in LOAD_PATH ||
            push!(LOAD_PATH, VISUAL_EDITOR_PLUGIN_ROOT)
        Core.eval(Main, :(import VisualEditorPlugin))
    end

    using Main: VisualEditorPlugin
end

@testitem "catalog: example catalog follows UI order and metadata" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    s = open_project(CATALOG_EXAMPLE_ROOT)
    entries = catalog(s)

    @test [entry.name for entry in entries] == [
        :headline, :summary_table,
        :left, :right, :weight,
        :total, :left_sum, :right_sum, :weighted_sum,
    ]
    @test all(entry -> entry.status === :ok, entries)
    index = catalog_by_name(s)
    @test index[:headline].visual_editor == ScalarEditor()
    @test index[:left].visual_editor == VectorEditor()
    @test index[:right].visual_editor == VectorEditor()
    @test index[:weight].visual_editor == ScalarEditor()
    @test index[:summary_table].visual_editor === nothing
    @test index[:weighted_sum].visual_editor === nothing
    @test inspect(s).stats.cells_evaluated == 9
    @test index[:left].sheet == "inputs.jl"
    @test index[:left].layer === :calculation
    @test index[:left].value_type === typeof(value(s, :left))
    @test index[:left_sum].sheet == "calculations.jl"
    @test index[:left_sum].layer === :calculation
    @test index[:left_sum].value_type === Int
    @test index[:headline].sheet == "summary.jl"
    @test index[:headline].layer === :summary
    @test index[:headline].value_type === String
    @test index[:weighted_sum].value_type <: Function
    @test index[:headline].cell != index[:left_sum].cell
    @test first(entries).cell isa UUID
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

@testitem "catalog: successful cells list only bound names" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    mktempdir() do root
        s = new_project(root; name="ConditionalCatalog")
        cell = Cell("if true; optional_value = 1; pi = 3; end; empty_value = nothing")
        add_cell!(s, cell)
        add_cell!(s, Cell("if false; sqrt = 1; end"))
        @test catalog_by_name(s)[:optional_value].value_type === Int
        @test catalog_by_name(s)[:pi].value_type === Int
        @test !haskey(catalog_by_name(s), :sqrt)

        update_cell!(s, cell.id, "if false; optional_value = 1; pi = 3; end; empty_value = nothing")

        @test inspect(s, cell.id).status === :ok
        index = catalog_by_name(s)
        @test !haskey(index, :optional_value)
        @test !haskey(index, :pi)
        @test index[:empty_value].value_type === Nothing
    end
end

@testitem "catalog: imports and methods added by cells still appear" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    mktempdir() do root
        s = new_project(root; name="ImportedCatalog", imports=[
            "import Main.CatalogFixtures: Editable, editable_label as label",
        ])
        imported = Cell("using TOML: parsefile")
        unused = Cell("if false; sqrt = 1; end")
        extension = Cell("label(x::Editable) = string(x.value)")
        add_cell!(s, imported)
        add_cell!(s, unused)
        add_cell!(s, extension)

        index = catalog_by_name(s)
        @test index[:parsefile].cell == imported.id
        @test index[:label].cell == extension.id
        @test !haskey(index, :sqrt)
    end
end

@testitem "catalog: static layer errors appear with their status" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    s = open_project(CATALOG_EXAMPLE_ROOT)
    update_cell!(s, CATALOG_LEFT_SUM_ID, "left_sum = headline")

    index = catalog_by_name(s)
    @test index[:left_sum].sheet == "calculations.jl"
    @test index[:left_sum].layer === :calculation
    @test index[:left_sum].status === :error
    @test index[:left_sum].value_type === nothing
    @test index[:total].cell == CATALOG_TOTAL_ID
    @test index[:total].status === :blocked
    @test index[:total].value_type === nothing
    @test index[:right_sum].status === :ok
    @test index[:right_sum].value_type === Int
    @test index[:summary_table].status === :blocked
    @test index[:headline].status === :blocked
end

@testitem "catalog: sheet and cell edits update the catalog" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    s = open_project(CATALOG_EXAMPLE_ROOT)
    notes_id = UUID("91000000-0000-4000-8000-000000000001")
    notes = Cell("notes_value = 42"; id=notes_id)

    add_sheet!(s, "notes.jl"; cells=[notes])

    index = catalog_by_name(s)
    @test index[:notes_value].sheet == "notes.jl"
    @test index[:notes_value].layer === :calculation
    @test index[:notes_value].status === :ok
    @test index[:notes_value].value_type === Int
    @test value(s, :notes_value) == 42

    update_cell!(s, notes_id, "renamed_value = 42")

    index = catalog_by_name(s)
    @test !haskey(index, :notes_value)
    @test index[:renamed_value].sheet == "notes.jl"

    delete_sheet!(s, "notes.jl")

    @test !haskey(catalog_by_name(s), :renamed_value)
    @test length(catalog(s)) == 9
end

@testitem "catalog: disabled cells stay out of the catalog" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    s = open_project(CATALOG_EXAMPLE_ROOT)
    set_disabled!(s, CATALOG_INPUT_WEIGHT_ID)

    index = catalog_by_name(s)
    @test !haskey(index, :weight)
    @test index[:left_sum].status === :error
    @test index[:left_sum].value_type === nothing
    @test index[:total].status === :blocked

    set_disabled!(s, CATALOG_INPUT_WEIGHT_ID, false)

    index = catalog_by_name(s)
    @test index[:weight].status === :ok
    @test index[:left_sum].status === :ok
    @test value(s, :total) == 17
end

@testitem "catalog: custom types opt in to visual editors" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    editable = Cell("editable_value = CatalogFixtures.Editable(3)")
    plain = Cell("plain_value = CatalogFixtures.Plain(4)")
    sheet = Sourcebooks.SheetFile("main.jl"; cells=[editable, plain])
    s = open_project(write_catalog_project([sheet];
        imports=["import Main.CatalogFixtures"]))

    index = catalog_by_name(s)
    @test index[:editable_value].value_type === CatalogFixtures.Editable
    @test index[:editable_value].visual_editor == ScalarEditor()
    @test index[:plain_value].value_type === CatalogFixtures.Plain
    @test index[:plain_value].visual_editor === nothing
    @test Sourcebooks.has_visual_editor(CatalogFixtures.Editable)
    @test Sourcebooks.has_visual_editor(CatalogFixtures.Plain) == false
end

@testitem "catalog: a running caller sees newly registered editors" tags=[:catalog, :fast] setup=[CatalogSetup] begin
    mktempdir() do root
        s = new_project(root; name="LateEditorCatalog",
            imports=["import Main.CatalogFixtures"])
        add_cell!(s, Cell("late_value = CatalogFixtures.LateEditable()"))
        @test only(catalog(s)).visual_editor === nothing

        @eval SourcebooksVisualEditorInterface.visual_editor(::Type{Main.CatalogFixtures.LateEditable}) = DictEditor()

        @test only(catalog(s)).visual_editor == DictEditor()
    end
end

@testitem "catalog: fixture plugin depends only on the visual editor interface" tags=[:catalog, :fast] setup=[CatalogSetup, PluginSetup] begin
    project = TOML.parsefile(joinpath(VISUAL_EDITOR_PLUGIN_ROOT, "Project.toml"))
    @test collect(keys(project["deps"])) == ["SourcebooksVisualEditorInterface"]
    @test project["sources"]["SourcebooksVisualEditorInterface"]["path"] ==
          "../../../../SourcebooksVisualEditorInterface"

    mktempdir() do root
        s = new_project(root; name="PluginCatalog",
            imports=["import VisualEditorPlugin"])
        add_cell!(s, Cell("widget = VisualEditorPlugin.Widget(3)"))
        entry = only(catalog(s))
        @test entry.value_type === VisualEditorPlugin.Widget
        @test entry.visual_editor == ScalarEditor()
        @test Sourcebooks.has_visual_editor(VisualEditorPlugin.Widget)
        payload_entry = only(filter(item -> item["name"] == "widget",
            Sourcebooks.catalog_state_payload(s)))
        @test payload_entry["visual_editor"]["kind"] == "scalar"

        update_cell!(s, entry.cell, "mystery = VisualEditorPlugin.Mystery()")
        mystery = only(catalog(s))
        @test mystery.value_type === VisualEditorPlugin.Mystery
        @test mystery.visual_editor == CustomEditor(:missing_widget)
        mystery_entry = only(filter(item -> item["name"] == "mystery",
            Sourcebooks.catalog_state_payload(s)))
        @test mystery_entry["visual_editor"]["kind"] == "custom"
        @test mystery_entry["visual_editor"]["options"]["id"] == "missing_widget"
        @test mystery_entry["editable"] === false
        @test occursin("custom", lowercase(mystery_entry["edit_reason"]))
    end
end
