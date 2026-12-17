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
  completionKeymap,
  merge,
  moveLineDown,
  moveLineUp,
  placeholder,
  rectangularSelection,
  StateEffect,
  StateField,
  Transaction,
  ViewPlugin,
  setDiagnostics,
  syntaxHighlighting,
  tags,
} from "../imports/CodemirrorPlutoSetup.js";
import { createDiagnosticsScheduler, normalizeDiagnostics } from "../common/Diagnostics.js";
import { juliaCompletionSource } from "../common/JuliaCompletion.js";
import { nameAtCursor } from "../common/JuliaNames.js";
import { leavesCell } from "../common/CellNavigation.js";
import { isDarkTheme, subscribeTheme } from "../theme.js";

const html = htm.bind(h);

// Undo and redo live in the CodeMirror state, not in the DOM. Keep one state
// per cell while its editor is unmounted, so a sheet switch or a fold does not
// drop the history.
/** @type {Map<string, { code: string, state: EditorState }>} */
const savedEditorStates = new Map();

const setCellDiagnostics = StateEffect.define();
const cellDiagnosticsField = StateField.define({
  create: () => [],
  update(value, transaction) {
    for (const effect of transaction.effects) {
      if (effect.is(setCellDiagnostics)) return effect.value;
    }
    return value;
  },
});

function applyCellDiagnostics(view, diagnostics) {
  const items = normalizeDiagnostics(diagnostics, view.state.doc.length);
  const spec = setDiagnostics(view.state, items);
  const lintEffects = Array.isArray(spec.effects)
    ? spec.effects
    : spec.effects
      ? [spec.effects]
      : [];
  view.dispatch({
    effects: [...lintEffects, setCellDiagnostics.of(items)],
  });
  return items;
}

function clearCellDiagnostics(view) {
  applyCellDiagnostics(view, []);
}

class DiagnosticGutterMarkers {
  constructor(view) {
    this.view = view;
    this.schedule();
  }

  update(update) {
    const diagnosticsChanged = update.transactions.some((transaction) =>
      transaction.effects.some((effect) => effect.is(setCellDiagnostics)));
    if (update.docChanged || update.viewportChanged || update.geometryChanged || diagnosticsChanged) {
      this.schedule();
    }
  }

  schedule() {
    this.view.requestMeasure({
      read: () => null,
      write: () => this.sync(),
    });
  }

  sync() {
    const doc = this.view.state.doc;
    const diagnostics = this.view.state.field(cellDiagnosticsField);
    const byLine = new Map();
    for (const diagnostic of diagnostics) {
      const lineNumber = doc.lineAt(Math.min(diagnostic.from, doc.length)).number;
      const previous = byLine.get(lineNumber);
      if (!previous || (previous.severity !== "error" && diagnostic.severity === "error")) {
        byLine.set(lineNumber, diagnostic);
      }
    }

    const elements = this.view.dom.querySelectorAll(".cm-lineNumbers .cm-gutterElement");
    for (const element of elements) {
      const lineNumber = Number.parseInt(element.textContent ?? "", 10);
      const diagnostic = byLine.get(lineNumber);
      element.classList.toggle("sb-has-diagnostic", Boolean(diagnostic));
      element.classList.toggle("sb-diagnostic-error", diagnostic?.severity === "error");
      element.classList.toggle("sb-diagnostic-warning", diagnostic?.severity === "warning");
      if (diagnostic) {
        element.title = diagnostic.message;
      } else {
        element.removeAttribute("title");
      }
    }
  }

  destroy() {
    const elements = this.view.dom.querySelectorAll(".cm-lineNumbers .cm-gutterElement");
    for (const element of elements) {
      element.classList.remove("sb-has-diagnostic", "sb-diagnostic-error", "sb-diagnostic-warning");
      element.removeAttribute("title");
    }
  }
}

const diagnosticGutterPlugin = ViewPlugin.fromClass(DiagnosticGutterMarkers);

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
 *   group?: string,
 *   localCode: string,
 *   readOnly?: boolean,
 *   focusAfterCreation?: boolean,
 *   placeholderText?: string,
 *   onChange: (code: string) => void,
 *   onSubmit: () => void,
 *   onRunAndAdd: () => void,
 *   onDelete: () => void,
 *   onComplete: (payload: { code: string, pos: number }) => Promise<any>,
 *   onCompleteSymbols: () => Promise<any>,
 *   onDiagnose?: (payload: { code: string }) => Promise<any>,
 *   onFormat?: () => void,
 *   formatEdit?: { code: string, token: number } | null,
 *   onFocusNeighbor: (delta: number, atEnd?: boolean) => void,
 *   onMoveCell: (delta: number) => void,
 *   onFold: (folded: boolean) => void,
 *   onCursorQuery: (query: string | null) => void,
 *   onDocsKey: (query: string) => void,
 *   onFocus?: () => void,
 * }} props
 */
export function CellInput({
  cellId,
  group = "",
  localCode,
  readOnly = false,
  focusAfterCreation = false,
  placeholderText = "Enter Julia code…",
  onFocus = () => {},
  onChange,
  onSubmit,
  onRunAndAdd,
  onDelete,
  onComplete,
  onCompleteSymbols,
  onDiagnose = async () => ({ diagnostics: [] }),
  onFormat = () => {},
  formatEdit = null,
  onFocusNeighbor,
  onMoveCell,
  onFold,
  onCursorQuery = () => {},
  onDocsKey = () => {},
}) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewRef = useRef(/** @type {EditorView | null} */ (null));
  const themeCompartmentRef = useRef(new Compartment());
  const readOnlyCompartmentRef = useRef(new Compartment());
  const syncingRef = useRef(false);
  const diagnosticsSchedulerRef = useRef(null);
  const appliedFormatTokenRef = useRef(0);

  const callbacksRef = useRef({
    onChange,
    onSubmit,
    onRunAndAdd,
    onDelete,
    onComplete,
    onCompleteSymbols,
    onDiagnose,
    onFormat,
    onFocusNeighbor,
    onMoveCell,
    onFold,
    onCursorQuery,
    onDocsKey,
  });
  callbacksRef.current = {
    onChange,
    onSubmit,
    onRunAndAdd,
    onDelete,
    onComplete,
    onCompleteSymbols,
    onDiagnose,
    onFormat,
    onFocusNeighbor,
    onMoveCell,
    onFold,
    onCursorQuery,
    onDocsKey,
  };

  useLayoutEffect(() => {
    const host = hostRef.current;
    if (!host) return;

    const themeCompartment = themeCompartmentRef.current;
    const readOnlyCompartment = readOnlyCompartmentRef.current;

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
      // An open completion owns Tab. Without one, Tab keeps its indent role.
      if (autocomplete.acceptCompletion(cm)) return true;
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

    const keyMapLeaveCell = (/** @type {EditorView} */ cm, direction) => {
      if (cm.state.readOnly) return false;
      // An open completion owns the arrow keys, so the list can scroll.
      if (autocomplete.completionStatus(cm.state)?.open) return false;
      const selection = cm.state.selection.main;
      if (!leavesCell(selection, cm.state.doc, direction)) return false;
      callbacksRef.current.onFocusNeighbor(direction, direction < 0);
      return true;
    };

    const queryAtCursor = (/** @type {EditorView} */ cm) => {
      const head = cm.state.selection.main.head;
      return nameAtCursor(cm.state.doc.toString(), head);
    };

    const keyMapDocs = (/** @type {EditorView} */ cm) => {
      const query = queryAtCursor(cm);
      if (!query) return false;
      callbacksRef.current.onDocsKey(query);
      return true;
    };

    const keyMapFormat = (/** @type {EditorView} */ cm) => {
      if (cm.state.readOnly) return false;
      callbacksRef.current.onFormat();
      return true;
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
      { key: "Ctrl-Space", run: autocomplete.startCompletion },
      { key: "Mod-k", run: keyMapDocs },
      { key: "Alt-Shift-f", run: keyMapFormat },
      { key: "Tab", run: keyMapTab, shift: indentLess },
      { key: "Delete", run: (cm) => keyMapDeleteEmpty(cm, +1) },
      { key: "Backspace", run: (cm) => keyMapDeleteEmpty(cm, -1) },
      { key: "ArrowUp", run: (cm) => keyMapLeaveCell(cm, -1) },
      { key: "ArrowDown", run: (cm) => keyMapLeaveCell(cm, +1) },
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
      themeCompartment.of(EditorView.theme({}, { dark: isDarkTheme() })),
      readOnlyCompartment.of(EditorState.readOnly.of(readOnly)),
      Prec.highest(keymap.of(sourcebooksKeymap)),
      syntaxHighlighting(plutoJuliaHighlight),
      julia(),
      lineNumbers(),
      cellDiagnosticsField,
      diagnosticGutterPlugin,
      highlightSpecialChars(),
      history(),
      drawSelection(),
      EditorState.allowMultipleSelections.of(true),
      indentOnInput(),
      EditorState.tabSize.of(4),
      indentUnit.of("    "),
      closeBrackets(),
      bracketMatching(),
      autocomplete.autocompletion({
        override: [juliaCompletionSource(
          (payload) => callbacksRef.current.onComplete(payload),
          () => callbacksRef.current.onCompleteSymbols(),
        )],
        defaultKeymap: false,
        maxRenderedOptions: 256,
      }),
      highlightSelectionMatches({ minSelectionLength: 2, wholeWords: true }),
      rectangularSelection({
        eventFilter: (e) => e.altKey && e.shiftKey && e.button === 0,
      }),
      placeholder(placeholderText),
      keymap.of([...completionKeymap, ...closeBracketsKeymap, ...defaultKeymap, ...historyKeymap, ...foldKeymap]),
      EditorView.updateListener.of((update) => {
        if (update.docChanged) {
          if (!syncingRef.current) {
            callbacksRef.current.onChange(update.state.doc.toString());
          }
          clearCellDiagnostics(update.view);
          diagnosticsSchedulerRef.current?.schedule(update.state.doc.toString());
        }
        if (update.selectionSet || update.docChanged) {
          // The docs pane follows the cursor. The parent debounces the lookups.
          callbacksRef.current.onCursorQuery(queryAtCursor(update.view));
        }
      }),
    ];

    // Restore only when the code still matches. History against a different
    // document would undo to the wrong text. The group is part of the key so the
    // same sheet in two groups keeps separate editor state.
    const editorKey = `${group}:${cellId}`;
    const cached = savedEditorStates.get(editorKey);
    savedEditorStates.delete(editorKey);
    const restored = cached && cached.code === localCode ? cached.state : null;
    const state = restored ?? EditorState.create({ doc: localCode, extensions });

    const view = new EditorView({ state, parent: host });
    viewRef.current = view;
    if (restored) {
      view.dispatch({ effects: StateEffect.reconfigure.of(extensions) });
    }

    const diagnosticsScheduler = createDiagnosticsScheduler({
      request: (payload) => callbacksRef.current.onDiagnose(payload),
      onDiagnostics: (diagnostics) => {
        const activeView = viewRef.current;
        if (activeView) applyCellDiagnostics(activeView, diagnostics);
      },
    });
    diagnosticsSchedulerRef.current = diagnosticsScheduler;

    const unsubscribeTheme = subscribeTheme(() => {
      view.dispatch({
        effects: themeCompartment.reconfigure(
          EditorView.theme({}, { dark: isDarkTheme() }),
        ),
      });
    });

    return () => {
      diagnosticsScheduler.cancel();
      diagnosticsSchedulerRef.current = null;
      unsubscribeTheme();
      savedEditorStates.set(editorKey, {
        code: view.state.doc.toString(),
        state: view.state,
      });
      view.destroy();
      viewRef.current = null;
    };
  }, [cellId, group]);

  // A new cell can mount before the add reply sets focusAfterCreation, so watch
  // the prop instead of reading it once at mount.
  useEffect(() => {
    if (!focusAfterCreation) return;
    const view = viewRef.current;
    if (!view) return;
    const frame = requestAnimationFrame(() => {
      if (!viewRef.current) return;
      viewRef.current.focus();
      const end = viewRef.current.state.doc.length;
      viewRef.current.dispatch({
        selection: EditorSelection.cursor(end),
        scrollIntoView: true,
      });
    });
    return () => cancelAnimationFrame(frame);
  }, [focusAfterCreation, cellId, group]);

  useEffect(() => {
    const view = viewRef.current;
    if (!view) return;
    view.dispatch({
      effects: readOnlyCompartmentRef.current.reconfigure(EditorState.readOnly.of(readOnly)),
    });
  }, [readOnly]);

  useLayoutEffect(() => {
    const view = viewRef.current;
    if (!view) return;
    const pendingFormat = formatEdit && formatEdit.token !== appliedFormatTokenRef.current
      ? formatEdit
      : null;
    const targetCode = pendingFormat ? pendingFormat.code : localCode;
    const current = view.state.doc.toString();
    if (current !== targetCode) {
      const changes = merge.diff(current, targetCode, { scanLimit: 512 }).map((change) => ({
        from: change.fromA,
        to: change.toA,
        insert: targetCode.slice(change.fromB, change.toB),
      }));
      syncingRef.current = true;
      try {
        const spec = { changes };
        if (!pendingFormat) spec.annotations = Transaction.addToHistory.of(false);
        view.dispatch(spec);
      } finally {
        syncingRef.current = false;
      }
    }
    if (pendingFormat) appliedFormatTokenRef.current = pendingFormat.token;
  }, [localCode, formatEdit]);

  useEffect(() => {
    const onFocusCell = (/** @type {CustomEvent} */ event) => {
      if (event.detail?.cellId !== cellId) return;
      if (event.detail?.group !== undefined && event.detail.group !== group) return;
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
  }, [cellId, group]);

  return html`<div class="sb-cm-host" ref=${hostRef} onFocusIn=${() => onFocus()}></div>`;
}
