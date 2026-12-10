import { h } from "preact";
import { useEffect, useState } from "preact/hooks";
import htm from "htm";
import { ImportsEditor } from "./ImportsEditor.js";

const html = htm.bind(h);

/**
 * Module import editor. The tool window and the narrow-screen drawer share it.
 *
 * @param {{
 *   imports: string[],
 *   importError: string | null,
 *   saving: boolean,
 *   onApply: (lines: string[]) => Promise<void>,
 *   requestPackages: () => Promise<any>,
 *   onClose?: (() => void) | null,
 * }} props
 */
export function ImportsPanel({ imports, importError, saving, onApply, requestPackages, onClose = null }) {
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
  const unchanged =
    lines.length === (imports || []).length && lines.every((line, index) => line === imports[index]);

  async function submit(event) {
    event.preventDefault();
    setLocalError("");
    try {
      await onApply(lines);
    } catch (err) {
      setLocalError(err?.message || "Failed to update imports.");
    }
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
        />
        <p class="hint">
          Applying imports rebuilds the workspace module, reruns all runnable cells, and saves the entry file.
        </p>
        <div class="sb-drawer-actions">
          <button type="submit" disabled=${saving || unchanged}>
            ${saving ? "Applying…" : "Apply imports"}
          </button>
        </div>
      </form>
    </div>
  `;
}
