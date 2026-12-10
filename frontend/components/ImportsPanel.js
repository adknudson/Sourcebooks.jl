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
 *   onPackage: (op: "instantiate" | "resolve" | "update" | "add", names?: string[]) => void,
 *   onShowProcess: () => void,
 *   packageStatus: string,
 *   packageLabel: string,
 *   onClose?: (() => void) | null,
 * }} props
 */
export function ImportsPanel({
  imports,
  importError,
  saving,
  onApply,
  requestPackages,
  onPackage,
  onShowProcess,
  packageStatus = "idle",
  packageLabel = "",
  onClose = null,
}) {
  const importText = (imports || []).join("\n");
  const [draft, setDraft] = useState(importText);
  const [localError, setLocalError] = useState("");
  const [packageName, setPackageName] = useState("");
  const [packageError, setPackageError] = useState("");
  const packageBusy = packageStatus === "running";
  const packageValid = /^[A-Za-z][A-Za-z0-9_]*$/.test(packageName.trim());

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

  function addPackage(event) {
    event.preventDefault();
    const name = packageName.trim();
    if (!/^[A-Za-z][A-Za-z0-9_]*$/.test(name)) {
      setPackageError("Enter one package name, such as DataFrames.");
      return;
    }
    setPackageError("");
    onPackage("add", [name]);
    setPackageName("");
  }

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

      <section class="sb-package-actions" aria-labelledby="sb-package-actions-title">
        <div class="sb-tool-intro">
          <h3 id="sb-package-actions-title">Packages</h3>
          <span class="sb-process-status ${packageStatus}" role="status">
            ${packageStatus === "idle" ? "" : packageStatus}
          </span>
        </div>
        <div class="sb-package-buttons">
          <button type="button" class="secondary" disabled=${packageBusy}
            onClick=${() => onPackage("instantiate")}>Instantiate</button>
          <button type="button" class="secondary" disabled=${packageBusy}
            onClick=${() => onPackage("resolve")}>Resolve</button>
          <button type="button" class="secondary" disabled=${packageBusy}
            onClick=${() => onPackage("update")}>Update all</button>
          <button type="button" class="secondary" onClick=${onShowProcess}>Show output</button>
        </div>
        <form class="sb-package-add" onSubmit=${addPackage}>
          <input type="text" aria-label="Add package" placeholder="Add package…"
            value=${packageName} onInput=${(event) => setPackageName(event.currentTarget.value)} />
          <button type="submit" disabled=${packageBusy || !packageValid}>Add</button>
        </form>
        <p class="hint">
          Adding writes <code>Project.toml</code>. Add the matching <code>using</code> line above to load it.
        </p>
        ${packageBusy
          ? html`<p class="hint">${packageLabel || "Package operation"} is running. Follow it in the Process pane.</p>`
          : null}
        ${packageError ? html`<p class="sb-docs-error">${packageError}</p>` : null}
      </section>
    </div>
  `;
}
