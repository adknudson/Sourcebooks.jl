import { h } from "preact";
import { useCallback, useEffect, useState } from "preact/hooks";
import htm from "htm";
import { ImportsEditor } from "./ImportsEditor.js";

const html = htm.bind(h);

/**
 * Module import editor. The tool window and the narrow-screen drawer share it.
 * Apply installs missing packages, removes unused ones, and reruns the cells.
 *
 * @param {{
 *   imports: string[],
 *   importError: string | null,
 *   saving: boolean,
 *   onApply: (lines: string[]) => Promise<void>,
 *   requestPackages: () => Promise<any>,
 *   requestStatus?: (text: string) => Promise<any>,
 *   onClose?: (() => void) | null,
 * }} props
 */
export function ImportsPanel({
  imports,
  importError,
  saving,
  onApply,
  requestPackages,
  requestStatus,
  onClose = null,
}) {
  const importText = (imports || []).join("\n");
  const [draft, setDraft] = useState(importText);
  const [localError, setLocalError] = useState("");

  useEffect(() => {
    setDraft(importText);
    setLocalError("");
  }, [importText]);

  const lines = draft
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean);

  const apply = useCallback(async () => {
    setLocalError("");
    try {
      await onApply(lines);
    } catch (err) {
      setLocalError(err?.message || "Failed to update imports.");
    }
  }, [onApply, lines]);

  function submit(event) {
    event.preventDefault();
    apply();
  }

  return html`
    <div class="sb-imports-panel">
      <div class="sb-tool-intro">
        <p class="hint">
          Shared <code>using</code> and <code>import</code> lines in the project module.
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

      ${localError
        ? html`
            <div class="sb-drawer-error">
              <strong>Validation error</strong>
              <pre>${localError}</pre>
            </div>
          `
        : null}

      <form class="sb-drawer-form" onSubmit=${submit}>
        <label id="sb-imports-label">One <code>using</code> or <code>import</code> statement per line</label>
        <${ImportsEditor}
          value=${draft}
          onChange=${setDraft}
          requestPackages=${requestPackages}
          requestStatus=${requestStatus}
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
