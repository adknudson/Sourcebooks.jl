import { h } from "preact";
import htm from "htm";
import { ImportsEditor } from "./ImportsEditor.js";

const html = htm.bind(h);

/**
 * Module import editor. The tool window and the narrow-screen drawer share it.
 * Apply installs missing packages, removes unused ones, and reruns the cells.
 *
 * @param {{
 *   draft: string,
 *   onChange: (text: string) => void,
 *   applyError: string,
 *   importError: string | null,
 *   saving: boolean,
 *   onApply: () => Promise<void>,
 *   requestPackages: () => Promise<any>,
 *   requestStatus?: (text: string) => Promise<any>,
 *   statusRevision?: string,
 *   onClose?: (() => void) | null,
 * }} props
 */
export function ImportsPanel({
  draft,
  onChange,
  applyError,
  importError,
  saving,
  onApply,
  requestPackages,
  requestStatus,
  statusRevision,
  onClose = null,
}) {
  function apply() {
    if (!saving) onApply();
  }

  function submit(event) {
    event.preventDefault();
    apply();
  }

  return html`
    <div class="sb-imports-panel">
      <div class="sb-tool-intro">
        <p class="hint">
          Shared <code>using</code> and <code>import</code> lines in the project module.
          <code>md"..."</code> is always available and needs no import line.
        </p>
        ${onClose
          ? html`
              <button type="button" class="secondary sb-close-btn" onClick=${onClose} aria-label="Close">
                ✕
              </button>
            `
          : null}
      </div>

      ${importError
        ? html`
            <div class="sb-drawer-error">
              <strong>Import error</strong>
              <pre>${importError}</pre>
            </div>
          `
        : null}

      ${applyError
        ? html`
            <div class="sb-drawer-error">
              <strong>Apply failed</strong>
              <pre>${applyError}</pre>
            </div>
          `
        : null}

      <form class="sb-drawer-form" onSubmit=${submit}>
        <label id="sb-imports-label">One <code>using</code> or <code>import</code> statement per line</label>
        <${ImportsEditor}
          value=${draft}
          onChange=${onChange}
          requestPackages=${requestPackages}
          requestStatus=${requestStatus}
          statusRevision=${statusRevision}
          onSave=${apply}
        />
        <p class="hint">
          Applying imports installs missing packages, removes unused ones, rebuilds the workspace module,
          reruns all runnable cells, and saves the entry file.
        </p>
        <div class="sb-drawer-actions">
          <button type="submit" disabled=${saving}>
            ${saving ? "Applying…" : "Apply imports"}
          </button>
        </div>
      </form>
    </div>
  `;
}
