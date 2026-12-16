# Test items for the docs area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=docs julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet DocsSetup begin
    using Sourcebooks

    function docs_workspace()
        workspace = Module(:DocsWorkspace)
        Core.eval(workspace, Meta.parseall("""
        \"\"\"
            weighted(value)

        Double a value and explain the argument.

        Use `Main.DocsWorkspace.weighted` in a report.
        \"\"\"
        weighted(value) = 2value

        hidden = 1
        \"\"\"
        Shape of a workbook.
        \"\"\"
        struct Shape end
        \"\"\"
            area(shape)

        Area of one shape.
        \"\"\"
        area(shape::Shape) = 1.0
        \"\"\"
            area(shape, scale)

        Area of one shape, scaled.
        \"\"\"
        area(shape::Shape, scale) = scale
        """))
        return workspace
    end

end

@testitem "docs: docs for a workspace binding" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    payload = Sourcebooks.docs_payload(workspace, "weighted")

    @test payload["query"] == "weighted"
    @test payload["title"] == "weighted"
    @test payload["body"] isa String
    @test occursin("Double a value", payload["body"])
    @test isempty(payload["suggestions"])
end

@testitem "docs: docs strip the workspace module name" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    body = Sourcebooks.docs_payload(workspace, "weighted")["body"]

    # The docstring names the binding with its workspace prefix. The panel
    # shows the same name a reader uses in a cell.
    @test occursin("Use <code>weighted</code>", body)
    @test !occursin("Main.DocsWorkspace", body)
end

@testitem "docs: docs for a keyword" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    payload = Sourcebooks.docs_payload(workspace, "struct")

    @test payload["title"] == "struct"
    @test payload["body"] isa String
    @test occursin("struct", payload["body"])
end

@testitem "docs: docs for a Base name" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    payload = Sourcebooks.docs_payload(workspace, "sum")

    # The title names the module that owns the docstring.
    @test payload["title"] == "Base.sum"
    @test payload["body"] isa String
    @test occursin("sum", payload["body"])
end

@testitem "docs: docs for a qualified name" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    payload = Sourcebooks.docs_payload(workspace, "Base.sum")

    @test payload["title"] == "Base.sum"
    @test payload["body"] isa String
    @test occursin("sum", payload["body"])
end

@testitem "docs: docs for a value with no docstring" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    payload = Sourcebooks.docs_payload(workspace, "hidden")

    @test payload["title"] == "hidden"
    @test payload["body"] === nothing
    @test isempty(payload["suggestions"])
end

@testitem "docs: docs for an unknown name suggests names" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    payload = Sourcebooks.docs_payload(workspace, "weightd")

    @test payload["body"] === nothing
    @test "weighted" in payload["suggestions"]
    @test length(payload["suggestions"]) <= Sourcebooks.MAX_DOC_SUGGESTIONS
end

@testitem "docs: docs never run a call" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    Core.eval(workspace, Meta.parseall("""
    side_effect = Ref(0)
    record!() = (side_effect[] += 1)
    """))
    payload = Sourcebooks.docs_payload(workspace, "record!()")

    @test payload["body"] === nothing
    @test Core.eval(workspace, :(side_effect[])) == 0
end

@testitem "docs: docs for an empty query" tags=[:docs, :fast] setup=[DocsSetup] begin
    workspace = docs_workspace()
    payload = Sourcebooks.docs_payload(workspace, "   ")

    @test payload["query"] == ""
    @test payload["title"] == ""
    @test payload["body"] === nothing
    @test isempty(payload["suggestions"])
end
