# Test items for visual value editors. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=visual_editors julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet MatrixVisualSetup begin
    using UUIDs
    using Sourcebooks
    using SourcebooksVisualEditorInterface

    function mv_session(cells::Vector{Cell})
        s = new_project(mktempdir(); name="MatrixVisualTemp")
        for cell in cells
            add_cell!(s, cell)
        end
        return s
    end

    function mv_session(codes::Vector{<:AbstractString})
        return mv_session(Cell[Cell(code) for code in codes])
    end

    function mv_entry(s::Session, name::Symbol)
        return only(filter(entry -> entry.name === name, catalog(s)))
    end

    function mv_check(s::Session, name::Symbol)
        return Sourcebooks.visual_edit_check(s, mv_entry(s, name))
    end

    function mv_code(s::Session, name::Symbol)
        return Sourcebooks.get_cell(s, mv_entry(s, name).cell).code
    end
end

@testitem "matrix visual editor: eligible explicit matrix cells" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values = Int[1 2; 3 4]",
        "const fixed = Int[1 2]",
        "single_row = Int[1 2]",
        "single_column = Int[1; 2;;]",
        "single_cell = Int[1;;]",
        "floats = Float64[1.0 2.0; 3.0 4.0]",
        "int8 = Int8[1 2; 3 4]",
        "float32 = Float32[1 2; 3 4]",
        "empty = Int[;;]",
        "float32_empty = Float32[;;]",
        "int128 = Int128[1 2; 3 4]",
        "uint128 = UInt128[1 2; 3 4]",
        "float16 = Float16[1 2; 3 4]",
        "bools = Bool[true false; false true]",
        "strings = String[\"a\" \"b\"; \"c\" \"d\"]",
    ])

    for name in (:values, :fixed, :single_row, :single_column, :single_cell,
        :floats, :int8, :float32, :empty, :float32_empty, :int128, :uint128,
        :float16, :bools, :strings)
        entry = mv_entry(s, name)
        check = mv_check(s, name)
        @test entry.visual_editor == MatrixEditor()
        @test check.editable
        @test check.reason === nothing
    end
    @test mv_check(s, :fixed).const_binding
    @test !mv_check(s, :values).const_binding
end

@testitem "matrix visual editor: rejects untyped and unsupported matrix cells" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "untyped = [1 2; 3 4]",
        "untyped_empty = [;;]",
        "constructor = Matrix{Int}(undef, 0, 0)",
        "shaped_empty = Matrix{Float64}(undef, 0, 3)",
        "reshaped = reshape([1, 2, 3, 4], 2, 2)",
        "commented = Int[1 2; 3 4] # note",
        "complexes = Complex{Int}[1+0im 2+0im; 3+0im 4+0im]",
        "any_matrix = Matrix{Any}(undef, 0, 0)",
        "bigints = BigInt[1 2; 3 4]",
        "bigfloats = BigFloat[1.0 2.0]",
        "rationals = Rational{Int}[1//2 3//4]",
        "nothings = Union{Nothing,Int}[nothing 1]",
        "missings = Union{Missing,Int}[missing 1]",
        "chars = Char['a' 'b'; 'c' 'd']",
        "symbols = Symbol[:a :b; :c :d]",
        "blocked = missing_name + Int[1 2; 3 4]",
    ])

    for name in (:untyped, :untyped_empty, :constructor, :shaped_empty,
        :reshaped, :commented, :complexes, :any_matrix, :bigints,
        :bigfloats, :rationals, :nothings, :missings, :chars, :symbols, :blocked)
        check = mv_check(s, name)
        @test !check.editable
        @test check.reason isa String
        @test !isempty(check.reason)
    end
    for name in (:untyped, :constructor, :shaped_empty, :reshaped)
        @test occursin("literal", lowercase(mv_check(s, name).reason))
    end
    @test occursin("any", lowercase(mv_check(s, :untyped_empty).reason))
    @test !occursin("literal", lowercase(mv_check(s, :any_matrix).reason))
    @test occursin("comment", lowercase(mv_check(s, :commented).reason))
    @test occursin("complex", lowercase(mv_check(s, :complexes).reason))
    @test occursin("any", lowercase(mv_check(s, :any_matrix).reason))
    @test occursin("bigint", lowercase(mv_check(s, :bigints).reason))
    @test occursin("bigfloat", lowercase(mv_check(s, :bigfloats).reason))
    @test occursin("rational", lowercase(mv_check(s, :rationals).reason))
    @test occursin("char", lowercase(mv_check(s, :chars).reason))
    @test occursin("symbol", lowercase(mv_check(s, :symbols).reason))

    mktempdir() do root
        s2 = new_project(root; name="SummaryMatrixEdit")
        add_sheet!(s2, "report.jl"; kind=:summary)
        add_cell!(s2, "report.jl", "report_matrix = Int[1 2; 3 4]"; layer=:summary)
        check = mv_check(s2, :report_matrix)
        @test !check.editable
        @test occursin("summary", lowercase(check.reason))
    end
end

@testitem "matrix visual editor: write-back preserves matrix types" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values = Int[1 2; 3 4]",
        "const fixed = Int[1 2]",
        "single_column = Int[1; 2;;]",
        "single_cell = Int[1;;]",
        "floats = Float64[1.0 2.0; 3.0 4.0]",
        "int8 = Int8[1 2; 3 4]",
        "empty = Int[;;]",
        "float32_empty = Float32[;;]",
    ])

    Sourcebooks.set_visual_value!(s, :values, [["5", "6"], ["7", "8"]])
    @test mv_code(s, :values) == "values = Int[5 6; 7 8]"
    @test value(s, :values) == [5 6; 7 8]
    @test typeof(value(s, :values)) === Matrix{Int}

    Sourcebooks.set_visual_value!(s, :values, [9 10; 11 12])
    @test mv_code(s, :values) == "values = Int[9 10; 11 12]"
    @test value(s, :values) == [9 10; 11 12]

    Sourcebooks.set_visual_value!(s, :fixed, [["3", "4"]])
    @test mv_code(s, :fixed) == "const fixed = Int[3 4]"
    @test value(s, :fixed) == [3 4]
    @test typeof(value(s, :fixed)) === Matrix{Int}

    Sourcebooks.set_visual_value!(s, :single_column, [["7"], ["8"]])
    @test mv_code(s, :single_column) == "single_column = Int[7; 8;;]"
    @test value(s, :single_column) == [7; 8;;]
    @test typeof(value(s, :single_column)) === Matrix{Int}

    Sourcebooks.set_visual_value!(s, :single_cell, [["2"]])
    @test mv_code(s, :single_cell) == "single_cell = Int[2;;]"
    @test value(s, :single_cell) == [2;;]
    @test mv_check(s, :single_cell).editable

    Sourcebooks.set_visual_value!(s, :floats, [[3, 4], [5, 6]])
    @test mv_code(s, :floats) == "floats = Float64[3.0 4.0; 5.0 6.0]"
    @test value(s, :floats) == [3.0 4.0; 5.0 6.0]
    @test typeof(value(s, :floats)) === Matrix{Float64}

    Sourcebooks.set_visual_value!(s, :int8, [["5", "6"], ["7", "8"]])
    @test mv_code(s, :int8) == "int8 = Int8[5 6; 7 8]"
    @test value(s, :int8) == Int8[5 6; 7 8]
    @test typeof(value(s, :int8)) === Matrix{Int8}

    Sourcebooks.set_visual_value!(s, :empty, Dict("rows" => 0, "columns" => 0, "items" => Any[]))
    @test mv_code(s, :empty) == "empty = Int[;;]"
    @test size(value(s, :empty)) == (0, 0)
    @test typeof(value(s, :empty)) === Matrix{Int}

    Sourcebooks.set_visual_value!(s, :float32_empty,
        Dict("rows" => 0, "columns" => 0, "items" => Any[]))
    @test mv_code(s, :float32_empty) == "float32_empty = Float32[;;]"
    @test size(value(s, :float32_empty)) == (0, 0)
    @test typeof(value(s, :float32_empty)) === Matrix{Float32}
end

@testitem "matrix visual editor: no-op edits keep original source" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values=Int[1 2;3 4]",
        "const fixed=Int[1 2]",
        "empty=Int[;;]",
    ])
    Sourcebooks.set_visual_value!(s, :values, [["1", "2"], ["3", "4"]])
    Sourcebooks.set_visual_value!(s, :fixed, [["1", "2"]])
    Sourcebooks.set_visual_value!(s, :empty, [])
    @test mv_code(s, :values) == "values=Int[1 2;3 4]"
    @test mv_code(s, :fixed) == "const fixed=Int[1 2]"
    @test mv_code(s, :empty) == "empty=Int[;;]"
end

@testitem "matrix visual editor: rejects type changes, bounds, and oversized matrices" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values = Int[1 2; 3 4]",
        "floats = Float64[1.0 2.0]",
        "small = Int8[1 2; 3 4]",
        "unsigned = UInt8[1 2; 3 4]",
        "complexes = Complex{Int}[1+0im 2+0im]",
    ])

    for raw in ([["1", "two"]], [[1.5, 2.0]], [[1, 2.5]])
        err = try
            Sourcebooks.set_visual_value!(s, :values, raw)
            nothing
        catch error
            error
        end
        @test err isa ArgumentError
        @test occursin("Int", sprint(showerror, err))
        @test mv_code(s, :values) == "values = Int[1 2; 3 4]"
    end

    err = try
        Sourcebooks.set_visual_value!(s, :floats, [["bad"]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("Float64", sprint(showerror, err))
    @test mv_code(s, :floats) == "floats = Float64[1.0 2.0]"

    err = try
        Sourcebooks.set_visual_value!(s, :small, [["1", "2"], ["3", "129"]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("range", lowercase(sprint(showerror, err)))
    @test occursin("Int8", sprint(showerror, err))
    @test mv_code(s, :small) == "small = Int8[1 2; 3 4]"

    err = try
        Sourcebooks.set_visual_value!(s, :unsigned, [["1", "2"], ["3", "-1"]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("negative", lowercase(sprint(showerror, err)))
    @test mv_code(s, :unsigned) == "unsigned = UInt8[1 2; 3 4]"

    err = try
        Sourcebooks.set_visual_value!(s, :values, fill(1, 101, 100))
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("large", lowercase(sprint(showerror, err)))

    err = try
        Sourcebooks.set_visual_value!(s, :complexes, [[1, 2]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("complex", lowercase(sprint(showerror, err)))
    @test mv_code(s, :complexes) == "complexes = Complex{Int}[1+0im 2+0im]"

    err = try
        Sourcebooks.set_visual_value!(s, :values,
            Dict("rows" => 0, "columns" => 5, "items" => Any[]))
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("empty", lowercase(sprint(showerror, err)))
    @test mv_code(s, :values) == "values = Int[1 2; 3 4]"

    @test_throws ArgumentError Sourcebooks.set_visual_value!(s, :values, [[1, 2], [3]])
end

@testitem "vector visual editor: explicit typed declarations and write-back" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values = Int8[1, 2]",
        "const fixed = UInt16[1, 2]",
        "floats = Float32[]",
        "empty = Float16[]",
        "int128 = Int128[1, 2]",
        "uint128 = UInt128[1, 2]",
        "bools = Bool[true, false]",
        "strings = String[\"a\", \"b\"]",
        "symbols = Symbol[:a, :b]",
        "chars = Char['a', 'b']",
        "untyped = [1, 2]",
        "empty_untyped = []",
        "constructor = Vector{Int}(undef, 0)",
        "bigfloat = BigFloat[1.0]",
        "bigint = BigInt[1]",
        "rational = Rational{Int}[1//2]",
        "nothings = Nothing[]",
        "missings = Missing[]",
    ])

    for name in (:values, :fixed, :floats, :empty, :int128, :uint128,
        :bools, :strings)
        entry = mv_entry(s, name)
        check = mv_check(s, name)
        @test entry.visual_editor == VectorEditor()
        @test check.editable
        @test check.reason === nothing
    end
    for name in (:untyped, :empty_untyped, :constructor, :bigfloat,
        :bigint, :rational, :nothings, :missings, :symbols, :chars)
        check = mv_check(s, name)
        @test !check.editable
        @test check.reason isa String
        @test !isempty(check.reason)
    end

    Sourcebooks.set_visual_value!(s, :values, ["3", "4"])
    @test mv_code(s, :values) == "values = Int8[3, 4]"
    @test value(s, :values) == Int8[3, 4]
    @test typeof(value(s, :values)) === Vector{Int8}

    Sourcebooks.set_visual_value!(s, :fixed, ["5", "6"])
    @test mv_code(s, :fixed) == "const fixed = UInt16[5, 6]"
    @test value(s, :fixed) == UInt16[5, 6]

    Sourcebooks.set_visual_value!(s, :floats, ["1e100"])
    @test mv_code(s, :floats) == "floats = Float32[Inf]"
    @test value(s, :floats) == Float32[Inf]
    @test typeof(value(s, :floats)) === Vector{Float32}
    @test mv_check(s, :floats).editable

    Sourcebooks.set_visual_value!(s, :floats, ["NaN"])
    @test mv_code(s, :floats) == "floats = Float32[NaN]"
    @test isnan(only(value(s, :floats)))
    @test mv_check(s, :floats).editable

    Sourcebooks.set_visual_value!(s, :empty, [])
    @test mv_code(s, :empty) == "empty = Float16[]"
    @test isempty(value(s, :empty))
    @test typeof(value(s, :empty)) === Vector{Float16}

    Sourcebooks.set_visual_value!(s, :int128,
        ["123456789012345678901234567890"])
    @test mv_code(s, :int128) == "int128 = Int128[123456789012345678901234567890]"
    @test value(s, :int128) == Int128[123456789012345678901234567890]

    Sourcebooks.set_visual_value!(s, :int128, [string(typemin(Int128))])
    @test value(s, :int128) == Int128[typemin(Int128)]
    @test mv_check(s, :int128).editable

    Sourcebooks.set_visual_value!(s, :uint128,
        ["340282366920938463463374607431768211455"])
    @test mv_code(s, :uint128) ==
        "uint128 = UInt128[340282366920938463463374607431768211455]"
    @test value(s, :uint128) ==
        UInt128[340282366920938463463374607431768211455]
    @test mv_check(s, :uint128).editable

    Sourcebooks.set_visual_value!(s, :strings, ["new", "value"])
    @test mv_code(s, :strings) == "strings = String[\"new\", \"value\"]"
    @test value(s, :strings) == ["new", "value"]

    err = try
        Sourcebooks.set_visual_value!(s, :values, ["129"])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("range", lowercase(sprint(showerror, err)))
    @test mv_code(s, :values) == "values = Int8[3, 4]"

    err = try
        Sourcebooks.set_visual_value!(s, :fixed, ["-1"])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("negative", lowercase(sprint(showerror, err)))
    @test mv_code(s, :fixed) == "const fixed = UInt16[5, 6]"
end

@testitem "dict visual editor: requires explicit typed declarations" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "settings = Dict{String, Int}(\"a\" => 1)",
        "empty = Dict{String, Int}()",
        "const fixed = Dict{Int8, UInt8}(1 => 2)",
        "float32 = Dict{Float32, Float64}(1.5 => 2.5)",
        "bools = Dict{Bool, String}(true => \"yes\")",
        "int128 = Dict{Int128, UInt128}(1 => 2)",
        "untyped_empty = Dict()",
        "untyped_nonempty = Dict(\"a\" => 1)",
        "any_value = Dict{String, Any}()",
        "any_key = Dict{Any, Int}()",
        "vector_value = Dict{String, Vector{Int}}()",
        "symbol_value = Dict{Int, Symbol}()",
        "char_key = Dict{Char, Int}('a' => 1)",
        "commented = Dict{String, Int}(\"a\" => 1) # note",
        "blocked = missing_name + Dict{String, Int}()",
    ])

    for name in (:settings, :empty, :fixed, :float32, :bools, :int128)
        entry = mv_entry(s, name)
        check = mv_check(s, name)
        @test entry.visual_editor == DictEditor()
        @test check.editable
        @test check.reason === nothing
    end
    @test mv_check(s, :fixed).const_binding
    @test !mv_check(s, :settings).const_binding

    for name in (:untyped_empty, :untyped_nonempty, :any_value, :any_key,
        :vector_value, :symbol_value, :char_key, :commented, :blocked)
        check = mv_check(s, name)
        @test !check.editable
        @test check.reason isa String
        @test !isempty(check.reason)
    end
    for name in (:untyped_empty, :untyped_nonempty)
        reason = lowercase(mv_check(s, name).reason)
        @test occursin("declare", reason)
        @test occursin("explicit", reason)
    end
    @test occursin("any", lowercase(mv_check(s, :any_value).reason))
    @test occursin("any", lowercase(mv_check(s, :any_key).reason))
    @test occursin("vector", lowercase(mv_check(s, :vector_value).reason))
    @test occursin("symbol", lowercase(mv_check(s, :symbol_value).reason))
    @test occursin("char", lowercase(mv_check(s, :char_key).reason))
    @test occursin("comment", lowercase(mv_check(s, :commented).reason))
end

@testitem "dict visual editor: write-back preserves types and no-op source" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "settings = Dict{String, Int}(\"a\" => 1, \"b\" => 2)",
        "const fixed = Dict{Int8, UInt8}(1 => 2)",
        "empty=Dict{String,Int}()",
        "float32 = Dict{Float32, Float64}(1.5 => 2.5)",
        "int128 = Dict{Int128, UInt128}(1 => 2)",
    ])

    Sourcebooks.set_visual_value!(s, :settings, [["new", "3"], ["old", "4"]])
    @test mv_code(s, :settings) ==
        "settings = Dict{String, Int}(\"new\" => 3, \"old\" => 4)"
    @test value(s, :settings) == Dict("new" => 3, "old" => 4)
    @test typeof(value(s, :settings)) === Dict{String,Int}

    Sourcebooks.set_visual_value!(s, :fixed, [["3", "4"]])
    @test mv_code(s, :fixed) == "const fixed = Dict{Int8, UInt8}(3 => 4)"
    @test value(s, :fixed) == Dict(Int8(3) => UInt8(4))
    @test typeof(value(s, :fixed)) === Dict{Int8,UInt8}

    Sourcebooks.set_visual_value!(s, :empty, [["a", "1"]])
    @test mv_code(s, :empty) == "empty = Dict{String, Int}(\"a\" => 1)"
    @test value(s, :empty) == Dict("a" => 1)
    @test typeof(value(s, :empty)) === Dict{String,Int}

    Sourcebooks.set_visual_value!(s, :float32, [[1.5, 2.5]])
    @test mv_code(s, :float32) == "float32 = Dict{Float32, Float64}(1.5 => 2.5)"
    @test value(s, :float32) == Dict(Float32(1.5) => 2.5)
    @test typeof(value(s, :float32)) === Dict{Float32,Float64}

    Sourcebooks.set_visual_value!(s, :int128,
        [["123456789012345678901234567890", "340282366920938463463374607431768211455"]])
    @test value(s, :int128) ==
        Dict(Int128(123456789012345678901234567890) =>
            UInt128(340282366920938463463374607431768211455))
    @test typeof(value(s, :int128)) === Dict{Int128,UInt128}

    s2 = mv_session(["empty=Dict{String,Int}()"])
    Sourcebooks.set_visual_value!(s2, :empty, Any[])
    @test mv_code(s2, :empty) == "empty=Dict{String,Int}()"
end

@testitem "dict visual editor: rejects type changes, bounds, and duplicate keys" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "settings = Dict{String, Int}(\"a\" => 1)",
        "fixed = Dict{Int8, UInt8}(1 => 2)",
    ])

    for raw in ([["a", "2.5"]], [[1, 2]], [["a", 2, 3]])
        err = try
            Sourcebooks.set_visual_value!(s, :settings, raw)
            nothing
        catch error
            error
        end
        @test err isa ArgumentError
        @test mv_code(s, :settings) == "settings = Dict{String, Int}(\"a\" => 1)"
    end

    err = try
        Sourcebooks.set_visual_value!(s, :settings, [["a", "1"], ["a", "2"]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("duplicate", lowercase(sprint(showerror, err)))
    @test mv_code(s, :settings) == "settings = Dict{String, Int}(\"a\" => 1)"

    err = try
        Sourcebooks.set_visual_value!(s, :fixed, [["129", "2"]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("range", lowercase(sprint(showerror, err)))
    @test occursin("Int8", sprint(showerror, err))
    @test mv_code(s, :fixed) == "fixed = Dict{Int8, UInt8}(1 => 2)"

    err = try
        Sourcebooks.set_visual_value!(s, :fixed, [["1", "-1"]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("negative", lowercase(sprint(showerror, err)))
    @test mv_code(s, :fixed) == "fixed = Dict{Int8, UInt8}(1 => 2)"
end

@testitem "dict visual editor: payload metadata and session actions" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "settings = Dict{String, Int8}(\"a\" => 1)",
        "typed = Dict{UInt16, Int8}()",
    ])

    payload = Sourcebooks.catalog_state_payload(s)
    by_name = Dict(entry["name"] => entry for entry in payload)
    @test by_name["settings"]["visual_editor"]["kind"] == "dict"
    @test by_name["settings"]["editable"] === true
    @test by_name["typed"]["editable"] === true

    data = Sourcebooks.session_read(s, "visual_edit_data",
        Dict("name" => "settings"))
    @test data["editor_kind"] == "dict"
    @test data["key_kind"] == "string"
    @test data["value_kind"] == "integer"
    @test data["key_type"] == "String"
    @test data["dict_value_type"] == "Int8"
    @test !haskey(data, "key_min")
    @test data["value_min"] == "-128"
    @test data["value_max"] == "127"
    @test data["entries"] == Any[Any["a", "1"]]

    typed_data = Sourcebooks.session_read(s, "visual_edit_data",
        Dict("name" => "typed"))
    @test typed_data["key_min"] == "0"
    @test typed_data["key_max"] == "65535"
    @test typed_data["value_min"] == "-128"
    @test typed_data["value_max"] == "127"
    @test isempty(typed_data["entries"])

    result = Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "typed", "value" => [["5", "-2"]]))
    @test result["cell_id"] == string(mv_entry(s, :typed).cell)
    @test value(s, :typed) == Dict(UInt16(5) => Int8(-2))
    @test mv_code(s, :typed) == "typed = Dict{UInt16, Int8}(5 => -2)"
    @test mv_entry(s, :typed).value_type === Dict{UInt16,Int8}

    @test_throws ArgumentError Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "typed", "value" => [["65536", "1"]]))
    @test mv_code(s, :typed) == "typed = Dict{UInt16, Int8}(5 => -2)"
end

@testitem "floating point visual editors: nonfinite literals" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "f16 = Float16[]",
        "f32 = Float32[]",
        "f64 = Float64[]",
        "m16 = Float16[Inf16 NaN16; -Inf16 NaN16]",
        "m32 = Float32[Inf32 NaN32; -Inf32 NaN32]",
        "m64 = Float64[Inf64 NaN64; -Inf64 NaN64]",
    ])
    for name in (:f16, :f32, :f64, :m16, :m32, :m64)
        check = mv_check(s, name)
        @test check.editable
        @test check.reason === nothing
    end

    for (name, input, expected) in (
        (:f16, "Inf16", Float16[Inf16]),
        (:f32, "-Inf32", Float32[-Inf32]),
        (:f64, "NaN64", Float64[NaN]),
    )
        Sourcebooks.set_visual_value!(s, name, [input])
        @test isequal(value(s, name), expected)
        @test mv_check(s, name).editable
    end

    Sourcebooks.set_visual_value!(s, :f16, ["NaN32"])
    @test isnan(only(value(s, :f16)))
    @test typeof(value(s, :f16)) === Vector{Float16}

    Sourcebooks.set_visual_value!(s, :f64, ["Inf16"])
    @test value(s, :f64) == Float64[Inf]

    Sourcebooks.set_visual_value!(s, :f32, ["NaN64"])
    @test isnan(only(value(s, :f32)))
    @test typeof(value(s, :f32)) === Vector{Float32}

    @test_throws ArgumentError Sourcebooks.set_visual_value!(s, :f32, ["Inf128"])
end

@testitem "matrix visual editor: edits rerun dependents and keep metadata" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    cell = Cell("matrix = Int[1 2; 3 4]";
        metadata=Dict("title" => "Matrix", "effect" => "volatile"))
    dependent = Cell("total = sum(matrix)")
    s = mv_session(Cell[cell, dependent])

    Sourcebooks.set_visual_value!(s, :matrix, [["5", "6"], ["7", "8"]])
    @test value(s, :matrix) == [5 6; 7 8]
    @test value(s, :total) === 26
    saved = Sourcebooks.get_cell(s, cell.id)
    @test saved.code == "matrix = Int[5 6; 7 8]"
    @test saved.metadata == Dict("title" => "Matrix", "effect" => "volatile")
    entry = mv_entry(s, :matrix)
    @test entry.value_type === Matrix{Int}
    @test entry.status === :ok
end

@testitem "matrix visual editor: catalog payload and session actions" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "matrix = Int[1 2; 3 4]",
        "const fixed = Int[1 2]",
        "empty = Int[;;]",
        "vector = Int8[1, 2]",
        "scalar = 5",
        "scaled = matrix .* 2",
    ])

    payload = Sourcebooks.catalog_state_payload(s)
    by_name = Dict(entry["name"] => entry for entry in payload)
    @test by_name["matrix"]["visual_editor"]["kind"] == "matrix"
    @test by_name["matrix"]["editable"] === true
    @test by_name["matrix"]["edit_reason"] === nothing
    @test by_name["scalar"]["visual_editor"] === nothing
    @test by_name["scalar"]["editable"] === false
    @test by_name["scaled"]["visual_editor"]["kind"] == "matrix"
    @test by_name["scaled"]["editable"] === false
    @test by_name["scaled"]["edit_reason"] isa String

    data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "matrix"))
    @test data["editor_kind"] == "matrix"
    @test data["element_kind"] == "integer"
    @test data["element_type"] == string(Int)
    @test data["element_min"] == string(typemin(Int))
    @test data["element_max"] == string(typemax(Int))
    @test data["rows"] == 2
    @test data["columns"] == 2
    @test data["items"] == Any[Any["1", "2"], Any["3", "4"]]
    @test data["const"] === false

    vector_data = Sourcebooks.session_read(s, "visual_edit_data",
        Dict("name" => "vector"))
    @test vector_data["editor_kind"] == "vector"
    @test vector_data["element_kind"] == "integer"
    @test vector_data["element_type"] == "Int8"
    @test vector_data["element_min"] == "-128"
    @test vector_data["element_max"] == "127"
    @test vector_data["items"] == Any["1", "2"]

    const_data = Sourcebooks.session_read(s, "visual_edit_data",
        Dict("name" => "fixed"))
    @test const_data["editor_kind"] == "matrix"
    @test const_data["const"] === true
    @test const_data["rows"] == 1
    @test const_data["columns"] == 2

    empty_data = Sourcebooks.session_read(s, "visual_edit_data",
        Dict("name" => "empty"))
    @test empty_data["rows"] == 0
    @test empty_data["columns"] == 0
    @test isempty(empty_data["items"])

    result = Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "matrix", "value" => [["5", "6"], ["7", "8"]]))
    @test result["cell_id"] == string(mv_entry(s, :matrix).cell)
    @test value(s, :matrix) == [5 6; 7 8]
    @test mv_code(s, :matrix) == "matrix = Int[5 6; 7 8]"
    @test mv_entry(s, :matrix).value_type === Matrix{Int}

    Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "vector", "value" => ["3", "4"]))
    @test mv_code(s, :vector) == "vector = Int8[3, 4]"

    @test_throws ArgumentError Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "matrix", "value" => [["5", "bad"]]))
    @test mv_code(s, :matrix) == "matrix = Int[5 6; 7 8]"
end
