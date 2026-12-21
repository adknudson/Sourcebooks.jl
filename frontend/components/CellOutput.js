import { h } from "preact";
import { useEffect, useMemo, useRef, useState } from "preact/hooks";
import htm from "htm";
import DOMPurify from "../imports/DOMPurify.js";
import { typesetMath } from "../common/SetupMathJax.js";
import { highlightCodeBlocks } from "../common/SyntaxHighlight.js";
import { TreeOutput } from "./TreeOutput.js";

const html = htm.bind(h);

/**
 * @typedef {{ columns: string[], rows: string[][], page: number, has_more: boolean, columns_truncated: boolean }} TablePage
 * @typedef {{ mime: "application/vnd.sourcebooks.table", body: TablePage }} TablePreview
 * @typedef {{ mime: "application/vnd.sourcebooks.tree", body: any }} TreePreview
 * @typedef {{ mime: "text/html" | "image/svg+xml" | "image/png" | "text/plain", body: string, truncated?: boolean }} MIMEPreview
 */

/** @param {{ body: string, preserveIds?: boolean }} props */
function RichHTML({ body, preserveIds = false }) {
  const containerRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const markup = useMemo(() => DOMPurify.sanitize(body, {
    FORBID_TAGS: ["style"],
    SANITIZE_NAMED_PROPS: !preserveIds,
  }), [body, preserveIds]);
  useEffect(() => {
    highlightCodeBlocks(containerRef.current);
    typesetMath(containerRef.current);
  }, [markup]);
  return html`<div ref=${containerRef} class="sb-output-html"
    dangerouslySetInnerHTML=${{ __html: markup }}></div>`;
}

/** @param {{ output: TablePreview, onPage?: (page: number) => Promise<TablePage> }} props */
function TableOutput({ output, onPage }) {
  const [request, setRequest] = useState(/** @type {{ source: TablePreview, page: TablePage, loading?: boolean, error?: string } | null} */ (null));
  const current = request?.source === output ? request : null;
  const page = current?.page ?? output.body;

  async function goToPage(index) {
    const pending = { source: output, page, loading: true };
    setRequest(pending);
    try {
      const next = await onPage(index);
      setRequest((latest) => latest === pending ? { source: output, page: next } : latest);
    } catch (error) {
      setRequest((latest) => latest === pending ? { source: output, page, error: error.message } : latest);
    }
  }

  return html`
    <div class="sb-output-table-scroll">
      <table class="sb-output-table">
        <thead><tr>${page.columns.map((name) => html`<th scope="col">${name}</th>`)}</tr></thead>
        <tbody>
          ${page.rows.map((row) => html`<tr>${row.map((value) => html`<td>${value}</td>`)}</tr>`)}
        </tbody>
      </table>
      ${page.rows.length === 0 ? html`<p>No rows.</p>` : null}
    </div>
    ${page.columns_truncated ? html`<p class="sb-output-note">More columns omitted.</p>` : null}
    ${!onPage && page.has_more ? html`<p class="sb-output-note">More rows omitted.</p>` : null}
    ${onPage && (page.page > 0 || page.has_more) ? html`
      <div class="sb-output-pages">
        <button type="button" class="secondary" disabled=${current?.loading || page.page === 0}
          onClick=${() => goToPage(page.page - 1)}>Previous</button>
        <span aria-live="polite">Page ${page.page + 1}</span>
        <button type="button" class="secondary" disabled=${current?.loading || !page.has_more}
          onClick=${() => goToPage(page.page + 1)}>Next</button>
      </div>
    ` : null}
    ${current?.error ? html`<p class="sb-output-note" role="alert">${current.error}</p>` : null}
  `;
}

/** @param {{ output: TablePreview | TreePreview | MIMEPreview, onPage?: (page: number) => Promise<TablePage>, alt?: string, preserveIds?: boolean }} props */
export function CellOutput({ output, onPage, alt = "Cell output", preserveIds = false }) {
  const { mime, body } = output;
  switch (mime) {
    case "text/html":
      return html`<${RichHTML} body=${body} preserveIds=${preserveIds} />`;
    case "image/svg+xml":
    case "image/png":
      return html`<img class="sb-output-image" src=${body} alt=${alt} />`;
    case "application/vnd.sourcebooks.table":
      return html`<${TableOutput} output=${output} onPage=${onPage} />`;
    case "application/vnd.sourcebooks.tree":
      return html`<${TreeOutput} output=${output} />`;
    default:
      return html`
        <pre class="sb-output-plain">${body}</pre>
        ${output.truncated ? html`<p class="sb-output-note">Output truncated.</p>` : null}
      `;
  }
}
