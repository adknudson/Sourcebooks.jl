# Test items for the completions area. Run only this area with
#   SOURCEBOOKS_TEST_TAGS=completions julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet CompletionsSetup begin
    using Sourcebooks
    import REPL

    const COMPLETIONS_EXAMPLE_ROOT = joinpath(@__DIR__, "..", "..", "examples", "reactive_project")

    function completion_workspace()
        workspace = Module(:CompletionWorkspace)
        Core.eval(workspace, quote
            foo = 1
            zeta = 2
            bar(x) = x
            struct Baz
                q
            end
        end)
        Core.eval(workspace, :(module Inner
            value = 3
        end))
        return workspace
    end

end

@testitem "completions: completion item mapping" tags=[:completions, :fast] setup=[CompletionsSetup] begin
    workspace = completion_workspace()
    completions = REPL.REPLCompletions.Completion[
        REPL.REPLCompletions.ModuleCompletion(workspace, "foo"),
        REPL.REPLCompletions.KeywordCompletion("for"),
    ]
    items = Sourcebooks.completion_items(completions, workspace)

    @test length(items) == 2
    foo = items[findfirst(item -> item["label"] == "foo", items)]
    @test foo["insert"] == "foo"
    @test foo["kind"] == "text"
    @test foo["detail"] == "Int64"
    @test foo["from_notebook"]
    @test !foo["exported"]

    keyword = items[findfirst(item -> item["label"] == "for", items)]
    @test keyword["kind"] == "keyword"
    @test !keyword["from_notebook"]

    field = Sourcebooks.completion_items(
        REPL.REPLCompletions.Completion[REPL.REPLCompletions.FieldCompletion(Int, :re)], workspace,
    )
    @test field[1]["kind"] == "field"

    property_item = Sourcebooks.completion_items(
        REPL.REPLCompletions.Completion[REPL.REPLCompletions.PropertyCompletion(1, :real)],
        workspace,
    )
    @test property_item[1]["kind"] == "property"
end

@testitem "completions: completion filtering and sort order" tags=[:completions, :fast] setup=[CompletionsSetup] begin
    workspace = completion_workspace()
    completions = REPL.REPLCompletions.Completion[
        REPL.REPLCompletions.ModuleCompletion(workspace, "zeta"),
        REPL.REPLCompletions.ModuleCompletion(workspace, "foo"),
        REPL.REPLCompletions.ModuleCompletion(Base, "sin"),
        REPL.REPLCompletions.ModuleCompletion(Base, "abs"),
        REPL.REPLCompletions.ModuleCompletion(workspace, "Alpha"),
        REPL.REPLCompletions.ModuleCompletion(workspace, "include"),
        REPL.REPLCompletions.ModuleCompletion(workspace, "#hidden"),
    ]
    items = Sourcebooks.completion_items(completions, workspace)
    @test [item["label"] for item in items] == ["abs", "sin", "foo", "zeta", "Alpha"]
    @test !any(item -> item["label"] in ("include", "#hidden"), items)
end

@testitem "completions: workspace and field completions" tags=[:completions, :fast] setup=[CompletionsSetup] begin
    session = open_project(COMPLETIONS_EXAMPLE_ROOT)
    local_result = Sourcebooks.completions_payload("weig", 4, session.workspace, session.root)
    labels = [item["label"] for item in local_result["items"]]
    @test "weight" in labels
    @test "weighted_sum" in labels
    @test local_result["start"] == 0
    @test local_result["stop"] == 4
    weighted = local_result["items"][findfirst(item -> item["label"] == "weighted_sum",
        local_result["items"])]
    @test weighted["kind"] == "function"
    @test weighted["from_notebook"]

    field_result = Sourcebooks.completions_payload("TOML.par", 8, session.workspace,
        session.root)
    @test field_result["start"] == 5
    @test field_result["stop"] == 8
    parsefile = field_result["items"][findfirst(item -> item["label"] == "parsefile",
        field_result["items"])]
    @test parsefile["kind"] == "function"
    @test !parsefile["from_notebook"]

    hidden = Sourcebooks.completions_payload("incl", 4, session.workspace, session.root)
    @test !any(item -> item["label"] == "include", hidden["items"])
end

@testitem "completions: path completions use the project root" tags=[:completions, :fast] setup=[CompletionsSetup] begin
    root = mktempdir()
    mkpath(joinpath(root, "data"))
    touch(joinpath(root, "data", "alpha.csv"))
    touch(joinpath(root, "data", "beta.csv"))

    payload = Sourcebooks.completions_payload("\"data/al", 8, Main, root)
    @test payload["start"] == 1
    @test payload["stop"] == 8
    @test [item["label"] for item in payload["items"]] == ["data/alpha.csv"]
    @test payload["items"][1]["kind"] == "path"

    directory = Sourcebooks.completions_payload("\"data/", 6, Main, root)
    @test [item["label"] for item in directory["items"]] ==
        ["data/alpha.csv", "data/beta.csv"]
end

@testitem "completions: operator completions" tags=[:completions, :fast] setup=[CompletionsSetup] begin
    session = open_project(COMPLETIONS_EXAMPLE_ROOT)
    operators = Sourcebooks.completions_payload("Base.", 5, session.workspace,
        session.root; operators=true)
    labels = [item["label"] for item in operators["items"]]
    @test "+" in labels
    @test "===" in labels
    @test "≤" in labels
    @test !("abs" in labels)
    @test !("@time" in labels)
    @test operators["too_long"] === false

    names = Sourcebooks.completions_payload("Base.", 5, session.workspace, session.root)
    @test "abs" in [item["label"] for item in names["items"]]
end
