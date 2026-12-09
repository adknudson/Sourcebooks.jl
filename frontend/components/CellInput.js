import { h } from "preact";
import { useEffect, useLayoutEffect, useRef } from "preact/hooks";
import htm from "htm";
import {
  Compartment,
  EditorSelection,
  EditorState,
  EditorView,
  HighlightStyle,
  Prec,
  autocomplete,
  bracketMatching,
  closeBrackets,
  closeBracketsKeymap,
  defaultKeymap,
  drawSelection,
  foldKeymap,
  highlightSelectionMatches,
  highlightSpecialChars,
  history,
  historyKeymap,
  indentLess,
  indentMore,
  indentOnInput,
  indentUnit,
  julia,
  keymap,
  lineNumbers,
  moveLineDown,
  moveLineUp,
  placeholder,
  rectangularSelection,
  StateEffect,
  syntaxHighlighting,
  tags,
} from "../imports/CodemirrorPlutoSetup.js";

const html = htm.bind(h);

// Undo and redo live in the CodeMirror state, not in the DOM. Keep one state
// per cell while its editor is unmounted, so a sheet switch or a fold does not
// drop the history.
/** @type {Map<string, { code: string, state: EditorState }>} */
const savedEditorStates = new Map();

// Match Pluto.jl's Julia syntax highlighting tag mapping.
const plutoJuliaHighlight = HighlightStyle.define(
  [
    { tag: tags.comment, color: "var(--cm-color-comment)", fontStyle: "italic" },
    {
      tag: tags.definition(tags.typeName),
      color: "var(--cm-color-variable)",
      fontWeight: "700",
      textShadow: "1px 1px var(--cm-color-typedef-shadow)",
    },
    { tag: tags.variableName, color: "var(--cm-color-variable)", fontWeight: "700" },
    { tag: tags.name, color: "var(--cm-color-variable)", fontWeight: "700" },
    { tag: tags.propertyName, color: "var(--cm-color-symbol)", fontWeight: "700" },
    { tag: tags.macroName, color: "var(--cm-color-macro)", fontWeight: "700" },
    { tag: tags.typeName, filter: "var(--cm-filter-type)", fontWeight: "400" },
    { tag: tags.atom, color: "var(--cm-color-symbol)" },
    { tag: tags.string, color: "var(--cm-color-string)" },
    { tag: tags.special(tags.string), color: "var(--cm-color-command)" },
    { tag: tags.character, color: "var(--cm-color-literal)" },
    { tag: tags.literal, color: "var(--cm-color-literal)" },
    { tag: tags.keyword, color: "var(--cm-color-keyword)" },
    { tag: tags.definitionOperator, color: "var(--cm-color-definition)" },
    { tag: tags.logicOperator, color: "var(--cm-color-keyword)" },
    { tag: [tags.controlKeyword, tags.controlOperator], color: "var(--cm-color-control-operator)" },
    { tag: tags.bracket, color: "var(--cm-color-bracket)" },
    { tag: tags.self, color: "var(--cm-color-keyword)" },
    { tag: tags.null, color: "var(--cm-color-literal)" },
  ],
  { all: { color: "var(--cm-color-editor-text)" } },
);

/**
 * CodeMirror 6 Julia editor for one cell, styled and bound to match Pluto.jl.
 *
 * @param {{
 *   cellId: string,
 *   localCode: string,
 *   remoteCode: string,
 *   readOnly?: boolean,
 *   focusAfterCreation?: boolean,
 *   placeholderText?: string,
 *   onChange: (code: string) => void,
 *   onSubmit: () => void,
 *   onRunAndAdd: () => void,
 *   onDelete: () => void,
 *   onFocusNeighbor: (delta: number, atEnd?: boolean) => void,
 *   onMoveCell: (delta: number) => void,
 *   onFold: (folded: boolean) => void,
 * }} props
 */
export function CellInput({
  cellId,
  localCode,
  remoteCode,
  readOnly = false,
  focusAfterCreation = false,
  placeholderText = "Enter Julia code…",
  onChange,
  onSubmit,
  onRunAndAdd,
  onDelete,
  onFocusNeighbor,
  onMoveCell,
  onFold,
}) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewRef = useRef(/** @type {EditorView | null} */ (null));
  const themeCompartmentRef = useRef(new Compartment());
  const readOnlyCompartmentRef = useRef(new Compartment());
  const prevRemoteRef = useRef(remoteCode);
  const syncingRef = useRef(false);

  const callbacksRef = useRef({
    onChange,
    onSubmit,
    onRunAndAdd,
    onDelete,
    onFocusNeighbor,
    onMoveCell,
    onFold,
  });
  callbacksRef.current = {
    onChange,
    onSubmit,
    onRunAndAdd,
    onDelete,
    onFocusNeighbor,
    onMoveCell,
    onFold,
  };

  useLayoutEffect(() => {
    const host = hostRef.current;
    if (!host) return;

    const themeCompartment = themeCompartmentRef.current;
    const readOnlyCompartment = readOnlyCompartmentRef.current;
    const media = window.matchMedia("(prefers-color-scheme: dark)");

    const keyMapSubmit = (/** @type {EditorView} */ cm) => {
      autocomplete.closeCompletion(cm);
      callbacksRef.current.onSubmit();
      return true;
    };

    const keyMapRunAndAdd = (/** @type {EditorView} */ cm) => {
      autocomplete.closeCompletion(cm);
      callbacksRef.current.onRunAndAdd();
      return true;
    };

    const keyMapTab = (/** @type {EditorView} */ cm) => {
      if (cm.state.readOnly) return false;
      const hasSelection = cm.state.selection.ranges.some((range) => !range.empty);
      if (hasSelection) {
        return indentMore(cm);
      }
      const unit = cm.state.facet(indentUnit);
      cm.dispatch(
        cm.state.changeByRange((range) => ({
          range: EditorSelection.cursor(range.from + unit.length),
          changes: { from: range.from, to: range.to, insert: unit },
        })),
      );
      return true;
    };

    const keyMapDeleteEmpty = (/** @type {EditorView} */ cm, direction) => {
      if (cm.state.readOnly) return false;
      if (cm.state.doc.length === 0) {
        callbacksRef.current.onFocusNeighbor(direction, direction < 0);
        callbacksRef.current.onDelete();
        return true;
      }
      return false;
    };

    const keyMapMoveLineOrCell = (/** @type {EditorView} */ cm, direction) => {
      if (cm.state.readOnly) return false;
      const sel = cm.state.selection.main;
      const allSelected = sel.anchor === 0 && sel.head === cm.state.doc.length;
      if (allSelected || cm.state.doc.lines === 1) {
        callbacksRef.current.onMoveCell(direction);
        return true;
      }
      return direction === 1 ? moveLineDown(cm) : moveLineUp(cm);
    };

    const sourcebooksKeymap = [
      { key: "Shift-Enter", run: keyMapSubmit },
      { key: "Mod-Enter", run: keyMapRunAndAdd },
      { key: "Ctrl-Enter", run: keyMapRunAndAdd },
      { key: "Tab", run: keyMapTab, shift: indentLess },
      { key: "Delete", run: (cm) => keyMapDeleteEmpty(cm, +1) },
      { key: "Backspace", run: (cm) => keyMapDeleteEmpty(cm, -1) },
      { key: "Alt-ArrowUp", run: (cm) => keyMapMoveLineOrCell(cm, -1) },
      { key: "Alt-ArrowDown", run: (cm) => keyMapMoveLineOrCell(cm, +1) },
      {
        key: "Ctrl-Shift-[",
        mac: "Cmd-Alt-[",
        run: () => {
          callbacksRef.current.onFold(true);
          return true;
        },
      },
      {
        key: "Ctrl-Shift-]",
        mac: "Cmd-Alt-]",
        run: () => {
          callbacksRef.current.onFold(false);
          return true;
        },
      },
    ];

    const extensions = [
      themeCompartment.of(EditorView.theme({}, { dark: media.matches })),
      readOnlyCompartment.of(EditorState.readOnly.of(readOnly)),
      Prec.highest(keymap.of(sourcebooksKeymap)),
      syntaxHighlighting(plutoJuliaHighlight),
      julia(),
      lineNumbers(),
      highlightSpecialChars(),
      history(),
      drawSelection(),
      EditorState.allowMultipleSelections.of(true),
      indentOnInput(),
      EditorState.tabSize.of(4),
      indentUnit.of("    "),
      closeBrackets(),
      bracketMatching(),
      highlightSelectionMatches({ minSelectionLength: 2, wholeWords: true }),
      rectangularSelection({
        eventFilter: (e) => e.altKey && e.shiftKey && e.button === 0,
      }),
      placeholder(placeholderText),
      keymap.of([...closeBracketsKeymap, ...defaultKeymap, ...historyKeymap, ...foldKeymap]),
      EditorView.updateListener.of((update) => {
        if (update.docChanged && !syncingRef.current) {
          callbacksRef.current.onChange(update.state.doc.toString());
        }
      }),
    ];

    // Restore only when the code still matches. History against a different
    // document would undo to the wrong text.
    const cached = savedEditorStates.get(cellId);
    savedEditorStates.delete(cellId);
    const restored = cached && cached.code === localCode ? cached.state : null;
    const state = restored ?? EditorState.create({ doc: localCode, extensions });

    const view = new EditorView({ state, parent: host });
    viewRef.current = view;
    if (restored) {
      view.dispatch({ effects: StateEffect.reconfigure.of(extensions) });
    }

    if (focusAfterCreation) {
      requestAnimationFrame(() => {
        if (!viewRef.current) return;
        viewRef.current.focus();
        const end = viewRef.current.state.doc.length;
        viewRef.current.dispatch({
          selection: EditorSelection.cursor(end),
          scrollIntoView: true,
        });
      });
    }

    const onSchemeChange = (/** @type {MediaQueryListEvent} */ event) => {
      view.dispatch({
        effects: themeCompartment.reconfigure(EditorView.theme({}, { dark: event.matches })),
      });
    };
    media.addEventListener("change", onSchemeChange);

    return () => {
      media.removeEventListener("change", onSchemeChange);
      savedEditorStates.set(cellId, {
        code: view.state.doc.toString(),
        state: view.state,
      });
      view.destroy();
      viewRef.current = null;
    };
  }, [cellId]);

  useEffect(() => {
    const view = viewRef.current;
    if (!view) return;
    view.dispatch({
      effects: readOnlyCompartmentRef.current.reconfigure(EditorState.readOnly.of(readOnly)),
    });
  }, [readOnly]);

  useEffect(() => {
    const view = viewRef.current;
    if (!view) return;
    const current = view.state.doc.toString();
    const remoteChanged = remoteCode !== prevRemoteRef.current;
    const targetCode = localCode;

    if (remoteChanged && current === prevRemoteRef.current && current !== remoteCode) {
      syncingRef.current = true;
      try {
        view.dispatch({
          changes: { from: 0, to: current.length, insert: remoteCode },
        });
      } finally {
        syncingRef.current = false;
      }
    } else if (!remoteChanged && current !== targetCode) {
      syncingRef.current = true;
      try {
        view.dispatch({
          changes: { from: 0, to: current.length, insert: targetCode },
        });
      } finally {
        syncingRef.current = false;
      }
    }
    prevRemoteRef.current = remoteCode;
  }, [localCode, remoteCode]);

  useEffect(() => {
    const onFocusCell = (/** @type {CustomEvent} */ event) => {
      if (event.detail?.cellId !== cellId) return;
      const view = viewRef.current;
      if (!view) return;
      const pos = event.detail.atEnd ? view.state.doc.length : 0;
      view.focus();
      view.dispatch({
        selection: EditorSelection.cursor(pos),
        scrollIntoView: true,
      });
    };
    window.addEventListener("sb-focus-cell", onFocusCell);
    return () => window.removeEventListener("sb-focus-cell", onFocusCell);
  }, [cellId]);

  return html`<div class="sb-cm-host" ref=${hostRef}></div>`;
}
