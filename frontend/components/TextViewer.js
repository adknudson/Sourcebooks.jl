import { h } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import {
  Compartment,
  EditorState,
  EditorView,
  StreamLanguage,
  css,
  defaultKeymap,
  drawSelection,
  history,
  historyKeymap,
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
import {
  collectLineMap,
  createScrollFeedbackGuard,
  lineForPreviewOffset,
  offsetForSourceLine,
} from "../common/MarkdownScrollSync.js";
import { buildThemeHighlightStyle } from "../theme-highlight.js";
import { languageIdForPath } from "../theme-scopes.js";
import { getActiveTheme, isDarkTheme, subscribeTheme } from "../theme.js";

const html = htm.bind(h);
const tomlLanguage = StreamLanguage.define(toml);
const PREVIEW_DELAY_MS = 180;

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
 * CodeMirror view and Markdown preview for one project text file.
 *
 * @param {{
 *   path: string,
 *   sessionId: string,
 *   viewKey: string,
 *   viewStates: Map,
 *   entry: { data?: any, error?: string, loading?: boolean, pending?: any } | undefined,
 *   onReload: () => void,
 *   onAcceptChanged: () => void,
 *   onKeepOpenCopy: () => void,
 *   onClose: () => void,
 *   onRenderMarkdown: (text: string) => Promise<string>,
 *   onOpenProjectFile?: (path: string) => void,
 *   onSave: (path: string, text: string, options: any) => Promise<any>,
 *   onDirtyChange?: (path: string, dirty: boolean) => void,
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
  onKeepOpenCopy,
  onClose,
  onRenderMarkdown,
  onOpenProjectFile,
  onSave,
  onDirtyChange,
}) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewRef = useRef(/** @type {EditorView | null} */ (null));
  const suppressChangeRef = useRef(false);
  const data = entry?.data;
  const hasData = Boolean(data);
  const binary = Boolean(data?.binary);
  const savedText = typeof data?.text === "string" ? data.text : "";
  const savedTextRef = useRef(savedText);
  savedTextRef.current = savedText;
  const [draftOverride, setDraftOverride] = useState(() => {
    const previous = viewStates.get(viewKey);
    if (previous && previous.baseText === savedText &&
        typeof previous.draft === "string" && previous.draft !== savedText) {
      return previous.draft;
    }
    return null;
  });
  const draft = draftOverride ?? savedText;
  const draftRef = useRef(draft);
  draftRef.current = draft;
  const draftOverrideRef = useRef(draftOverride);
  draftOverrideRef.current = draftOverride;
  const lastSaveTextRef = useRef(/** @type {string | null} */ (null));
  const isMarkdown = languageIdForPath(path) === "markdown";
  const showEditor = hasData && !binary;
  const [protectedUnlocked, setProtectedUnlocked] = useState(
    () => viewStates.get(viewKey)?.protectedUnlocked === true,
  );
  const canEdit = showEditor && data?.writable !== false &&
    (!data?.protected || protectedUnlocked);
  const dirty = showEditor && draft !== savedText;
  const [mode, setMode] = useState(/** @type {"source" | "preview" | "split"} */ ("source"));
  const showPreview = showEditor && isMarkdown && mode !== "source";
  const showSource = showEditor && (!isMarkdown || mode !== "preview");
  const [syncEnabled, setSyncEnabled] = useState(true);
  const syncEnabledRef = useRef(syncEnabled);
  syncEnabledRef.current = syncEnabled;
  const splitActiveRef = useRef(false);
  splitActiveRef.current = showPreview && showSource;
  const previewScrollRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const lineMapRef = useRef(/** @type {ReturnType<typeof collectLineMap> | null} */ (null));
  const scrollGuardRef = useRef(createScrollFeedbackGuard());
  const lastSyncSourceRef = useRef(/** @type {"editor" | "preview" | null} */ (null));
  const editorScrollSyncRef = useRef(/** @type {(() => void) | null} */ (null));
  const previewScrollSyncRef = useRef(/** @type {(() => void) | null} */ (null));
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
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState("");
  const saveRef = useRef(/** @type {((options?: { overwrite?: boolean }) => Promise<void>) | null} */ (null));

  function currentLineMap() {
    if (lineMapRef.current) return lineMapRef.current;
    const container = previewScrollRef.current;
    if (!container) return null;
    const root = container.querySelector(".sb-markdown-content") || container;
    const map = collectLineMap(root, container);
    lineMapRef.current = map;
    return map;
  }

  function syncPreviewFromEditor() {
    if (!syncEnabledRef.current || !splitActiveRef.current) return;
    const view = viewRef.current;
    const container = previewScrollRef.current;
    if (!view || !container) return;
    const scrollTop = view.scrollDOM.scrollTop;
    const block = view.lineBlockAtHeight(scrollTop);
    const line = view.state.doc.lineAt(block.from).number;
    const blockHeight = block.height || 0;
    const fraction = blockHeight > 0
      ? Math.min(1, Math.max(0, (scrollTop - block.top) / blockHeight))
      : 0;
    const sourceLine = line + fraction;
    const map = currentLineMap();
    if (!map) return;
    const target = offsetForSourceLine(map, sourceLine);
    if (target === null) return;
    const maxScroll = Math.max(0, container.scrollHeight - container.clientHeight);
    const clamped = Math.max(0, Math.min(maxScroll, target));
    if (Math.abs(container.scrollTop - clamped) < 0.5) return;
    scrollGuardRef.current.suppress("preview");
    lastSyncSourceRef.current = "editor";
    container.scrollTop = clamped;
  }

  function syncEditorFromPreview() {
    if (!syncEnabledRef.current || !splitActiveRef.current) return;
    const view = viewRef.current;
    const container = previewScrollRef.current;
    if (!view || !container) return;
    const map = currentLineMap();
    if (!map) return;
    const sourceLine = lineForPreviewOffset(map, container.scrollTop);
    if (sourceLine === null) return;
    const doc = view.state.doc;
    const lineNumber = Math.max(1, Math.min(doc.lines, Math.floor(sourceLine)));
    const line = doc.line(lineNumber);
    const block = view.lineBlockAt(line.from);
    const fraction = Math.max(0, sourceLine - lineNumber);
    const maxScroll = Math.max(0, view.scrollDOM.scrollHeight - view.scrollDOM.clientHeight);
    const target = Math.max(0, Math.min(maxScroll, block.top + fraction * block.height));
    if (Math.abs(view.scrollDOM.scrollTop - target) < 0.5) return;
    scrollGuardRef.current.suppress("editor");
    lastSyncSourceRef.current = "preview";
    view.scrollDOM.scrollTop = target;
  }

  function resyncAfterLayout() {
    lineMapRef.current = null;
    if (!syncEnabledRef.current || !splitActiveRef.current) return;
    if (lastSyncSourceRef.current === "preview") {
      syncEditorFromPreview();
    } else {
      syncPreviewFromEditor();
    }
  }
  editorScrollSyncRef.current = syncPreviewFromEditor;
  previewScrollSyncRef.current = syncEditorFromPreview;

  useEffect(() => {
    onDirtyChange?.(path, dirty);
  }, [path, dirty, onDirtyChange]);

  useEffect(() => {
    lineMapRef.current = null;
    if (!showPreview) return;
    const frame = typeof requestAnimationFrame === "function"
      ? requestAnimationFrame(() => resyncAfterLayout())
      : null;
    return () => {
      if (frame !== null) cancelAnimationFrame(frame);
    };
  }, [preview.html, preview.loading, showPreview, syncEnabled, path, mode]);

  useEffect(() => {
    if (!showPreview) return;
    const container = previewScrollRef.current;
    if (!container) return;
    const onPreviewScroll = () => {
      if (scrollGuardRef.current.isSuppressed("preview")) return;
      previewScrollSyncRef.current?.();
    };
    container.addEventListener("scroll", onPreviewScroll);
    return () => container.removeEventListener("scroll", onPreviewScroll);
  }, [showPreview, path, viewKey]);

  useEffect(() => {
    if (!showPreview) return;
    const container = previewScrollRef.current;
    const resync = () => resyncAfterLayout();
    let observer = null;
    if (container && typeof ResizeObserver === "function") {
      observer = new ResizeObserver(resync);
      observer.observe(container);
      const root = container.querySelector(".sb-markdown-content");
      if (root) observer.observe(root);
    }
    const unsubscribe = subscribeTheme(resync);
    let cancelled = false;
    if (typeof document !== "undefined" && document.fonts?.ready) {
      document.fonts.ready.then(() => {
        if (!cancelled) resync();
      }).catch(() => {});
    }
    window.addEventListener("resize", resync);
    return () => {
      cancelled = true;
      observer?.disconnect();
      unsubscribe?.();
      window.removeEventListener("resize", resync);
    };
  }, [showPreview, path, viewKey, preview.html]);

  useEffect(() => {
    if (!showPreview) return;
    const previous = previewRef.current;
    if (previous.text === draft && !previous.loading && !previous.error) return;
    let cancelled = false;
    let ticket = null;
    const timer = setTimeout(() => {
      if (cancelled) return;
      ticket = ++previewRequestRef.current;
      setPreview({ text: draft, html: "", loading: true, error: "" });
      Promise.resolve()
        .then(() => onRenderMarkdown?.(draft))
        .then((body) => {
          if (cancelled || previewRequestRef.current !== ticket) return;
          setPreview({
            text: draft,
            html: typeof body === "string" ? body : "",
            loading: false,
            error: "",
          });
        })
        .catch((error) => {
          if (cancelled || previewRequestRef.current !== ticket) return;
          setPreview({
            text: draft,
            html: "",
            loading: false,
            error: error?.message || "Could not render the Markdown preview.",
          });
        });
    }, PREVIEW_DELAY_MS);
    return () => {
      cancelled = true;
      clearTimeout(timer);
      if (ticket !== null && previewRequestRef.current === ticket) previewRequestRef.current += 1;
    };
  }, [showPreview, draft, onRenderMarkdown]);

  useEffect(() => {
    if (!hasData || binary) return;
    const current = draftRef.current;
    const override = draftOverrideRef.current;
    if (current === savedText) {
      lastSaveTextRef.current = null;
      if (override !== null) {
        draftOverrideRef.current = null;
        setDraftOverride(null);
        const record = viewStates.get(viewKey);
        if (record) record.draft = null;
      }
      const view = viewRef.current;
      if (view && view.state.doc.toString() !== savedText) {
        suppressChangeRef.current = true;
        view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: savedText } });
        suppressChangeRef.current = false;
      }
      return;
    }
    if (lastSaveTextRef.current === savedText) {
      lastSaveTextRef.current = null;
      const record = viewStates.get(viewKey);
      if (record) {
        record.text = savedText;
        record.baseText = savedText;
        record.draft = override;
      }
      return;
    }
    suppressChangeRef.current = true;
    const view = viewRef.current;
    if (view && view.state.doc.toString() !== savedText) {
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: savedText } });
    }
    suppressChangeRef.current = false;
    draftRef.current = savedText;
    draftOverrideRef.current = null;
    setDraftOverride(null);
    const record = viewStates.get(viewKey);
    if (record) {
      record.text = savedText;
      record.baseText = savedText;
      record.draft = null;
    }
  }, [savedText, hasData, binary, viewKey, viewStates]);

  useEffect(() => {
    const host = hostRef.current;
    if (!host || !showSource || !showEditor) return;
    const baseText = savedTextRef.current;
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
    const saved = previous && previous.baseText === baseText ? previous : null;
    const initial = draftRef.current;
    const viewState = {
      text: baseText,
      baseText,
      draft: initial !== baseText ? initial : null,
      selection: saved?.selection,
      scroll: saved?.scroll,
      protectedUnlocked: previous?.protectedUnlocked === true,
    };
    const editable = canEdit;
    const extensions = [
      lineNumbers(),
      EditorView.editable.of(editable),
      EditorView.contentAttributes.of({ tabindex: "0", "aria-label": path }),
      EditorState.readOnly.of(!editable),
      history(),
      drawSelection(),
      EditorView.lineWrapping,
      keymap.of([
        ...searchKeymap,
        ...historyKeymap,
        ...defaultKeymap,
        {
          key: "Mod-s",
          preventDefault: true,
          run: () => {
            saveRef.current?.();
            return true;
          },
        },
      ]),
      themeCompartment.of(themeExtensions()),
      languageForPath(path),
      EditorView.updateListener.of((update) => {
        if (update.selectionSet) viewState.selection = update.state.selection;
        if (update.docChanged && editable && !suppressChangeRef.current) {
          const next = update.state.doc.toString();
          const base = savedTextRef.current;
          const override = next === base ? null : next;
          draftRef.current = next;
          draftOverrideRef.current = override;
          viewState.draft = override;
          lastSyncSourceRef.current = "editor";
          setDraftOverride(override);
          setSaveError("");
        }
      }),
    ];
    const view = new EditorView({
      state: EditorState.create({ doc: initial, selection: viewState.selection, extensions }),
      parent: host,
      scrollTo: viewState.scroll,
    });
    viewRef.current = view;
    viewStates.set(viewKey, viewState);
    const onScroll = () => {
      viewState.scroll = view.scrollSnapshot();
      if (scrollGuardRef.current.isSuppressed("editor")) return;
      editorScrollSyncRef.current?.();
    };
    view.scrollDOM.addEventListener("scroll", onScroll);
    const unsubscribe = subscribeTheme(() => {
      view.dispatch({
        effects: themeCompartment.reconfigure(themeExtensions()),
      });
    });
    return () => {
      unsubscribe();
      view.scrollDOM.removeEventListener("scroll", onScroll);
      if (viewRef.current === view) viewRef.current = null;
      view.destroy();
    };
  }, [path, viewKey, viewStates, showSource, showEditor, canEdit]);

  const unlockProtected = () => {
    setProtectedUnlocked(true);
    const record = viewStates.get(viewKey);
    if (record) {
      record.protectedUnlocked = true;
    } else {
      viewStates.set(viewKey, {
        text: savedTextRef.current,
        baseText: savedTextRef.current,
        draft: draftOverrideRef.current,
        protectedUnlocked: true,
      });
    }
  };

  async function save({ overwrite = false } = {}) {
    if (!canEdit || saving || !data) return;
    if (!dirty && !entry?.pending && !overwrite) return;
    let force = overwrite;
    if (!force && entry?.pending) {
      const approved = window.confirm(
        "This file changed on disk since you opened it.\n\n" +
        "Overwrite the disk version with your open copy?",
      );
      if (!approved) return;
      force = true;
    }
    const text = draftRef.current;
    lastSaveTextRef.current = text;
    setSaving(true);
    setSaveError("");
    try {
      await onSave(path, text, {
        revision: data.revision ?? null,
        overwrite: force,
        confirmed: Boolean(data.protected),
      });
    } catch (error) {
      lastSaveTextRef.current = null;
      if (error?.code === "text_conflict") {
        setSaveError("The file changed on disk. Reload it or save again to overwrite.");
        onReload?.();
      } else {
        setSaveError(error?.message || "Could not save the file.");
      }
    } finally {
      setSaving(false);
    }
  }
  saveRef.current = save;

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
        ${showPreview && showSource
          ? html`
              <div class="sb-text-modes" role="group" aria-label="Markdown scroll sync">
                <button
                  type="button"
                  class="sb-text-mode ${syncEnabled ? "active" : ""}"
                  aria-pressed=${syncEnabled}
                  title="Sync scrolling between source and preview"
                  onClick=${() => setSyncEnabled((enabled) => !enabled)}
                >Sync scroll</button>
              </div>
            `
          : null}
        ${showEditor && dirty
          ? html`<span class="sb-text-dirty" role="status">● Unsaved</span>`
          : null}
        ${!canEdit && showEditor
          ? html`<span class="sb-text-readonly">Read only</span>`
          : null}
        <button
          type="button"
          class="sb-text-save"
          disabled=${!canEdit || saving || (!dirty && !entry?.pending)}
          onClick=${() => save()}
        >${saving ? "Saving…" : "Save"}</button>
        <button
          type="button"
          class="secondary sb-text-reload"
          disabled=${entry?.loading || saving}
          onClick=${() => onReload()}
        >${entry?.loading ? "Reloading…" : "Reload"}</button>
        <button
          type="button"
          class="secondary sb-text-close"
          disabled=${saving}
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

      ${saveError
        ? html`
            <div class="sb-text-notice error" role="alert">
              <strong>Could not save the file.</strong>
              <p>${saveError}</p>
            </div>
          `
        : null}

      ${data?.protected && !protectedUnlocked
        ? html`
            <div class="sb-text-notice warning">
              <strong>Protected file.</strong>
              <p>${data.protected_reason || "Edits to this managed file can affect the workbook."}</p>
              <button type="button" class="secondary" disabled=${saving}
                onClick=${unlockProtected}>Continue editing at my own risk</button>
            </div>
          `
        : null}

      ${showEditor && data?.writable === false
        ? html`
            <div class="sb-text-notice warning">
              <strong>Read-only file.</strong>
              <p>The project files are read-only.</p>
            </div>
          `
        : null}

      ${entry?.pending
        ? html`
            <div class="sb-text-notice notice">
              <strong>This file changed on disk.</strong>
              <p>The open copy is unchanged.</p>
              <div class="sb-text-notice-actions">
                <button type="button" disabled=${entry.loading || saving}
                  onClick=${() => onAcceptChanged()}>Load changed version</button>
                <button type="button" class="secondary" disabled=${saving}
                  onClick=${() => onKeepOpenCopy()}>Keep open copy</button>
                <button type="button" class="secondary" disabled=${!canEdit || saving}
                  onClick=${() => save({ overwrite: true })}>Overwrite on save</button>
              </div>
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
                      viewportRef=${previewScrollRef}
                      onLayoutChange=${resyncAfterLayout}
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
