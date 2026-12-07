import { h } from "preact";
import { useEffect, useState } from "preact/hooks";
import htm from "htm";

const html = htm.bind(h);

/**
 * Slide-over drawer for managing module-level `using` and `import` statements.
 *
 * @param {{
 *   open: boolean,
 *   imports: string[],
 *   importError: string | null,
 *   saving: boolean,
 *   onApply: (lines: string[]) => Promise<void>,
 *   onClose: () => void,
 * }} props
 */
export function ImportsDrawer({ open, imports, importError, saving, onApply, onClose }) {
  const [draft, setDraft] = useState("");
  const [localError, setLocalError] = useState("");

  useEffect(() => {
    if (open) {
      setDraft((imports || []).join("\n"));
      setLocalError("");
    }
  }, [open, imports]);

  useEffect(() => {
    if (!open) return;
    const onKey = (/** @type {KeyboardEvent} */ event) => {
      if (event.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, onClose]);

  if (!open) return null;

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
    <div class="sb-drawer-backdrop" onClick=${onClose}>
      <aside
        class="sb-drawer"
        role="dialog"
        aria-label="Module imports"
        onClick=${(event) => event.stopPropagation()}
      >
        <div class="sb-drawer-header">
          <div>
            <h2>Module imports</h2>
            <p class="hint">Shared <code>using</code> and <code>import</code> lines in the project module.</p>
          </div>
          <button type="button" class="secondary sb-close-btn" onClick=${onClose} aria-label="Close">
            ✕
          </button>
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
          <label for="sb-imports-textarea">One <code>using</code> or <code>import</code> statement per line</label>
          <textarea
            id="sb-imports-textarea"
            class="sb-imports-textarea"
            rows="10"
            spellCheck=${false}
            placeholder="using TOML\nusing Dates"
            value=${draft}
            onInput=${(event) => setDraft(event.currentTarget.value)}
          ></textarea>
          <p class="hint">
            Applying imports rebuilds the workspace module, reruns all runnable cells, and saves the entry file.
          </p>
          <div class="sb-drawer-actions">
            <button type="button" class="secondary" onClick=${onClose}>Close</button>
            <button type="submit" disabled=${saving || unchanged}>
              ${saving ? "Applying…" : "Apply imports"}
            </button>
          </div>
        </form>
      </aside>
    </div>
  `;
}
