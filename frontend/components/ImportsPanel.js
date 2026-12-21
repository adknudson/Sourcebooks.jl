import { h } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { ImportsEditor } from "./ImportsEditor.js";
import { PackageVersionControls } from "./PackageVersionControls.js";
import { ProcessPanel } from "./ProcessPanel.js";

const html = htm.bind(h);

const PROCESS_DEFAULT_HEIGHT = 192;
const PROCESS_MIN_HEIGHT = 96;
const PROCESS_MIN_CONTENT_HEIGHT = 96;
const PROCESS_RESIZER_HEIGHT = 6;
const PROCESS_HEIGHT_STEP = 16;

/**
 * Module import editor. The tool window and the narrow-screen drawer share it.
 * Apply installs missing packages, removes unused ones, and reruns the cells.
 * The package list below the editor opens the version picker, and the dialog
 * button edits the whole Project.toml file.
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
 *   pkg?: { label: string, status: string, lines: string[] },
 *   onCancel?: () => void,
 *   onExpand?: (() => void) | null,
 *   request?: (type: string, payload?: any) => Promise<any>,
 *   runEnvironmentAction?: (type: string, payload?: any) => Promise<any>,
 *   onEditProjectToml?: (() => void) | null,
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
  pkg = null,
  onCancel = null,
  onExpand = null,
  request,
  runEnvironmentAction,
  onEditProjectToml = null,
  onClose = null,
}) {
  const [packages, setPackages] = useState(/** @type {any} */ (null));
  const [packagesError, setPackagesError] = useState("");
  const [packagesLoading, setPackagesLoading] = useState(false);
  const [selectedPackage, setSelectedPackage] = useState(/** @type {any} */ (null));
  const [registryBusy, setRegistryBusy] = useState(false);
  const [registryError, setRegistryError] = useState("");
  const [processHeight, setProcessHeight] = useState(PROCESS_DEFAULT_HEIGHT);
  const panelRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const processRef = useRef(/** @type {HTMLElement | null} */ (null));
  const requestPackagesRef = useRef(requestPackages);
  requestPackagesRef.current = requestPackages;

  useEffect(() => {
    let cancelled = false;
    setPackagesLoading(true);
    setPackagesError("");
    Promise.resolve()
      .then(() => requestPackagesRef.current())
      .then((data) => {
        if (!cancelled) setPackages(data);
      })
      .catch((err) => {
        if (!cancelled) setPackagesError(err?.message || "Could not load packages.");
      })
      .finally(() => {
        if (!cancelled) setPackagesLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [statusRevision]);

  function apply() {
    if (!saving) onApply();
  }

  function submit(event) {
    event.preventDefault();
    apply();
  }

  const installed = packages?.installed || [];

  async function addRegistry() {
    if (!runEnvironmentAction || registryBusy) return;
    setRegistryBusy(true);
    setRegistryError("");
    try {
      await runEnvironmentAction("add_registry", {});
    } catch (err) {
      setRegistryError(err?.message || "Could not add the General registry.");
    } finally {
      setRegistryBusy(false);
    }
  }

  function clampProcessHeight(height) {
    const panel = panelRef.current;
    const max = panel
      ? Math.max(
          PROCESS_MIN_HEIGHT,
          panel.getBoundingClientRect().height - PROCESS_RESIZER_HEIGHT - PROCESS_MIN_CONTENT_HEIGHT,
        )
      : Number.POSITIVE_INFINITY;
    return Math.min(Math.max(height, PROCESS_MIN_HEIGHT), max);
  }

  function beginProcessResize(event) {
    if (event.button !== 0) return;
    event.preventDefault();
    event.currentTarget.setPointerCapture?.(event.pointerId);
    const startY = event.clientY;
    const startHeight = processRef.current?.getBoundingClientRect().height ?? processHeight;
    const onMove = (/** @type {PointerEvent} */ moveEvent) => {
      setProcessHeight(clampProcessHeight(startHeight + startY - moveEvent.clientY));
    };
    const onUp = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onUp);
    };
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onUp);
  }

  function handleProcessResizeKey(event) {
    if (event.key === "ArrowUp") {
      event.preventDefault();
      setProcessHeight((height) => clampProcessHeight(height + PROCESS_HEIGHT_STEP));
    } else if (event.key === "ArrowDown") {
      event.preventDefault();
      setProcessHeight((height) => clampProcessHeight(height - PROCESS_HEIGHT_STEP));
    }
  }

  return html`
    <div class="sb-imports-panel" ref=${panelRef}>
      <div class="sb-imports-scroll">
        <div class="sb-tool-intro">
          ${onClose
            ? html`
                <div class="sb-imports-header-actions">
                  <button type="button" class="secondary sb-close-btn" onClick=${onClose} aria-label="Close">
                    ✕
                  </button>
                </div>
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

        <section class="sb-package-list" aria-label="Installed packages">
          <h3>Packages</h3>
          ${packages?.registry_installed === false
            ? html`
                <div class="sb-version-warning">
                  <p>No package registry is installed.</p>
                  ${runEnvironmentAction
                    ? html`
                        <button type="button" class="secondary" disabled=${registryBusy || saving}
                          onClick=${addRegistry}>Add General registry</button>
                      `
                    : null}
                </div>
              `
            : null}
          ${registryError
            ? html`<p class="sb-version-error" role="alert">${registryError}</p>`
            : null}
          ${packages?.writable === false
            ? html`<p class="sb-version-note">The project files are read-only.</p>`
            : null}
          ${packagesLoading && !packages
            ? html`<p class="muted">Loading packages…</p>`
            : packagesError
              ? html`<p class="sb-version-error" role="alert">${packagesError}</p>`
              : installed.length === 0
                ? html`<p class="muted">No packages are installed yet.</p>`
                : html`
                    <div class="sb-package-rows">
                      ${installed.map((entry) => html`
                        <div class="sb-package-row" key=${entry.name}>
                          <div class="sb-package-row-text">
                            <strong>${entry.name}</strong>
                            <span class="muted">${entry.stdlib ? "stdlib" : entry.version ? `v${entry.version}` : ""}</span>
                            <small class="muted">
                              ${entry.stdlib
                                ? "Standard library"
                                : entry.custom_compat
                                  ? `Custom range ${entry.compat}`
                                  : entry.compat
                                    ? `Compat ${entry.compat}`
                                    : "Latest compatible version"}
                            </small>
                          </div>
                          ${entry.stdlib
                            ? html`<span class="sb-version-stdlib">stdlib</span>`
                            : html`
                                <button type="button" class="secondary"
                                  disabled=${!request || !runEnvironmentAction || packages?.writable === false}
                                  onClick=${() => setSelectedPackage(entry)}>Version…</button>
                              `}
                        </div>
                      `)}
                    </div>
                  `}
        </section>

        ${onEditProjectToml
          ? html`
              <div class="sb-imports-footer">
                <button type="button" class="sb-subtle-action"
                  disabled=${saving || packages?.writable === false}
                  onClick=${onEditProjectToml}>Edit Project.toml</button>
              </div>
            `
          : null}
      </div>

      ${pkg && onCancel
        ? html`
            <div
              class="sb-imports-resizer"
              role="separator"
              aria-orientation="horizontal"
              aria-label="Resize package output"
              tabIndex=${0}
              onPointerDown=${beginProcessResize}
              onKeyDown=${handleProcessResizeKey}
            ></div>
            <section
              class="sb-imports-process"
              aria-label="Package output"
              ref=${processRef}
              style=${`height: ${Math.round(processHeight)}px;`}
            >
              <${ProcessPanel}
                pkg=${pkg}
                onCancel=${onCancel}
                onExpand=${onExpand}
              />
            </section>
          `
        : null}

      ${selectedPackage && request && runEnvironmentAction
        ? html`
            <div class="sb-pkg-overlay" onClick=${() => setSelectedPackage(null)}>
              <section
                class="sb-pkg-dialog sb-version-dialog"
                role="dialog"
                aria-modal="true"
                aria-label=${`Choose version for ${selectedPackage.name}`}
                onClick=${(event) => event.stopPropagation()}
              >
                <header class="sb-pkg-dialog-header">
                  <h2>${selectedPackage.name}</h2>
                  <button type="button" class="secondary"
                    aria-label="Close version picker"
                    onClick=${() => setSelectedPackage(null)}>✕</button>
                </header>
                <div class="sb-version-dialog-body">
                  <${PackageVersionControls}
                    name=${selectedPackage.name}
                    request=${request}
                    onAddRegistry=${() => runEnvironmentAction("add_registry", {})}
                    onChoose=${async (choice) => {
                      await runEnvironmentAction("set_package_compat", {
                        name: selectedPackage.name,
                        action: choice.action,
                        value: choice.value || "",
                      });
                      setSelectedPackage(null);
                    }}
                  />
                </div>
              </section>
            </div>
          `
        : null}
    </div>
  `;
}
