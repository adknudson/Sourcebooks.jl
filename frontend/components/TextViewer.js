import { h } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import {
  Compartment,
  EditorState,
  EditorView,
  StreamLanguage,
  css,
  drawSelection,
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
} from "../imports/CodemirrorSetup.js";
import { MarkdownPreview } from "./MarkdownPreview.js";
import { buildThemeHighlightStyle } from "../theme-highlight.js";
import { languageIdForPath } from "../theme-scopes.js";
import { getActiveTheme, isDarkTheme, subscribeTheme } from "../theme.js";

const html = htm.bind(h);
const tomlLanguage = StreamLanguage.define(toml);

function languageForPath(path) {
  const language = languageIdForPath(path);
  if (language === "julia") return julia();
  if (language === "toml") return tomlLanguage;
  if (language === "markdown") return markdown();
  if (language === "python") return python();
  if (language === "sql") return sql();
  if (language === "javascript" || language === "json") return javascript();
  if (language === "css") return css();
  if (language === "html") return htmlLanguage();
  return [];
}

/**
 * Read-only CodeMirror view for one project text file.
 *
 * @param {{
 *   path: string,
 *   sessionId: string,
 *   viewKey: string,
 *   viewStates: Map,
 *   entry: { data?: any, error?: string, loading?: boolean, pending?: any } | undefined,
 *   onReload: () => void,
 *   onAcceptChanged: () => void,
 *   onClose: () => void,
 *   onRenderMarkdown: (text: string) => Promise<string>,
 *   onOpenProjectFile?: (path: string) => void,
 * }} props
 */
export function TextViewer({
  path,
  sessionId,
  viewKey,
  viewStates,
  entry,
  onReload,
  onAcceptChanged,
  onClose,
  onRenderMarkdown,
  onOpenProjectFile,
}) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const data = entry?.data;
  const hasData = Boolean(data);
  const binary = Boolean(data?.binary);
  const showEditor = hasData && !binary;
  const text = typeof data?.text === "string" ? data.text : "";
  const isMarkdown = languageIdForPath(path) === "markdown";
  const [mode, setMode] = useState(/** @type {"source" | "preview" | "split"} */ ("source"));
  const showPreview = showEditor && isMarkdown && mode !== "source";
  const showSource = showEditor && (!isMarkdown || mode !== "preview");
  const previewRequestRef = useRef(0);
  const [preview, setPreview] = useState(
    /** @type {{ text: string | null, html: string, loading: boolean, error: string }} */ ({
      text: null,
      html: "",
      loading: false,
      error: "",
    }),
  );
  const previewRef = useRef(preview);
  previewRef.current = preview;

  useEffect(() => {
    if (!showPreview) return;
    const previous = previewRef.current;
    if (previous.text === text && !previous.loading && !previous.error) return;
    const ticket = ++previewRequestRef.current;
    setPreview({ text, html: "", loading: true, error: "" });
    Promise.resolve()
      .then(() => onRenderMarkdown?.(text))
      .then((body) => {
        if (previewRequestRef.current !== ticket) return;
        setPreview({
          text,
          html: typeof body === "string" ? body : "",
          loading: false,
          error: "",
        });
      })
      .catch((error) => {
        if (previewRequestRef.current !== ticket) return;
        setPreview({
          text,
          html: "",
          loading: false,
          error: error?.message || "Could not render the Markdown preview.",
        });
      });
    return () => {
      if (previewRequestRef.current === ticket) previewRequestRef.current += 1;
    };
  }, [showPreview, text, onRenderMarkdown]);

  useEffect(() => {
    const host = hostRef.current;
    if (!host || !showSource) return;
    const themeCompartment = new Compartment();
    const languageId = languageIdForPath(path);
    const themeExtensions = () => {
      const { theme, fallback } = getActiveTheme();
      return [
        EditorView.theme({}, { dark: isDarkTheme() }),
        syntaxHighlighting(buildThemeHighlightStyle(languageId, theme, fallback)),
      ];
    };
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
      keymap.of(searchKeymap),
      themeCompartment.of(themeExtensions()),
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
        effects: themeCompartment.reconfigure(themeExtensions()),
      });
    });
    return () => {
      unsubscribe();
      view.scrollDOM.removeEventListener("scroll", onScroll);
      view.destroy();
    };
  }, [path, viewKey, viewStates, showSource, text]);

  const modeOptions = [
    ["source", "Source"],
    ["preview", "Preview"],
    ["split", "Split"],
  ];

  return html`
    <div class="sb-text-view">
      <div class="sb-text-toolbar">
        <span class="sb-text-path" title=${path}>${path}</span>
        ${showEditor && isMarkdown
          ? html`
              <div class="sb-text-modes" role="group" aria-label="Markdown view">
                ${modeOptions.map(([value, label]) => html`
                  <button
                    type="button"
                    key=${value}
                    class="sb-text-mode ${mode === value ? "active" : ""}"
                    aria-pressed=${mode === value}
                    onClick=${() => setMode(value)}
                  >${label}</button>
                `)}
              </div>
            `
          : null}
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

      ${showEditor
        ? html`
            <div class="sb-text-body ${showPreview && showSource ? "split" : ""}">
              ${showSource
                ? html`<div class="sb-text-editor" ref=${hostRef}></div>`
                : null}
              ${showPreview
                ? html`
                    <${MarkdownPreview}
                      html=${preview.html}
                      path=${path}
                      sessionId=${sessionId}
                      loading=${preview.loading}
                      error=${preview.error}
                      onOpenProjectFile=${onOpenProjectFile}
                    />
                  `
                : null}
            </div>
          `
        : null}
    </div>
  `;
}
