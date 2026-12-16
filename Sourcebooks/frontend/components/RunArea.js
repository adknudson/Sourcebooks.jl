import { h } from "preact";
import htm from "htm";
import { prettytime } from "../common/TimeFormat.js";

const html = htm.bind(h);

/**
 * Pluto-style cell run/save trigger and runtime display.
 *
 * @param {{
 *   runtimeNs: number | null | undefined,
 *   running: boolean,
 *   disabled: boolean,
 *   codeDiffers: boolean,
 *   onRun: () => void,
 * }} props
 */
export function RunArea({ runtimeNs, running, disabled, codeDiffers, onRun }) {
  const mode = running ? "running" : disabled ? "save" : "run";
  const label = running
    ? "Running cell…"
    : disabled
      ? "Save cell without running (Shift+Enter)"
      : codeDiffers
        ? "Run changed cell (Shift+Enter)"
        : "Run cell (Shift+Enter)";

  return html`
    <div class="sb-runarea ${mode} ${codeDiffers ? "dirty" : ""}">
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
