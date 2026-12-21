import { h, render } from "preact";
import htm from "htm";
import { unpack } from "./msgpack.js";
import { CellOutput } from "./components/CellOutput.js";
import { summaryTitle, summaryWidth } from "./common/Summary.js";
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
          <header class="print-sheet-header">
            <h1>${sheet.name}</h1>
          </header>

          <div class="print-cards">
            ${sheet.cards.map(
              (cell) => html`
                <article class="print-card" key=${cell.id} data-width=${summaryWidth(cell.metadata)}>
                  <h2 class="print-card-title">${summaryTitle(cell)}</h2>
                  ${cell.output
                    ? html`<div class="print-card-output">
                        <${CellOutput} output=${cell.output} />
                      </div>`
                    : cell.error
                      ? html`<p class="print-card-error">
                          ${cell.error.type}: ${cell.error.message}
                        </p>`
                      : html`<p class="print-empty">No output.</p>`}
                </article>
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
