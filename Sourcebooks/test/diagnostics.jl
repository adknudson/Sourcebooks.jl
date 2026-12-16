# Test items for the diagnostics area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=diagnostics julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet DiagnosticsSetup begin
    using Sourcebooks
end

@testitem "diagnostics: syntax errors, incomplete input, and unmatched delimiters" tags=[:diagnostics, :fast] setup=[DiagnosticsSetup] begin
    syntax_error = Sourcebooks.syntax_diagnostics("x = )")
    @test !isempty(syntax_error)
    @test all(d -> d["severity"] == "error", syntax_error)
    @test all(d -> 0 <= d["from"] <= d["to"] <= length("x = )"), syntax_error)

    incomplete = Sourcebooks.syntax_diagnostics("x = ")
    @test length(incomplete) == 1
    @test incomplete[1]["from"] == 4
    @test incomplete[1]["to"] == 4
    @test incomplete[1]["severity"] == "error"
    @test occursin("end of input", incomplete[1]["message"])

    unmatched = Sourcebooks.syntax_diagnostics("x = [1, 2")
    @test any(d -> occursin("]", d["message"]), unmatched)
    @test all(d -> d["severity"] == "error", unmatched)
    @test all(d -> d["from"] == 9 && d["to"] == 9, unmatched)
end

@testitem "diagnostics: a valid cell has no diagnostics" tags=[:diagnostics, :fast] setup=[DiagnosticsSetup] begin
    @test isempty(Sourcebooks.syntax_diagnostics("x = 1"))
    @test isempty(Sourcebooks.syntax_diagnostics(""))
end

@testitem "diagnostics: ranges use UTF-16 offsets for ASCII and non-ASCII source" tags=[:diagnostics, :fast] setup=[DiagnosticsSetup] begin
    ascii = Sourcebooks.syntax_diagnostics("x = 1)")
    @test ascii[1]["from"] == 5
    @test ascii[1]["to"] == 6

    non_ascii = Sourcebooks.syntax_diagnostics("α = \"β\" extra")
    @test non_ascii[1]["from"] == 7
    @test non_ascii[1]["to"] == 13

    astral = Sourcebooks.syntax_diagnostics("😀 = \"β\" extra")
    @test astral[1]["from"] == 8
    @test astral[1]["to"] == 14

    @test Sourcebooks.utf16_offset("😀x", 4) == 2
    @test Sourcebooks.utf16_offset("😀x", 5) == 3
end
