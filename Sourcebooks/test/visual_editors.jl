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

    function visual_code(s::Session, name::Symbol)
        entry = visual_entry(s, name)
        return Sourcebooks.get_cell(s, entry.cell).code
    end
end

@testitem "visual editors: eligible vector and dict cells" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "values = [1, 2, 3]",
        "const ceiling_values = [1, 2]",
        "empty_values = Int[]",
        "floats = [1.0, 2.5]",
        "flags = [false, true]",
        "labels = [\"alpha\"]",
        "symbols = [:left]",
        "letters = ['a']",
        "nothings = [nothing]",
        "missings = [missing]",
        "settings = Dict(:a => 1)",
        "empty_settings = Dict{Symbol, Int}()",
        "prices = Dict(\"alpha\" => 1.5)",
        "weight = 1",
        "label = \"alpha\"",
    ])

    for name in (:values, :ceiling_values, :empty_values, :floats, :flags,
        :labels, :symbols, :letters, :nothings, :missings, :settings,
        :empty_settings, :prices)
        check = visual_check(s, name)
        @test check.editable
        @test check.reason === nothing
    end
    @test visual_check(s, :ceiling_values).const_binding
    @test !visual_check(s, :values).const_binding
    @test visual_entry(s, :values).visual_editor == VectorEditor()
    @test visual_entry(s, :settings).visual_editor == DictEditor()

    @test visual_entry(s, :weight).visual_editor === nothing
    @test visual_entry(s, :label).visual_editor === nothing
    @test !visual_check(s, :weight).editable
    @test occursin("no visual editor", lowercase(visual_check(s, :weight).reason))
end

@testitem "visual editors: reject non-literal and unsafe vector and dict assignments" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "left = [1]",
        "right = [2]",
        "total_values = vcat(left, right)",
        "commented_values = [1] # note",
        "block_commented_values = [1] #= note =#",
        "global global_values = [1]",
        "pair = (a = 1, b = 2)",
        "broken_values = missing_name + [1]",
        "blocked_values = broken_values + [1]",
        "a, b = [1], [2]",
        "begin\n  grouped_values = [1]\nend",
        "function double_values(xs)\n  return 2 .* xs\nend",
        "nested = Dict(:a => [1, 2])",
        "untyped = Dict()",
        "line_commented_values = [1]\n# comment",
    ])
    by_name = Dict(entry.name => entry for entry in catalog(s))

    for name in (:total_values, :commented_values, :block_commented_values,
        :global_values, :pair, :broken_values, :blocked_values, :a, :b,
        :grouped_values, :double_values, :nested, :untyped, :line_commented_values)
        entry = get(by_name, name, nothing)
        entry === nothing && continue
        check = Sourcebooks.visual_edit_check(s, entry)
        @test !check.editable
        @test check.reason isa String
        @test !isempty(check.reason)
    end
    @test !visual_check(s, :total_values).editable
    @test occursin("literal", lowercase(visual_check(s, :total_values).reason))
    @test !visual_check(s, :untyped).editable
    @test occursin("any", lowercase(visual_check(s, :untyped).reason))

    mktempdir() do root
        s2 = new_project(root; name="SummaryVisualEdit")
        add_sheet!(s2, "report.jl"; kind=:summary)
        add_cell!(s2, "report.jl", "report_values = [1, 2]"; layer=:summary)
        check = visual_check(s2, :report_values)
        @test !check.editable
        @test occursin("summary", lowercase(check.reason))
    end
end

@testitem "visual editors: returns write-back source and preserves types" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "values = [1, 2, 3]",
        "const ceiling_values = [1, 2]",
        "floats = [1.0, 2.5]",
        "flags = [false, true]",
        "labels = [\"old\"]",
        "symbols = [:old]",
        "letters = ['a']",
        "nothings = [nothing]",
        "missings = [missing]",
        "settings = Dict(:a => 1)",
        "prices = Dict(\"alpha\" => 1.5)",
        "flags_by_int = Dict(1 => true)",
        "letters_by_char = Dict('a' => \"first\")",
    ])

    Sourcebooks.set_visual_value!(s, :values, [4, 5])
    @test visual_code(s, :values) == "values = [4, 5]"
    @test value(s, :values) == [4, 5]
    @test typeof(value(s, :values)) === Vector{Int}

    Sourcebooks.set_visual_value!(s, :values, Int[])
    @test visual_code(s, :values) == "values = Int[]"
    @test value(s, :values) == Int[]
    @test typeof(value(s, :values)) === Vector{Int}

    Sourcebooks.set_visual_value!(s, :ceiling_values, [3, 4])
    @test visual_code(s, :ceiling_values) == "const ceiling_values = [3, 4]"
    @test value(s, :ceiling_values) == [3, 4]

    Sourcebooks.set_visual_value!(s, :floats, [3])
    @test visual_code(s, :floats) == "floats = [3.0]"
    @test value(s, :floats) == [3.0]
    @test typeof(value(s, :floats)) === Vector{Float64}

    Sourcebooks.set_visual_value!(s, :flags, [true, false])
    @test visual_code(s, :flags) == "flags = [true, false]"
    @test value(s, :flags) == [true, false]

    Sourcebooks.set_visual_value!(s, :labels, ["new\nline"])
    @test visual_code(s, :labels) == "labels = [\"new\\nline\"]"
    @test value(s, :labels) == ["new\nline"]
    @test typeof(value(s, :labels)) === Vector{String}

    Sourcebooks.set_visual_value!(s, :symbols, ["right"])
    @test visual_code(s, :symbols) == "symbols = [:right]"
    @test value(s, :symbols) == [:right]

    Sourcebooks.set_visual_value!(s, :letters, ["z"])
    @test visual_code(s, :letters) == "letters = ['z']"
    @test value(s, :letters) == ['z']

    Sourcebooks.set_visual_value!(s, :nothings, [nothing])
    @test isequal(value(s, :nothings), [nothing])
    @test typeof(value(s, :nothings)) === Vector{Nothing}

    Sourcebooks.set_visual_value!(s, :missings, [nothing])
    @test isequal(value(s, :missings), [missing])
    @test typeof(value(s, :missings)) === Vector{Missing}

    Sourcebooks.set_visual_value!(s, :settings, [[:a, 2], [:b, 3]])
    @test visual_code(s, :settings) == "settings = Dict{Symbol, Int}(:a => 2, :b => 3)"
    @test value(s, :settings) == Dict(:a => 2, :b => 3)
    @test typeof(value(s, :settings)) === Dict{Symbol,Int}

    Sourcebooks.set_visual_value!(s, :settings, Pair[])
    @test visual_code(s, :settings) == "settings = Dict{Symbol, Int}()"
    @test value(s, :settings) == Dict{Symbol,Int}()

    Sourcebooks.set_visual_value!(s, :prices, [["alpha", 2]])
    @test visual_code(s, :prices) == "prices = Dict{String, Float64}(\"alpha\" => 2.0)"
    @test value(s, :prices) == Dict("alpha" => 2.0)
    @test typeof(value(s, :prices)) === Dict{String,Float64}

    Sourcebooks.set_visual_value!(s, :flags_by_int, Any[Any[1, false], Any[2, true]])
    @test visual_code(s, :flags_by_int) == "flags_by_int = Dict{Int, Bool}(1 => false, 2 => true)"
    @test value(s, :flags_by_int) == Dict(1 => false, 2 => true)

    Sourcebooks.set_visual_value!(s, :letters_by_char, [["b", "second"]])
    @test visual_code(s, :letters_by_char) == "letters_by_char = Dict{Char, String}('b' => \"second\")"
    @test value(s, :letters_by_char) == Dict('b' => "second")
end

@testitem "visual editors: no-op edits leave the original source unchanged" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "values=[1,2,3]",
        "settings=Dict(:a=>1)",
        "const ceiling_values=[1,2]",
    ])
    Sourcebooks.set_visual_value!(s, :values, [1, 2, 3])
    Sourcebooks.set_visual_value!(s, :settings, [["a", 1]])
    Sourcebooks.set_visual_value!(s, :ceiling_values, [1, 2])
    @test visual_code(s, :values) == "values=[1,2,3]"
    @test visual_code(s, :settings) == "settings=Dict(:a=>1)"
    @test visual_code(s, :ceiling_values) == "const ceiling_values=[1,2]"
end

@testitem "visual editors: reject type changes, scalar edits, and oversized edits" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "weight = 1",
        "values = [1, 2]",
        "settings = Dict(:a => 1)",
    ])

    err = try
        Sourcebooks.set_visual_value!(s, :weight, 2)
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("no visual editor", lowercase(sprint(showerror, err)))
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

    @test_throws ArgumentError Sourcebooks.set_visual_value!(s, :values, [true])
    @test_throws ArgumentError Sourcebooks.set_visual_value!(s, :settings, [[:a, [1]]])
end

@testitem "visual editors: edits rerun dependents and keep metadata" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    cell = Cell("values = [1, 2]"; metadata=Dict("title" => "Values", "effect" => "volatile"))
    dependent = Cell("doubled_total = sum(values) * 2")
    s = visual_session(Cell[cell, dependent])

    Sourcebooks.set_visual_value!(s, :values, [3, 4])
    @test value(s, :values) == [3, 4]
    @test value(s, :doubled_total) === 14
    saved = Sourcebooks.get_cell(s, cell.id)
    @test saved.code == "values = [3, 4]"
    @test saved.metadata == Dict("title" => "Values", "effect" => "volatile")
    @test visual_entry(s, :values).value_type === Vector{Int}
    @test visual_entry(s, :values).status === :ok
end

@testitem "visual editors: catalog payload and session actions expose edit data" tags=[:visual_editors, :fast] setup=[VisualEditorSetup] begin
    s = visual_session([
        "values = [1, 2, 3]",
        "const ceiling_values = [1, 2]",
        "settings = Dict(:a => 1)",
        "scalar = 5",
        "total_values = vcat(values, [4])",
        "settings_copy = Dict{Symbol, Int}()",
    ])

    payload = Sourcebooks.catalog_state_payload(s)
    by_name = Dict(entry["name"] => entry for entry in payload)
    @test by_name["values"]["visual_editor"]["kind"] == "vector"
    @test by_name["values"]["editable"] === true
    @test by_name["values"]["edit_reason"] === nothing
    @test by_name["ceiling_values"]["editable"] === true
    @test by_name["settings"]["visual_editor"]["kind"] == "dict"
    @test by_name["settings"]["editable"] === true
    @test by_name["settings_copy"]["editable"] === true
    @test by_name["scalar"]["visual_editor"] === nothing
    @test by_name["scalar"]["editable"] === false
    @test by_name["scalar"]["edit_reason"] isa String
    @test by_name["total_values"]["visual_editor"]["kind"] == "vector"
    @test by_name["total_values"]["editable"] === false
    @test by_name["total_values"]["edit_reason"] isa String

    data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "values"))
    @test data["name"] == "values"
    @test data["editor_kind"] == "vector"
    @test data["element_kind"] == "integer"
    @test data["items"] == [1, 2, 3]
    @test data["const"] === false

    const_data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "ceiling_values"))
    @test const_data["editor_kind"] == "vector"
    @test const_data["const"] === true

    dict_data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "settings"))
    @test dict_data["editor_kind"] == "dict"
    @test dict_data["key_kind"] == "symbol"
    @test dict_data["value_kind"] == "integer"
    @test dict_data["entries"] == [["a", 1]]

    cell_id = Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "values", "value" => [5, 6]))
    @test cell_id["cell_id"] == string(visual_entry(s, :values).cell)
    @test value(s, :values) == [5, 6]
    @test visual_code(s, :values) == "values = [5, 6]"

    dict_cell_id = Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "settings", "value" => [["b", 2]]))
    @test dict_cell_id["cell_id"] == string(visual_entry(s, :settings).cell)
    @test value(s, :settings) == Dict(:b => 2)
    @test visual_code(s, :settings) == "settings = Dict{Symbol, Int}(:b => 2)"
end
