import { h } from "preact";
import { useCallback, useEffect, useMemo, useRef } from "preact/hooks";
import htm from "htm";
import DOMPurify from "../imports/DOMPurify.js";
import { prepareMarkdownDom } from "../common/MarkdownPreview.js";
import { typesetMath } from "../common/SetupMathJax.js";
import { highlightCodeBlocks } from "../common/SyntaxHighlight.js";

const html = htm.bind(h);

/**
 * Sanitized rendered Markdown for the file preview.
 *
 * @param {{
 *   html: string,
 *   path: string,
 *   sessionId: string,
 *   loading: boolean,
 *   error: string,
 *   viewportRef?: { current: HTMLDivElement | null },
 *   onLayoutChange?: () => void,
 *   onOpenProjectFile?: (path: string) => void,
 * }} props
 */
export function MarkdownPreview({
  html: source,
  path,
  sessionId,
  loading,
  error,
  viewportRef,
  onLayoutChange,
  onOpenProjectFile,
}) {
  const containerRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const onLayoutChangeRef = useRef(onLayoutChange);
  onLayoutChangeRef.current = onLayoutChange;
  const markup = useMemo(() => source
    ? DOMPurify.sanitize(source, {
        FORBID_TAGS: ["style"],
        SANITIZE_NAMED_PROPS: true,
      })
    : "", [source]);

  useEffect(() => {
    const root = containerRef.current?.querySelector(".sb-markdown-content");
    if (!root || !markup) return;
    let cancelled = false;
    prepareMarkdownDom(root, { path, sessionId });
    highlightCodeBlocks(root);
    onLayoutChangeRef.current?.();
    Promise.resolve(typesetMath(root)).then(() => {
      if (!cancelled && root.isConnected) onLayoutChangeRef.current?.();
    });
    return () => {
      cancelled = true;
    };
  }, [markup, path, sessionId]);

  const followProjectLink = (event) => {
    const target = event.target;
    const link = target && typeof target.closest === "function"
      ? target.closest("a[data-sb-project-path]")
      : null;
    if (!link) return;
    event.preventDefault();
    const destination = link.getAttribute("data-sb-project-path");
    if (destination) onOpenProjectFile?.(destination);
  };

  const setContainerRef = useCallback((element) => {
    containerRef.current = element;
    if (viewportRef) viewportRef.current = element;
  }, [viewportRef]);

  return html`
    <div class="sb-markdown-preview" ref=${setContainerRef} onClick=${followProjectLink}>
      ${loading
        ? html`<p class="muted sb-markdown-loading">Rendering preview…</p>`
        : null}
      ${error
        ? html`
            <div class="sb-text-notice error">
              <strong>Could not render the Markdown preview.</strong>
              <p>${error}</p>
            </div>
          `
        : null}
      ${!loading && !error && !markup
        ? html`<p class="muted sb-markdown-empty">Nothing to preview.</p>`
        : null}
      ${markup
        ? html`
            <div
              class="sb-markdown-content"
              dangerouslySetInnerHTML=${{ __html: markup }}
            ></div>
          `
        : null}
    </div>
  `;
}
