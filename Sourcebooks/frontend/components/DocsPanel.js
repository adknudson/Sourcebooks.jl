import { h } from "preact";
import { useEffect, useMemo, useRef, useState } from "preact/hooks";
import htm from "htm";
import DOMPurify from "../imports/DOMPurify.js";
import { docsQuery } from "../common/JuliaNames.js";
import { typesetMath } from "../common/SetupMathJax.js";
import { highlightCodeBlocks } from "../common/SyntaxHighlight.js";

const html = htm.bind(h);
const SEARCH_DELAY_MS = 250;

/**
 * Doc string viewer. The tool window and the narrow-screen drawer share it.
 *
 * @param {{
 *   docs: { query: string, title: string, body: string | null, suggestions: string[],
 *     loading: boolean, error: string } | null,
 *   onSearch: (query: string) => void,
 *   onClose?: (() => void) | null,
 * }} props
 */
export function DocsPanel({ docs, onSearch, onClose = null }) {
  const [draft, setDraft] = useState(docs?.query || "");
  const timerRef = useRef(/** @type {number | null} */ (null));
  const bodyRef = useRef(/** @type {HTMLDivElement | null} */ (null));

  useEffect(() => {
    setDraft(docs?.query || "");
  }, [docs?.query]);

  useEffect(() => () => clearTimeout(timerRef.current), []);

  const body = docs?.body || "";
  const markup = useMemo(() => body
    ? DOMPurify.sanitize(body, {
        FORBID_TAGS: ["style"],
        SANITIZE_NAMED_PROPS: true,
      })
    : "", [body]);

  useEffect(() => {
    if (!markup) return;
    highlightCodeBlocks(bodyRef.current);
    typesetMath(bodyRef.current);
  }, [markup]);

  const search = (value) => {
    const text = String(value || "").trim();
    if (text) onSearch(text);
  };

  const schedule = (value) => {
    setDraft(value);
    clearTimeout(timerRef.current);
    timerRef.current = setTimeout(() => search(value), SEARCH_DELAY_MS);
  };

  const submit = (event) => {
    event.preventDefault();
    clearTimeout(timerRef.current);
    search(draft);
  };

  const followRef = (event) => {
    const link = event.target.closest?.("a");
    if (!link) return;
    const href = link.getAttribute("href") || "";
    if (!href.startsWith("@ref") && !href.startsWith("#")) return;
    event.preventDefault();
    const query = docsQuery(link.textContent);
    if (!query) return;
    setDraft(query);
    onSearch(query);
  };

  const query = docs?.query || "";
  const suggestions = docs?.suggestions ?? [];

  return html`
    <div class="sb-docs-panel">
      <form class="sb-docs-search" onSubmit=${submit}>
        <input type="search" aria-label="Search Julia names" placeholder="Look up a name…"
          value=${draft} onInput=${(event) => schedule(event.currentTarget.value)} />
        <button type="submit" class="secondary">Look up</button>
        ${onClose
          ? html`
              <button type="button" class="secondary sb-close-btn" onClick=${onClose} aria-label="Close">
                ✕
              </button>
            `
          : null}
      </form>

      <div class="sb-docs-result">
        ${docs?.error ? html`<p class="sb-docs-error">${docs.error}</p>` : null}
        ${!query
          ? html`
              <p class="muted">
                Move the cursor onto a name, or press <kbd>Ctrl-K</kbd> to look it up.
              </p>
            `
          : html`
              ${docs?.title
                ? html`<div class="sb-docs-title"><code>${docs.title}</code></div>`
                : null}
              ${docs?.loading
                ? html`<p class="muted ${body ? "sb-docs-stale" : ""}">Looking up…</p>`
                : null}
              ${markup
                ? html`
                    <div ref=${bodyRef} class="sb-output-html sb-docs-body" onClick=${followRef}
                      dangerouslySetInnerHTML=${{ __html: markup }}></div>
                  `
                : null}
              ${!markup && !docs?.loading
                ? html`
                    <p class="muted">No docs found for <code>${query}</code>.</p>
                  `
                : null}
              ${!markup && suggestions.length
                ? html`
                    <div class="sb-docs-suggestions">
                      <p class="muted">Similar names</p>
                      ${suggestions.map((name) => html`
                        <button type="button" key=${name} class="secondary"
                          onClick=${() => {
                            clearTimeout(timerRef.current);
                            setDraft(name);
                            onSearch(name);
                          }}>${name}</button>
                      `)}
                    </div>
                  `
                : null}
            `}
      </div>
    </div>
  `;
}
