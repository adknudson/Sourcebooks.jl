import { h } from "preact";
import htm from "htm";
import { prettytime } from "../common/TimeFormat.js";

const html = htm.bind(h);

/**
 * Cell run/save trigger and runtime display.
 *
 * @param {{
 *   runtimeNs: number | null | undefined,
 *   running: boolean,
 *   disabled: boolean,
 *   locked?: boolean,
 *   codeDiffers: boolean,
 *   onRun: () => void,
 * }} props
 */
export function RunArea({ runtimeNs, running, disabled, locked = false, codeDiffers, onRun }) {
  const mode = locked ? "locked" : running ? "running" : disabled ? "save" : "run";
  const label = locked
    ? "Sheet is disabled"
    : running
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
        disabled=${running || locked}
        onClick=${onRun}
      >
        ${running && !locked
          ? html`<span class="sb-spinner" aria-hidden="true"></span>`
          : locked
            ? html`<span class="sb-icon-locked" aria-hidden="true">🔒</span>`
            : disabled
              ? html`<span class="sb-icon-save" aria-hidden="true">✓</span>`
              : html`<span class="sb-icon-play" aria-hidden="true">▶</span>`}
      </button>
      <span class="sb-runtime" title=${locked ? "Sheet disabled" : "Last cell runtime"}>
        ${locked || disabled ? "disabled" : prettytime(runtimeNs)}
      </span>
    </div>
  `;
}
