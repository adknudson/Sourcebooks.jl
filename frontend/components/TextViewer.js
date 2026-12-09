import { h } from "preact";
import { useEffect, useRef } from "preact/hooks";
import htm from "htm";
import {
  Compartment,
  EditorState,
  EditorView,
  css,
  defaultHighlightStyle,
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
  toml,
} from "../imports/CodemirrorPlutoSetup.js";
import { isDarkTheme, subscribeTheme } from "../theme.js";

const html = htm.bind(h);

function languageForPath(path) {
  const extension = (path.split(".").pop() || "").toLowerCase();
  if (extension === "jl") return julia;
  if (extension === "toml") return toml;
  if (extension === "md" || extension === "markdown") return markdown;
  if (extension === "py") return python;
  if (extension === "sql") return sql;
  if (extension === "js" || extension === "mjs" || extension === "cjs" || extension === "json" || extension === "ts") {
    return javascript;
  }
  if (extension === "css") return css;
  if (extension === "html" || extension === "htm") return htmlLanguage;
  return null;
}

/**
 * Read-only CodeMirror view for one project text file.
 *
 * @param {{
 *   path: string,
 *   entry: { status?: string, data?: any, error?: string, loading?: boolean,
 *     stale?: boolean, pending?: any } | undefined,
 *   onReload: () => void,
 *   onAcceptChanged: () => void,
 *   onClose: () => void,
 * }} props
 */
export function TextViewer({ path, entry, onReload, onAcceptChanged, onClose }) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewRef = useRef(/** @type {EditorView | null} */ (null));
  const data = entry?.data;
  const text = typeof data?.text === "string" ? data.text : "";

  useEffect(() => {
    const host = hostRef.current;
    if (!host || !data || data.binary) return;
    const language = languageForPath(path);
    const themeCompartment = new Compartment();
    const extensions = [
      lineNumbers(),
      EditorView.editable.of(false),
      EditorState.readOnly.of(true),
      EditorView.lineWrapping,
      syntaxHighlighting(defaultHighlightStyle, { fallback: true }),
      keymap.of(searchKeymap),
      themeCompartment.of(EditorView.theme({}, { dark: isDarkTheme() })),
    ];
    if (language) extensions.push(language());
    const view = new EditorView({
      state: EditorState.create({ doc: text, extensions }),
      parent: host,
    });
    viewRef.current = view;
    const unsubscribe = subscribeTheme(() => {
      view.dispatch({
        effects: themeCompartment.reconfigure(EditorView.theme({}, { dark: isDarkTheme() })),
      });
    });
    return () => {
      unsubscribe();
      view.destroy();
      viewRef.current = null;
    };
  }, [path, text, data?.binary]);

  const status = entry?.status;
  const binary = Boolean(data?.binary);
  const showEditor = Boolean(data) && !binary && status !== "error";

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

      ${status === "error"
        ? html`
            <div class="sb-text-notice error">
              <strong>Could not read this file.</strong>
              <p>${entry?.error || "Unknown error."}</p>
            </div>
          `
        : null}

      ${entry?.stale
        ? html`
            <div class="sb-text-notice notice">
              <strong>This file changed on disk.</strong>
              <p>The open copy is unchanged.</p>
              <button type="button" onClick=${() => onAcceptChanged()}>Load changed version</button>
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

      ${status === "loading" || (!entry && status !== "error")
        ? html`<p class="muted sb-text-loading">Loading file…</p>`
        : null}

      <div
        class="sb-text-editor ${showEditor ? "" : "hidden"}"
        ref=${hostRef}
      ></div>
    </div>
  `;
}
