import { h } from "preact";
import htm from "htm";
import { testStatusMeta } from "../common/Tests.js";

const html = htm.bind(h);

const RUN_STATUS = {
  idle: "Idle",
  running: "Running",
  ok: "Passed",
  error: "Failed",
  interrupted: "Stopped",
};

/**
 * Inline test items with their last result. The pane lists test cells, runs one
 * or all of them, and shows failures.
 *
 * @param {{
 *   tests: { status: string, label: string, items: any[], results: Record<string, any>, lines: string[] },
 *   onRunAll: () => void,
 *   onRunItem: (item: any) => void,
 *   onCancel: () => void,
 *   onJump: (cellId: string) => void,
 *   onRefresh: () => void,
 * }} props
 */
export function TestsPanel({ tests, onRunAll, onRunItem, onCancel, onJump, onRefresh }) {
  const status = tests?.status || "idle";
  const running = status === "running";
  const items = tests?.items || [];
  const results = tests?.results || {};
  const failures = items
    .map((item) => ({ item, result: results[item.cellId] }))
    .filter(({ result }) => result && (result.status === "fail" || result.status === "error"));

  return html`
    <div class="sb-tests-panel">
      <div class="sb-tests-toolbar">
        <span class="sb-process-status ${status}" role="status">
          ${RUN_STATUS[status] || status}
        </span>
        <button
          type="button"
          class="secondary"
          disabled=${running || items.length === 0}
          onClick=${onRunAll}
        >Run all</button>
        ${running
          ? html`<button type="button" class="secondary" onClick=${onCancel}>Stop</button>`
          : null}
        <button
          type="button"
          class="secondary sb-test-refresh"
          title="Refresh the test list"
          aria-label="Refresh the test list"
          onClick=${onRefresh}
        >⟳</button>
      </div>

      ${items.length === 0
        ? html`
            <p class="hint">
              Add a cell that starts with <code>@testitem</code> to run tests here.
            </p>
          `
        : html`
            <div class="sb-tests-list" role="list">
              ${items.map((item) => {
                const result = results[item.cellId];
                const meta = testStatusMeta(result ? result.status : running ? "running" : null);
                return html`
                  <div class="sb-test-row" role="listitem" key=${item.cellId}>
                    <span class="sb-test-badge ${meta.tone}" title=${meta.label}>
                      ${meta.tone === "running"
                        ? html`<span class="sb-spinner" aria-hidden="true"></span>`
                        : meta.mark}
                    </span>
                    <button
                      type="button"
                      class="sb-test-name"
                      title="Reveal the test cell"
                      onClick=${() => onJump(item.cellId)}
                    >${item.name}</button>
                    <span class="sb-test-sheet">${item.sheet}</span>
                    <button
                      type="button"
                      class="secondary sb-test-run"
                      disabled=${running}
                      onClick=${() => onRunItem(item)}
                    >Run</button>
                  </div>
                `;
              })}
            </div>
          `}

      ${failures.length
        ? html`
            <div class="sb-test-failures">
              ${failures.map(({ item, result }) => html`
                <div class="sb-test-failure" key=${item.cellId}>
                  <strong>${item.name}</strong>
                  <code>${result.expression || "test failed"}</code>
                  ${result.message ? html`<pre>${result.message}</pre>` : null}
                  <span class="sb-test-source">
                    ${result.file ? `${result.file}:${result.line ?? ""}` : ""}
                  </span>
                </div>
              `)}
            </div>
          `
        : null}

      ${(tests?.lines || []).length
        ? html`
            <details class="sb-test-log">
              <summary>Run output</summary>
              <pre>${(tests.lines || []).join("\n")}</pre>
            </details>
          `
        : null}
    </div>
  `;
}
