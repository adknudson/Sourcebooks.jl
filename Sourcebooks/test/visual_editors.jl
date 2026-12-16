# Test items for visual value editors. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=visual_editors julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet VisualEditorSetup begin
    using UUIDs
    using Sourcebooks
    using SourcebooksVisualEditorInterface

    function visual_session(cells::Vector{Cell})
        s = new_project(mktempdir(); name="VisualEditTemp")
        for cell in cells
            add_cell!(s, cell)
        end
        return s
    end

    function visual_session(codes::Vector{<:AbstractString})
        return visual_session(Cell[Cell(code) for code in codes])
    end

    function visual_entry(s::Session, name::Symbol)
        return only(filter(entry -> entry.name === name, catalog(s)))
    end

    function visual_check(s::Session, name::Symbol)
        return Sourcebooks.visual_edit_check(s, visual_entry(s, name))
    end

    function visual_edit_data(s::Session, name::Symbol)
        return Sourcebooks.visual_edit_data(s, name)
    end

    function visual_code(s::Session, name::Symbol)
        entry = visual_entry(s, name)
        return Sourcebooks.get_cell(s, entry.cell).code
    end
end

@testitem "visual editors: eligible scalar, vector, dict, and const cells" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "weight = 1",
        "const ceiling = 2",
        "values = [1, 2, 3]",
        "settings = Dict(:a => 1)",
        "empty_values = Int[]",
        "empty_settings = Dict{Symbol, Int}()",
        "flag = true",
        "ratio = 1.5",
        "label = \"alpha\"",
        "sym = :left",
        "letter = 'a'",
        "none = nothing",
        "gone = missing",
    ])

    for name in (:weight, :ceiling, :values, :settings, :empty_values,
        :empty_settings, :flag, :ratio, :label, :sym, :letter, :none, :gone)
        check = visual_check(s, name)
        @test check.editable
        @test check.reason === nothing
    end
    @test visual_check(s, :ceiling).const_binding
    @test !visual_check(s, :weight).const_binding
    @test visual_entry(s, :weight).visual_editor == ScalarEditor()
    @test visual_entry(s, :values).visual_editor == VectorEditor()
    @test visual_entry(s, :settings).visual_editor == DictEditor()
end

@testitem "visual editors: reject non-literal and unsafe assignments" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "left = 1",
        "right = 2",
        "total = left + right",
        "commented = 1 # note",
        "block_commented = 1 #= note =#",
        "global global_value = 1",
        "pair = (a = 1, b = 2)",
        "broken = missing_name + 1",
        "blocked = broken + 1",
        "a, b = 1, 2",
        "begin\n  grouped = 1\nend",
        "function double(x)\n  return 2x\nend",
        "settings = Dict{Symbol, Int}()",
        "line_commented = 1\n# comment",
    ])
    by_name = Dict(entry.name => entry for entry in catalog(s))

    for name in (:total, :commented, :block_commented, :global_value, :pair,
        :broken, :blocked, :a, :b, :grouped, :double, :line_commented)
        entry = get(by_name, name, nothing)
        entry === nothing && continue
        check = Sourcebooks.visual_edit_check(s, entry)
        @test !check.editable
        @test check.reason isa String
        @test !isempty(check.reason)
    end
    @test !visual_check(s, :total).editable
    @test occursin("literal", lowercase(visual_check(s, :total).reason))

    mktempdir() do root
        s2 = new_project(root; name="SummaryVisualEdit")
        add_sheet!(s2, "report.jl"; kind=:summary)
        add_cell!(s2, "report.jl", "headline = \"hello\""; layer=:summary)
        check = visual_check(s2, :headline)
        @test !check.editable
        @test occursin("summary", lowercase(check.reason))
    end
end

@testitem "visual editors: returns write-back source and preserves types" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "weight = 1",
        "const ceiling = 2",
        "ratio = 1.5",
        "flag = false",
        "label = \"old\"",
        "sym = :old",
        "letter = 'a'",
        "values = [1, 2, 3]",
        "settings = Dict(:a => 1)",
        "none = nothing",
        "gone = missing",
    ])

    Sourcebooks.set_visual_value!(s, :weight, 2)
    @test visual_code(s, :weight) == "weight = 2"
    @test value(s, :weight) === 2
    @test typeof(value(s, :weight)) === Int

    Sourcebooks.set_visual_value!(s, :ceiling, 3)
    @test visual_code(s, :ceiling) == "const ceiling = 3"
    @test value(s, :ceiling) === 3

    Sourcebooks.set_visual_value!(s, :ratio, 2)
    @test visual_code(s, :ratio) == "ratio = 2.0"
    @test value(s, :ratio) === 2.0
    @test typeof(value(s, :ratio)) === Float64

    Sourcebooks.set_visual_value!(s, :flag, true)
    @test visual_code(s, :flag) == "flag = true"
    @test value(s, :flag) === true

    Sourcebooks.set_visual_value!(s, :label, "new\nline")
    @test visual_code(s, :label) == "label = \"new\\nline\""
    @test value(s, :label) == "new\nline"
    @test typeof(value(s, :label)) === String

    Sourcebooks.set_visual_value!(s, :sym, "right")
    @test visual_code(s, :sym) == "sym = :right"
    @test value(s, :sym) === :right

    Sourcebooks.set_visual_value!(s, :letter, "z")
    @test visual_code(s, :letter) == "letter = 'z'"
    @test value(s, :letter) === 'z'

    Sourcebooks.set_visual_value!(s, :values, [4, 5])
    @test visual_code(s, :values) == "values = [4, 5]"
    @test value(s, :values) == [4, 5]
    @test typeof(value(s, :values)) === Vector{Int}

    Sourcebooks.set_visual_value!(s, :values, Int[])
    @test visual_code(s, :values) == "values = Int[]"
    @test value(s, :values) == Int[]
    @test typeof(value(s, :values)) === Vector{Int}

    Sourcebooks.set_visual_value!(s, :settings, [[:a, 2], [:b, 3]])
    @test visual_code(s, :settings) == "settings = Dict{Symbol, Int}(:a => 2, :b => 3)"
    @test value(s, :settings) == Dict(:a => 2, :b => 3)
    @test typeof(value(s, :settings)) === Dict{Symbol,Int}

    Sourcebooks.set_visual_value!(s, :settings, Pair[])
    @test visual_code(s, :settings) == "settings = Dict{Symbol, Int}()"
    @test value(s, :settings) == Dict{Symbol,Int}()

    @test visual_code(s, :none) == "none = nothing"
    @test value(s, :none) === nothing
    @test visual_code(s, :gone) == "gone = missing"
    @test value(s, :gone) === missing
end

@testitem "visual editors: no-op edits leave the original source unchanged" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "weight=1",
        "values=[1,2,3]",
        "settings=Dict(:a=>1)",
        "const ceiling=2",
    ])
    Sourcebooks.set_visual_value!(s, :weight, 1)
    Sourcebooks.set_visual_value!(s, :values, [1, 2, 3])
    Sourcebooks.set_visual_value!(s, :settings, [[:a, 1]])
    Sourcebooks.set_visual_value!(s, :ceiling, 2)
    @test visual_code(s, :weight) == "weight=1"
    @test visual_code(s, :values) == "values=[1,2,3]"
    @test visual_code(s, :settings) == "settings=Dict(:a=>1)"
    @test visual_code(s, :ceiling) == "const ceiling=2"
end

@testitem "visual editors: reject type changes and oversized edits" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "weight = 1",
        "values = [1, 2]",
        "settings = Dict(:a => 1)",
        "label = \"old\"",
        "flag = false",
    ])

    err = try
        Sourcebooks.set_visual_value!(s, :weight, 1.5)
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("integer", lowercase(sprint(showerror, err)))
    @test visual_code(s, :weight) == "weight = 1"

    err = try
        Sourcebooks.set_visual_value!(s, :values, [1, "two"])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("integer", lowercase(sprint(showerror, err)))
    @test visual_code(s, :values) == "values = [1, 2]"

    err = try
        Sourcebooks.set_visual_value!(s, :settings, [[1, 2]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("symbol", lowercase(sprint(showerror, err)))
    @test visual_code(s, :settings) == "settings = Dict(:a => 1)"

    err = try
        Sourcebooks.set_visual_value!(s, :values, fill(1, Sourcebooks.MAX_VISUAL_EDIT_ITEMS + 1))
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("large", lowercase(sprint(showerror, err)))

    @test_throws ArgumentError Sourcebooks.set_visual_value!(s, :label, 'a')
    @test_throws ArgumentError Sourcebooks.set_visual_value!(s, :flag, 1)
end

@testitem "visual editors: edits rerun dependents and keep metadata" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    cell = Cell("weight = 1"; metadata=Dict("title" => "Weight", "effect" => "volatile"))
    dependent = Cell("doubled = weight * 2")
    s = visual_session(Cell[cell, dependent])

    Sourcebooks.set_visual_value!(s, :weight, 3)
    @test value(s, :weight) === 3
    @test value(s, :doubled) === 6
    saved = Sourcebooks.get_cell(s, cell.id)
    @test saved.code == "weight = 3"
    @test saved.metadata == Dict("title" => "Weight", "effect" => "volatile")
    @test visual_entry(s, :weight).value_type === Int
    @test visual_entry(s, :weight).status === :ok
end

@testitem "visual editors: catalog payload and session actions expose edit data" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "weight = 1",
        "values = [1, 2, 3]",
        "settings = Dict(:a => 1)",
        "const ceiling = 2",
        "total = weight + 1",
        "left = 1",
        "settings_copy = Dict{Symbol, Int}()",
    ])

    payload = Sourcebooks.catalog_state_payload(s)
    by_name = Dict(entry["name"] => entry for entry in payload)
    @test by_name["weight"]["visual_editor"]["kind"] == "scalar"
    @test by_name["weight"]["editable"] === true
    @test by_name["weight"]["edit_reason"] === nothing
    @test by_name["values"]["visual_editor"]["kind"] == "vector"
    @test by_name["settings"]["visual_editor"]["kind"] == "dict"
    @test by_name["total"]["visual_editor"]["kind"] == "scalar"
    @test by_name["total"]["editable"] === false
    @test by_name["total"]["edit_reason"] isa String
    @test by_name["left"]["editable"] === true
    @test by_name["settings_copy"]["editable"] === true

    data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "weight"))
    @test data["name"] == "weight"
    @test data["editor_kind"] == "scalar"
    @test data["scalar_kind"] == "integer"
    @test data["value"] == 1
    @test data["const"] === false

    const_data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "ceiling"))
    @test const_data["const"] === true

    vector_data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "values"))
    @test vector_data["editor_kind"] == "vector"
    @test vector_data["element_kind"] == "integer"
    @test vector_data["items"] == [1, 2, 3]

    dict_data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "settings"))
    @test dict_data["editor_kind"] == "dict"
    @test dict_data["key_kind"] == "symbol"
    @test dict_data["value_kind"] == "integer"
    @test dict_data["entries"] == [["a", 1]]

    cell_id = Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "weight", "value" => 5))
    @test cell_id["cell_id"] == string(visual_entry(s, :weight).cell)
    @test value(s, :weight) === 5
    @test visual_code(s, :weight) == "weight = 5"
end
