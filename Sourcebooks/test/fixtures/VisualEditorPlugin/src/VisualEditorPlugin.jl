module VisualEditorPlugin

import SourcebooksVisualEditorInterface: visual_editor, ScalarEditor, CustomEditor

struct Widget
    value::Int
end

visual_editor(::Type{Widget}) = ScalarEditor()

struct Mystery end

visual_editor(::Type{Mystery}) = CustomEditor(:missing_widget)

end
