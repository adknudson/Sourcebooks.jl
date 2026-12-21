import { h, render } from "preact";
import htm from "htm";
import { unpack } from "./msgpack.js";
import { CellOutput } from "./components/CellOutput.js";
import { setupMathJax, typesetMath } from "./common/SetupMathJax.js";

const html = htm.bind(h);
setupMathJax();

const params = new URLSearchParams(location.search);

// Remove the one-time token parameter while keeping the sheet in the URL.
if (params.has("token")) {
  const clean = new URL(location.href);
  clean.searchParams.delete("token");
  history.replaceState(null, "", clean.pathname + clean.search + clean.hash);
}

function captionText(report) {
  if (!report) return "";
  return report.caption ? `${report.number}. ${report.caption}` : report.number;
}

function ReportHeader({ report }) {
  const authors = Array.isArray(report.authors) ? report.authors : [];
  if (!report.title && authors.length === 0 && !report.date) return null;
  return html`
    <header class="print-report-header">
      ${report.title ? html`<h1 class="print-report-title">${report.title}</h1>` : null}
      ${authors.length ? html`<p class="print-report-authors">${authors.join(", ")}</p>` : null}
      ${report.date ? html`<p class="print-report-date">${report.date}</p>` : null}
    </header>
  `;
}

function ReportErrors({ errors }) {
  if (!Array.isArray(errors) || errors.length === 0) return null;
  return html`
    <section class="print-errors" role="alert">
      <h2>Report errors</h2>
      <ul>
        ${errors.map((error, index) => html`
          <li key=${index}>${error.message}</li>
        `)}
      </ul>
    </section>
  `;
}

function ReportContents({ report }) {
  if (!report.contents || !Array.isArray(report.toc) || report.toc.length === 0) return null;
  return html`
    <nav class="print-contents" aria-label="Contents">
      <h2>Contents</h2>
      <ol>
        ${report.toc.map((entry) => html`
          <li key=${entry.anchor} class="print-toc-item" data-level=${entry.level}>
            <a href=${`#${entry.anchor}`}>
              <span class="print-toc-number">${entry.number}</span>
              <span>${entry.title}</span>
            </a>
          </li>
        `)}
      </ol>
    </nav>
  `;
}

function CellContent({ cell }) {
  const report = cell.report;
  const alt = report && report.alt ? report.alt : "Cell output";
  if (cell.output && cell.output.report_error) {
    return html`<p class="print-cell-error" role="alert">${cell.output.body}</p>`;
  }
  if (!cell.output) {
    return cell.error
      ? html`<p class="print-cell-error">${cell.error.type}: ${cell.error.message}</p>`
      : html`<p class="print-empty">No output.</p>`;
  }
  if (report && report.kind === "figure") {
    return html`
      <figure class="print-figure" id=${report.id || undefined}>
        <${CellOutput} output=${cell.output} alt=${alt} preserveIds=${true} />
        <figcaption class="print-caption">${captionText(report)}</figcaption>
      </figure>
    `;
  }
  if (report && report.kind === "table") {
    return html`
      <div class="print-table" id=${report.id || undefined}>
        <div class="print-table-caption">${captionText(report)}</div>
        <${CellOutput} output=${cell.output} alt=${alt} preserveIds=${true} />
      </div>
    `;
  }
  return html`<${CellOutput} output=${cell.output} alt=${alt} preserveIds=${true} />`;
}

function PrintReport({ report }) {
  const printTime = new Date().toLocaleString();
  return html`
    <main class="print-app">
      <${ReportHeader} report=${report} />
      <${ReportErrors} errors=${report.errors} />
      <${ReportContents} report=${report} />
      ${report.sheets.map((sheet) => html`
        <section class="print-sheet" key=${sheet.name}>
          <div class="print-flow">
            ${sheet.cells.map(
              (cell) => html`
                <div class="print-cell" key=${cell.id}>
                  <${CellContent} cell=${cell} />
                </div>
              `,
            )}
          </div>

          <footer class="print-footer">
            <span>${report.name} · ${sheet.name}</span>
            <span>Printed ${printTime}</span>
          </footer>
        </section>
      `)}
    </main>
  `;
}

const host = document.getElementById("print-app");
try {
  const encoded = document.getElementById("print-report").textContent;
  const report = unpack(Uint8Array.from(atob(encoded), (byte) => byte.charCodeAt(0)));
  host.replaceChildren();
  render(html`<${PrintReport} report=${report} />`, host);
  await document.fonts?.ready;
  await typesetMath(host);
  await new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  window.print();
} catch {
  host.replaceChildren();
  render(html`<p class="print-error">Could not load the report.</p>`, host);
}
