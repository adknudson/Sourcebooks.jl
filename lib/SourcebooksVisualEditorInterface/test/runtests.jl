using Test
using SourcebooksVisualEditorInterface

struct TestValue end
struct OtherValue end

SourcebooksVisualEditorInterface.visual_editor(::Type{TestValue}) = ScalarEditor()

@testset "visual editor interface contract" begin
    @test visual_editor(Int) === nothing
    @test !has_visual_editor(Int)

    @test visual_editor(TestValue) == ScalarEditor()
    @test visual_editor(OtherValue) === nothing
    @test has_visual_editor(TestValue)
    @test !has_visual_editor(OtherValue)

    @test ScalarEditor() isa VisualEditorKind
    @test VectorEditor() isa VisualEditorKind
    @test DictEditor() isa VisualEditorKind
    @test MatrixEditor() isa VisualEditorKind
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
