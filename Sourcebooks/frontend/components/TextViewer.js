import { h } from "preact";
import { useEffect, useRef } from "preact/hooks";
import htm from "htm";
import {
  Compartment,
  EditorState,
  EditorView,
  StreamLanguage,
  css,
  defaultHighlightStyle,
  drawSelection,
  HighlightStyle,
  html as htmlLanguage,
  javascript,
  julia,
  keymap,
  lineNumbers,
  markdown,
  python,
  searchKeymap,
  sql,
  syntaxHighlighting,
  tags,
  toml,
} from "../imports/CodemirrorPlutoSetup.js";
import { isDarkTheme, subscribeTheme } from "../theme.js";

const html = htm.bind(h);
const tomlLanguage = StreamLanguage.define(toml);

const fileViewerHighlight = HighlightStyle.define(
  [
    { tag: tags.comment, color: "var(--cm-color-comment)", fontStyle: "italic" },
    { tag: [tags.keyword, tags.controlKeyword], color: "var(--cm-color-keyword)" },
    { tag: [tags.string, tags.special(tags.string), tags.regexp], color: "var(--cm-color-string)" },
    { tag: [tags.number, tags.bool, tags.atom, tags.literal, tags.null], color: "var(--cm-color-literal)" },
    { tag: [tags.propertyName, tags.attributeName], color: "var(--cm-color-symbol)" },
    {
      tag: [tags.definition(tags.variableName), tags.variableName, tags.name],
      color: "var(--cm-color-variable)",
    },
    { tag: [tags.typeName, tags.className, tags.namespace], color: "var(--cm-color-command)" },
    { tag: tags.tagName, color: "var(--cm-color-keyword)" },
    { tag: tags.macroName, color: "var(--cm-color-macro)" },
    { tag: tags.heading, color: "var(--cm-color-keyword)", fontWeight: "700" },
    { tag: tags.strong, fontWeight: "700" },
    { tag: tags.emphasis, fontStyle: "italic" },
    { tag: [tags.link, tags.url], color: "var(--cm-color-command)", textDecoration: "underline" },
    { tag: tags.meta, color: "var(--cm-color-comment)" },
    { tag: tags.invalid, color: "var(--error)" },
    { tag: tags.self, color: "var(--cm-color-keyword)" },
  ],
  { all: { color: "var(--cm-color-editor-text)" } },
);

function languageForPath(path) {
  const extension = (path.split(".").pop() || "").toLowerCase();
  if (extension === "jl") return julia();
  if (extension === "toml") return tomlLanguage;
  if (extension === "md" || extension === "markdown") return markdown();
  if (extension === "py") return python();
  if (extension === "sql") return sql();
  if (extension === "js" || extension === "mjs" || extension === "cjs" || extension === "json" || extension === "ts") {
    return javascript();
  }
  if (extension === "css") return css();
  if (extension === "html" || extension === "htm") return htmlLanguage();
  return [];
}

/**
 * Read-only CodeMirror view for one project text file.
 *
 * @param {{
 *   path: string,
 *   viewKey: string,
 *   viewStates: Map,
 *   entry: { data?: any, error?: string, loading?: boolean, pending?: any } | undefined,
 *   onReload: () => void,
 *   onAcceptChanged: () => void,
 *   onClose: () => void,
 * }} props
 */
export function TextViewer({ path, viewKey, viewStates, entry, onReload, onAcceptChanged, onClose }) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const data = entry?.data;
  const hasData = Boolean(data);
  const binary = Boolean(data?.binary);
  const showEditor = hasData && !binary;
  const text = typeof data?.text === "string" ? data.text : "";

  useEffect(() => {
    const host = hostRef.current;
    if (!host || !showEditor) return;
    const themeCompartment = new Compartment();
    const previous = viewStates.get(viewKey);
    const saved = previous?.text === text ? previous : null;
    const viewState = { text, selection: saved?.selection, scroll: saved?.scroll };
    const extensions = [
      lineNumbers(),
      EditorView.editable.of(false),
      EditorView.contentAttributes.of({ tabindex: "0", "aria-label": path }),
      EditorState.readOnly.of(true),
      drawSelection(),
      EditorView.lineWrapping,
      syntaxHighlighting(fileViewerHighlight),
      syntaxHighlighting(defaultHighlightStyle, { fallback: true }),
      keymap.of(searchKeymap),
      themeCompartment.of(EditorView.theme({}, { dark: isDarkTheme() })),
      languageForPath(path),
      EditorView.updateListener.of((update) => {
        if (update.selectionSet) viewState.selection = update.state.selection;
      }),
    ];
    const view = new EditorView({
      state: EditorState.create({ doc: text, selection: viewState.selection, extensions }),
      parent: host,
      scrollTo: viewState.scroll,
    });
    viewStates.set(viewKey, viewState);
    const onScroll = () => { viewState.scroll = view.scrollSnapshot(); };
    view.scrollDOM.addEventListener("scroll", onScroll);
    const unsubscribe = subscribeTheme(() => {
      view.dispatch({
        effects: themeCompartment.reconfigure(EditorView.theme({}, { dark: isDarkTheme() })),
      });
    });
    return () => {
      unsubscribe();
      view.scrollDOM.removeEventListener("scroll", onScroll);
      view.destroy();
    };
  }, [path, viewKey, viewStates, showEditor, text]);

  return html`
    <div class="sb-text-view">
      <div class="sb-text-toolbar">
        <span class="sb-text-path" title=${path}>${path}</span>
        <span class="sb-text-readonly">Read only</span>
        <button
          type="button"
          class="secondary sb-text-reload"
          disabled=${entry?.loading}
          onClick=${() => onReload()}
        >${entry?.loading ? "Reloading…" : "Reload"}</button>
        <button
          type="button"
          class="secondary sb-text-close"
          onClick=${() => onClose()}
        >Close</button>
      </div>

      ${entry?.error
        ? html`
            <div class="sb-text-notice error">
              <strong>Could not read this file.</strong>
              <p>${entry.error}</p>
            </div>
          `
        : null}

      ${entry?.pending
        ? html`
            <div class="sb-text-notice notice">
              <strong>This file changed on disk.</strong>
              <p>The open copy is unchanged.</p>
              <button type="button" disabled=${entry.loading} onClick=${() => onAcceptChanged()}>Load changed version</button>
            </div>
          `
        : null}

      ${binary
        ? html`
            <div class="sb-text-notice">
              <strong>Binary file.</strong>
              <p>This file has no text preview.</p>
            </div>
          `
        : null}

      ${data?.truncated
        ? html`
            <div class="sb-text-notice notice">
              <strong>Large file.</strong>
              <p>Only the first 1 MiB is shown.</p>
            </div>
          `
        : null}

      ${data?.invalid_utf8
        ? html`
            <div class="sb-text-notice notice">
              <strong>Not clean UTF-8.</strong>
              <p>Invalid bytes are shown as replacement characters.</p>
            </div>
          `
        : null}

      ${!hasData && !entry?.error
        ? html`<p class="muted sb-text-loading">Loading file…</p>`
        : null}

      <div
        class="sb-text-editor ${showEditor ? "" : "hidden"}"
        ref=${hostRef}
      ></div>
    </div>
  `;
}
