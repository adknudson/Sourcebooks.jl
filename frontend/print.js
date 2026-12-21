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

function PrintReport({ report }) {
  const printTime = new Date().toLocaleString();
  return html`
    <main class="print-app">
    ${report.sheets.map((sheet) => html`
        <section class="print-sheet" key=${sheet.name}>
          <div class="print-flow">
            ${sheet.cells.map(
              (cell) => html`
                <div class="print-cell" key=${cell.id}>
                  ${cell.output && cell.output.report_error
                    ? html`<p class="print-cell-error" role="alert">
                        ${cell.output.body}
                      </p>`
                    : cell.output
                      ? html`<${CellOutput} output=${cell.output} />`
                      : cell.error
                        ? html`<p class="print-cell-error">
                            ${cell.error.type}: ${cell.error.message}
                          </p>`
                        : html`<p class="print-empty">No output.</p>`}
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
