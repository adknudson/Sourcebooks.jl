# Test items for the visual editor interface contract. Run with the catalog tag:
#   SOURCEBOOKS_TEST_TAGS=catalog julia --startup-file=no --project=Sourcebooks -e 'using Pkg; Pkg.test()'

@testsnippet VisualEditorInterfaceSetup begin
    using SourcebooksVisualEditorInterface
end

@testitem "visual editor interface: defaults and descriptors" tags=[:catalog, :fast] setup=[VisualEditorInterfaceSetup] begin
    @test visual_editor(Regex) === nothing
    @test !has_visual_editor(Regex)

    @test ScalarEditor() isa VisualEditorKind
    @test VectorEditor() isa VisualEditorKind
    @test DictEditor() isa VisualEditorKind
    @test TableEditor() isa VisualEditorKind

    custom = CustomEditor(:missing_widget)
    @test custom isa VisualEditorKind
    @test custom.id === :missing_widget

    wrapper = VisualEditor(DictEditor())
    @test wrapper.kind == DictEditor()
    @test isempty(wrapper.options)

    with_options = VisualEditor(VectorEditor(), (; element = ScalarEditor()))
    @test with_options.kind == VectorEditor()
    @test with_options.options.element == ScalarEditor()
end
