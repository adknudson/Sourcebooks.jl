import { h } from "preact";
import { useEffect, useState } from "preact/hooks";
import htm from "htm";
import { compatIsCustom, compatMode } from "../common/Imports.js";

const html = htm.bind(h);

/**
 * Version picker for one package. It reads the registry versions from the
 * server and sends one compat choice: a concrete version, a custom range,
 * Latest, or an explicit clear.
 *
 * @param {{
 *   name: string,
 *   request: (type: string, payload?: any) => Promise<any>,
 *   onChoose: (choice: { action: string, value?: string }) => Promise<any>,
 *   onAddRegistry?: (() => Promise<any>) | null,
 *   disabled?: boolean,
 * }} props
 */
export function PackageVersionControls({
  name,
  request,
  onChoose,
  onAddRegistry = null,
  disabled = false,
}) {
  const [data, setData] = useState(/** @type {any} */ (null));
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [reloadKey, setReloadKey] = useState(0);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [customOpen, setCustomOpen] = useState(false);
  const [customRange, setCustomRange] = useState("");

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setLoadError("");
    Promise.resolve()
      .then(() => request("package_versions", { name }))
      .then((reply) => {
        if (cancelled) return;
        setData(reply);
        setCustomRange(reply?.custom_compat ? reply.compat || "" : "");
      })
      .catch((err) => {
        if (!cancelled) setLoadError(err?.message || "Could not read package versions.");
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [name, request, reloadKey]);

  async function choose(action, value = "") {
    if (busy || disabled || data?.writable === false) return;
    setBusy(true);
    setError("");
    try {
      await onChoose({ action, value });
      setCustomOpen(false);
      setReloadKey((key) => key + 1);
    } catch (err) {
      setError(err?.message || "Could not change the package version.");
    } finally {
      setBusy(false);
    }
  }

  async function addRegistry() {
    if (!onAddRegistry || busy) return;
    setBusy(true);
    setError("");
    try {
      await onAddRegistry();
      setReloadKey((key) => key + 1);
    } catch (err) {
      setError(err?.message || "Could not add the General registry.");
    } finally {
      setBusy(false);
    }
  }

  if (loading) return html`<p class="muted sb-version-note">Loading versions…</p>`;
  if (loadError) {
    return html`<p class="sb-version-error" role="alert">${loadError}</p>`;
  }
  if (!data) return null;
  if (data.stdlib) {
    return html`<p class="sb-version-note">Standard library. No version picker.</p>`;
  }

  const readOnly = disabled || data.writable === false;
  const mode = compatMode(data.compat);
  const custom = compatIsCustom(data.compat);
  const entries = data.entries || [];
  const showUUID = entries.length > 1;
  const selectedVersion = mode === "exact" ? String(data.compat || "").trim().replace(/^=\\s*/, "") : "";

  return html`
    <div class="sb-version-picker">
      ${readOnly
        ? html`<p class="sb-version-note">The project files are read-only.</p>`
        : null}
      ${data.registry_installed === false
        ? html`
            <div class="sb-version-warning">
              <p>No package registry is installed.</p>
              ${onAddRegistry
                ? html`
                    <button type="button" class="secondary" disabled=${busy || readOnly}
                      onClick=${addRegistry}>Add General registry</button>
                  `
                : null}
            </div>
          `
        : null}

      <div class="sb-version-current">
        ${custom
          ? html`
              <p>Custom range: <code>${data.compat}</code></p>
              <button type="button" class="secondary" disabled=${busy || readOnly}
                onClick=${() => choose("clear")}>Clear custom range</button>
            `
          : mode === "exact"
            ? html`
                <p>Selected version: <code>${data.compat}</code></p>
                <button type="button" class="secondary" disabled=${busy || readOnly}
                  onClick=${() => choose("latest")}>Use latest</button>
              `
            : html`<p>Using the latest compatible version.</p>`}
      </div>

      ${entries.length === 0
        ? html`<p class="sb-version-note">No registry lists this package.</p>`
        : entries.map((entry) => html`
            <div class="sb-version-group" key=${`${entry.uuid}:${entry.registry}`}>
              ${showUUID
                ? html`
                    <p class="sb-version-uuid">
                      UUID <code>${entry.uuid}</code>
                      ${entry.registry ? ` (${entry.registry})` : ""}
                    </p>
                  `
                : null}
              <div class="sb-version-list" role="group" aria-label=${`Versions for ${name}`}>
                ${(entry.versions || []).map((version) => html`
                  <button
                    type="button"
                    key=${`${entry.uuid}:${version}`}
                    class="secondary sb-version-option ${selectedVersion === version ? "active" : ""}"
                    disabled=${busy || readOnly}
                    aria-pressed=${selectedVersion === version}
                    onClick=${() => choose("version", version)}
                  >${version}</button>
                `)}
              </div>
            </div>
          `)}

      ${!customOpen
        ? html`
            <button type="button" class="secondary sb-version-custom-toggle"
              disabled=${busy || readOnly}
              onClick=${() => setCustomOpen(true)}>Custom range…</button>
          `
        : html`
            <form class="sb-version-custom" onSubmit=${(event) => {
              event.preventDefault();
              choose("custom", customRange);
            }}>
              <label>
                Compat range
                <input
                  type="text"
                  value=${customRange}
                  placeholder="1.6"
                  disabled=${busy || readOnly}
                  onInput=${(event) => setCustomRange(event.currentTarget.value)}
                />
              </label>
              <div class="sb-version-custom-actions">
                <button type="button" class="secondary" disabled=${busy}
                  onClick=${() => setCustomOpen(false)}>Cancel</button>
                <button type="submit" disabled=${busy || readOnly}>Apply range</button>
              </div>
            </form>
          `}

      ${error ? html`<p class="sb-version-error" role="alert">${error}</p>` : null}
    </div>
  `;
}
