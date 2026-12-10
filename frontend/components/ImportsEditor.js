import { h } from "preact";
import { useEffect, useLayoutEffect, useRef } from "preact/hooks";
import htm from "htm";
import {
  Compartment,
  EditorState,
  EditorView,
  Transaction,
  autocomplete,
  completionKeymap,
  defaultKeymap,
  drawSelection,
  highlightSpecialChars,
  history,
  historyKeymap,
  julia,
  keymap,
  lineNumbers,
  placeholder,
} from "../imports/CodemirrorPlutoSetup.js";
import { isDarkTheme, subscribeTheme } from "../theme.js";

const html = htm.bind(h);

const IMPORT_STATEMENT = /(?:^|\s)(?:using|import)\s+[^;\n]*$/;

/**
 * Complete package names from the project environment and the registry. The
 * icon type tells the user whether the package is installed already.
 *
 * @param {() => Promise<{ installed: Array<{ name: string, version: string }>, available: string[] } | null>} loadPackages
 */
function packageCompletionSource(loadPackages) {
  return async (ctx) => {
    const line = ctx.state.doc.lineAt(ctx.pos);
    const before = line.text.slice(0, ctx.pos - line.from);
    if (!IMPORT_STATEMENT.test(before)) return null;
    const partial = /[A-Za-z0-9_]*$/.exec(before)[0];
    const data = await loadPackages();
    if (!data) return null;

    const options = [];
    for (const entry of data.installed || []) {
      options.push({
        label: entry.name,
        apply: entry.name,
        type: "package-installed",
        detail: entry.version ? `v${entry.version}` : "installed",
        boost: 2,
      });
    }
    const known = new Set(options.map((option) => option.label));
    for (const name of data.available || []) {
      known.add(name);
      options.push({
        label: name,
        apply: name,
        type: "package-available",
        detail: "will be installed",
      });
    }
    const matching = partial
      ? options.filter((option) => option.label.startsWith(partial))
      : options;
    if (partial && matching.length === 0 && !known.has(partial)) {
      matching.push({
        label: partial,
        apply: partial,
        type: "package-missing",
        detail: "not found",
        boost: -1,
      });
    }
    return {
      from: ctx.pos - partial.length,
      to: ctx.pos,
      options: matching,
      validFor: /^[A-Za-z0-9_]*$/,
    };
  };
}

/**
 * CodeMirror editor for the shared module imports.
 *
 * @param {{
 *   value: string,
 *   onChange: (text: string) => void,
 *   requestPackages: () => Promise<any>,
 * }} props
 */
export function ImportsEditor({ value, onChange, requestPackages }) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewRef = useRef(/** @type {EditorView | null} */ (null));
  const themeCompartmentRef = useRef(new Compartment());
  const syncingRef = useRef(false);
  const onChangeRef = useRef(onChange);
  const requestPackagesRef = useRef(requestPackages);
  onChangeRef.current = onChange;
  requestPackagesRef.current = requestPackages;

  useLayoutEffect(() => {
    const host = hostRef.current;
    if (!host) return;
    const themeCompartment = themeCompartmentRef.current;

    let packages = null;
    const loadPackages = () => {
      if (packages === null) {
        packages = Promise.resolve()
          .then(() => requestPackagesRef.current())
          .catch(() => null);
      }
      return packages;
    };

    const state = EditorState.create({
      doc: value,
      extensions: [
        themeCompartment.of(EditorView.theme({}, { dark: isDarkTheme() })),
        julia(),
        lineNumbers(),
        history(),
        drawSelection(),
        highlightSpecialChars(),
        placeholder("using TOML\nusing Dates"),
        autocomplete.autocompletion({
          override: [packageCompletionSource(loadPackages)],
          defaultKeymap: false,
          maxRenderedOptions: 200,
        }),
        keymap.of([...completionKeymap, ...defaultKeymap, ...historyKeymap]),
        EditorView.updateListener.of((update) => {
          if (update.docChanged && !syncingRef.current) {
            onChangeRef.current(update.state.doc.toString());
          }
        }),
      ],
    });

    const view = new EditorView({ state, parent: host });
    viewRef.current = view;
    const unsubscribeTheme = subscribeTheme(() => {
      view.dispatch({
        effects: themeCompartment.reconfigure(EditorView.theme({}, { dark: isDarkTheme() })),
      });
    });

    return () => {
      unsubscribeTheme();
      view.destroy();
      viewRef.current = null;
    };
  }, []);

  useEffect(() => {
    const view = viewRef.current;
    if (!view) return;
    const current = view.state.doc.toString();
    if (current === value) return;
    syncingRef.current = true;
    try {
      view.dispatch({
        changes: { from: 0, to: view.state.doc.length, insert: value },
        annotations: Transaction.addToHistory.of(false),
      });
    } finally {
      syncingRef.current = false;
    }
  }, [value]);

  return html`<div class="sb-cm-host sb-imports-editor" ref=${hostRef}></div>`;
}
