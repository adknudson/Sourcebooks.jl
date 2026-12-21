import { h } from "preact";
import { useEffect, useMemo, useRef } from "preact/hooks";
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
 *   onOpenProjectFile?: (path: string) => void,
 * }} props
 */
export function MarkdownPreview({
  html: source,
  path,
  sessionId,
  loading,
  error,
  onOpenProjectFile,
}) {
  const containerRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const markup = useMemo(() => source
    ? DOMPurify.sanitize(source, {
        FORBID_TAGS: ["style"],
        SANITIZE_NAMED_PROPS: true,
      })
    : "", [source]);

  useEffect(() => {
    const root = containerRef.current?.querySelector(".sb-markdown-content");
    if (!root || !markup) return;
    prepareMarkdownDom(root, { path, sessionId });
    highlightCodeBlocks(root);
    typesetMath(root);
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

  return html`
    <div class="sb-markdown-preview" ref=${containerRef} onClick=${followProjectLink}>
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
