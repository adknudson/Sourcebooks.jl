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

@testitem "matrix visual editor: eligible matrix cells" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values = [1 2; 3 4]",
        "const fixed = [1 2; 3 4]",
        "single_row = [1 2]",
        "single_column = [1; 2;;]",
        "floats = [1.0 2.0; 3.0 4.0]",
        "empty = Matrix{Int}(undef, 0, 0)",
        "empty_typed = Int[;;]",
        "empty_columns = Matrix{Float64}(undef, 0, 3)",
    ])

    for name in (:values, :fixed, :single_row, :single_column, :floats,
        :empty, :empty_typed, :empty_columns)
        entry = mv_entry(s, name)
        check = mv_check(s, name)
        @test entry.visual_editor == MatrixEditor()
        @test check.editable
        @test check.reason === nothing
    end
    @test mv_check(s, :fixed).const_binding
    @test !mv_check(s, :values).const_binding
end

@testitem "matrix visual editor: rejects non-literal and unsupported matrix cells" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values = [1 2; 3 4]",
        "reshaped = reshape([1, 2, 3, 4], 2, 2)",
        "commented = [1 2; 3 4] # note",
        "complexes = [1+0im 2+0im; 3+0im 4+0im]",
        "any_matrix = Matrix{Any}(undef, 0, 0)",
        "wrong_literal_type = Float64[1 2; 3 4]",
        "blocked = missing_name + [1 2; 3 4]",
    ])

    for name in (:reshaped, :commented, :complexes, :any_matrix,
        :wrong_literal_type, :blocked)
        check = mv_check(s, name)
        @test !check.editable
        @test check.reason isa String
        @test !isempty(check.reason)
    end
    @test occursin("literal", lowercase(mv_check(s, :reshaped).reason))
    @test occursin("literal", lowercase(mv_check(s, :wrong_literal_type).reason))
    @test occursin("comment", lowercase(mv_check(s, :commented).reason))
    @test occursin("complex", lowercase(mv_check(s, :complexes).reason))
    @test occursin("any", lowercase(mv_check(s, :any_matrix).reason))

    mktempdir() do root
        s2 = new_project(root; name="SummaryMatrixEdit")
        add_sheet!(s2, "report.jl"; kind=:summary)
        add_cell!(s2, "report.jl", "report_matrix = [1 2; 3 4]"; layer=:summary)
        check = mv_check(s2, :report_matrix)
        @test !check.editable
        @test occursin("summary", lowercase(check.reason))
    end
end

@testitem "matrix visual editor: write-back preserves matrix types" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values = [1 2; 3 4]",
        "const fixed = [1 2]",
        "single_column = [1; 2;;]",
        "floats = [1.0 2.0; 3.0 4.0]",
        "empty = Matrix{Int}(undef, 0, 0)",
        "empty_columns = Matrix{Float64}(undef, 0, 3)",
    ])

    Sourcebooks.set_visual_value!(s, :values, [[5, 6], [7, 8]])
    @test mv_code(s, :values) == "values = [5 6; 7 8]"
    @test value(s, :values) == [5 6; 7 8]
    @test typeof(value(s, :values)) === Matrix{Int}

    Sourcebooks.set_visual_value!(s, :values, [9 10; 11 12])
    @test mv_code(s, :values) == "values = [9 10; 11 12]"
    @test value(s, :values) == [9 10; 11 12]

    Sourcebooks.set_visual_value!(s, :fixed, [[3, 4]])
    @test mv_code(s, :fixed) == "const fixed = [3 4]"
    @test value(s, :fixed) == [3 4]
    @test typeof(value(s, :fixed)) === Matrix{Int}

    Sourcebooks.set_visual_value!(s, :single_column, [[7], [8]])
    @test mv_code(s, :single_column) == "single_column = [7; 8;;]"
    @test value(s, :single_column) == [7; 8;;]
    @test typeof(value(s, :single_column)) === Matrix{Int}

    Sourcebooks.set_visual_value!(s, :floats, [[3, 4], [5, 6]])
    @test mv_code(s, :floats) == "floats = [3.0 4.0; 5.0 6.0]"
    @test value(s, :floats) == [3.0 4.0; 5.0 6.0]
    @test typeof(value(s, :floats)) === Matrix{Float64}

    Sourcebooks.set_visual_value!(s, :empty_columns,
        Dict("rows" => 0, "columns" => 5, "items" => Any[]))
    @test mv_code(s, :empty_columns) == "empty_columns = Matrix{Float64}(undef, 0, 5)"
    @test size(value(s, :empty_columns)) == (0, 5)
    @test typeof(value(s, :empty_columns)) === Matrix{Float64}

    Sourcebooks.set_visual_value!(s, :values, [])
    @test mv_code(s, :values) == "values = Matrix{Int}(undef, 0, 0)"
    @test value(s, :values) == Matrix{Int}(undef, 0, 0)
    @test typeof(value(s, :values)) === Matrix{Int}
end

@testitem "matrix visual editor: no-op edits keep the original source" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values=[1 2;3 4]",
        "const fixed=[1 2]",
        "empty=Int[;;]",
    ])
    Sourcebooks.set_visual_value!(s, :values, [[1, 2], [3, 4]])
    Sourcebooks.set_visual_value!(s, :fixed, [[1, 2]])
    Sourcebooks.set_visual_value!(s, :empty, [])
    @test mv_code(s, :values) == "values=[1 2;3 4]"
    @test mv_code(s, :fixed) == "const fixed=[1 2]"
    @test mv_code(s, :empty) == "empty=Int[;;]"
end

@testitem "matrix visual editor: rejects type changes and oversized matrices" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "values = [1 2; 3 4]",
        "floats = [1.0 2.0]",
        "complexes = [1+0im 2+0im]",
    ])

    for raw in ([[1, "two"]], [[1.5, 2.0]], Matrix{Float64}([1 2; 3 4]))
        err = try
            Sourcebooks.set_visual_value!(s, :values, raw)
            nothing
        catch error
            error
        end
        @test err isa ArgumentError
        @test occursin("integer", lowercase(sprint(showerror, err)))
        @test mv_code(s, :values) == "values = [1 2; 3 4]"
    end

    err = try
        Sourcebooks.set_visual_value!(s, :floats, [["bad"]])
        nothing
    catch error
        error
    end
    @test err isa ArgumentError
    @test occursin("number", lowercase(sprint(showerror, err)))
    @test mv_code(s, :floats) == "floats = [1.0 2.0]"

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
    @test mv_code(s, :complexes) == "complexes = [1+0im 2+0im]"

    @test_throws ArgumentError Sourcebooks.set_visual_value!(s, :values, [[1, 2], [3]])
end

@testitem "matrix visual editor: edits rerun dependents and keep metadata" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    cell = Cell("matrix = [1 2; 3 4]"; metadata=Dict("title" => "Matrix", "effect" => "volatile"))
    dependent = Cell("total = sum(matrix)")
    s = mv_session(Cell[cell, dependent])

    Sourcebooks.set_visual_value!(s, :matrix, [[5, 6], [7, 8]])
    @test value(s, :matrix) == [5 6; 7 8]
    @test value(s, :total) === 26
    saved = Sourcebooks.get_cell(s, cell.id)
    @test saved.code == "matrix = [5 6; 7 8]"
    @test saved.metadata == Dict("title" => "Matrix", "effect" => "volatile")
    entry = mv_entry(s, :matrix)
    @test entry.value_type === Matrix{Int}
    @test entry.status === :ok
end

@testitem "matrix visual editor: catalog payload and session actions" tags=[:visual_editors, :fast] setup=[MatrixVisualSetup] begin
    s = mv_session([
        "matrix = [1 2; 3 4]",
        "const fixed = [1 2]",
        "empty = Matrix{Int}(undef, 0, 0)",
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
    @test data["rows"] == 2
    @test data["columns"] == 2
    @test data["items"] == Any[Any[1, 2], Any[3, 4]]
    @test data["const"] === false

    const_data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "fixed"))
    @test const_data["editor_kind"] == "matrix"
    @test const_data["const"] === true
    @test const_data["rows"] == 1
    @test const_data["columns"] == 2

    empty_data = Sourcebooks.session_read(s, "visual_edit_data", Dict("name" => "empty"))
    @test empty_data["rows"] == 0
    @test empty_data["columns"] == 0
    isempty(empty_data["items"])

    result = Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "matrix", "value" => [[5, 6], [7, 8]]))
    @test result["cell_id"] == string(mv_entry(s, :matrix).cell)
    @test value(s, :matrix) == [5 6; 7 8]
    @test mv_code(s, :matrix) == "matrix = [5 6; 7 8]"
    @test mv_entry(s, :matrix).value_type === Matrix{Int}

    @test_throws ArgumentError Sourcebooks.session_action!(s, "update_visual_value",
        Dict("name" => "matrix", "value" => [[5, "bad"]]))
    @test mv_code(s, :matrix) == "matrix = [5 6; 7 8]"
end
