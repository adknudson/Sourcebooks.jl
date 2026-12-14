import { h } from "preact";
import htm from "htm";
import { prettytime } from "../common/TimeFormat.js";
import { testStatusMeta } from "../common/Tests.js";

const html = htm.bind(h);

/**
 * Pluto-style cell run/save trigger and runtime display.
 *
 * @param {{
 *   runtimeNs: number | null | undefined,
 *   running: boolean,
 *   disabled: boolean,
 *   codeDiffers: boolean,
 *   testResult?: { status: string } | null,
 *   onShowTests?: (() => void) | null,
 *   onRun: () => void,
 * }} props
 */
export function RunArea({
  runtimeNs,
  running,
  disabled,
  codeDiffers,
  testResult = null,
  onShowTests = null,
  onRun,
}) {
  const mode = running ? "running" : disabled ? "save" : "run";
  const testMeta = testResult ? testStatusMeta(testResult.status) : null;
  const label = running
    ? "Running cell…"
    : disabled
      ? "Save cell without running (Shift+Enter)"
      : codeDiffers
        ? "Run changed cell (Shift+Enter)"
        : "Run cell (Shift+Enter)";

  return html`
    <div class="sb-runarea ${mode} ${codeDiffers ? "dirty" : ""}">
      ${testMeta
        ? html`
            <button
              type="button"
              class="sb-test-badge ${testMeta.tone}"
              title=${`Test ${testMeta.label.toLowerCase()}`}
              aria-label=${`Test ${testMeta.label.toLowerCase()}`}
              onClick=${onShowTests}
            >${testMeta.mark}</button>
          `
        : null}
      <button
        type="button"
        class="sb-runcell"
        title=${label}
        aria-label=${label}
        disabled=${running}
        onClick=${onRun}
      >
        ${running
          ? html`<span class="sb-spinner" aria-hidden="true"></span>`
          : disabled
            ? html`<span class="sb-icon-save" aria-hidden="true">✓</span>`
            : html`<span class="sb-icon-play" aria-hidden="true">▶</span>`}
      </button>
      <span class="sb-runtime" title="Last cell runtime">
        ${disabled ? "disabled" : prettytime(runtimeNs)}
      </span>
    </div>
  `;
}
