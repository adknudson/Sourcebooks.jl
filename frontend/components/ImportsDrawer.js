import { h } from "preact";
import { useEffect } from "preact/hooks";
import htm from "htm";
import { ImportsPanel } from "./ImportsPanel.js";

const html = htm.bind(h);

/**
 * Narrow-screen drawer wrapper around the shared imports editor.
 *
 * @param {{
 *   open: boolean,
 *   draft: string,
 *   onChange: (text: string) => void,
 *   applyError: string,
 *   importError: string | null,
 *   saving: boolean,
 *   onApply: () => Promise<void>,
 *   requestPackages: () => Promise<any>,
 *   requestStatus?: (text: string) => Promise<any>,
 *   statusRevision?: string,
 *   onClose: () => void,
 * }} props
 */
export function ImportsDrawer({ open, onClose, ...panelProps }) {
  useEffect(() => {
    if (!open) return;
    const onKey = (/** @type {KeyboardEvent} */ event) => {
      if (event.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, onClose]);

  if (!open) return null;

  return html`
    <div class="sb-drawer-backdrop" onClick=${onClose}>
      <aside
        class="sb-drawer"
        role="dialog"
        aria-label="Module imports"
        onClick=${(event) => event.stopPropagation()}
      >
        <div class="sb-drawer-header">
          <h2>Module imports</h2>
        </div>
        <${ImportsPanel} ...${panelProps} onClose=${onClose} />
      </aside>
    </div>
  `;
}
