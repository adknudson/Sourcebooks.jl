module SourcebooksVisualEditorInterface

export VisualEditorKind, ScalarEditor, VectorEditor, DictEditor, MatrixEditor, TableEditor, CustomEditor
export VisualEditor, visual_editor, has_visual_editor

"""
    VisualEditorKind

Base type for the built-in editor descriptors. A plugin returns one of these
kinds from `visual_editor` so the browser can pick a widget for the value type.
"""
abstract type VisualEditorKind end

struct ScalarEditor <: VisualEditorKind end
struct VectorEditor <: VisualEditorKind end
struct DictEditor <: VisualEditorKind end
struct MatrixEditor <: VisualEditorKind end
struct TableEditor <: VisualEditorKind end

struct CustomEditor <: VisualEditorKind
    id::Symbol
end

"""
    VisualEditor(kind, options=NamedTuple())

Pair an editor kind with extra options for the browser widget.
"""
struct VisualEditor
    kind::VisualEditorKind
    options::NamedTuple
end

VisualEditor(kind::VisualEditorKind) = VisualEditor(kind, NamedTuple())

"""
    visual_editor(::Type)

Return the visual editor descriptor for values of type `T`, or `nothing` when
the type has no editor. A plugin opts in by adding a method for its type:

    SourcebooksVisualEditorInterface.visual_editor(::Type{MyType}) = ScalarEditor()

The return value is a `VisualEditorKind` such as `ScalarEditor()`, or a
`VisualEditor` when the editor carries options.
"""
visual_editor(::Type) = nothing

"""
    has_visual_editor(T)

Return `true` when `visual_editor(T)` returns a descriptor.
"""
has_visual_editor(::Type{T}) where {T} = visual_editor(T) !== nothing

end
