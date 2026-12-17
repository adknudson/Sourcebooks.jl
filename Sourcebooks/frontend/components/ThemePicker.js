import { h } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { usePopoverPosition } from "../common/Popover.js";
import {
  getThemePayload,
  importThemeFile,
  initTheme,
  setThemeSelection,
  subscribeTheme,
} from "../theme.js";

const html = htm.bind(h);

function themeLabel(payload) {
  if (!payload) return "Theme";
  if (payload.mode === "system") return "Follow system";
  const match = (payload.builtins || []).find((entry) => entry.id === payload.mode);
  return match?.label || payload.mode;
}

/**
 * Theme menu for the launcher and the editor. Choosing an option persists it
 * and applies the server's answer without a reload.
 *
 * @param {{
 *   buttonClass?: string,
 *   align?: "start" | "end",
 * }} props
 */
export function ThemePicker({ buttonClass = "secondary", align = "end" } = {}) {
  const [payload, setPayload] = useState(() => getThemePayload());
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const rootRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const menuRef = usePopoverPosition(open, align, "theme-picker");

  useEffect(() => {
    const unsubscribe = subscribeTheme((dark, next) => setPayload(next));
    return () => {
      unsubscribe();
    };
  }, []);

  useEffect(() => {
    if (!open) return;
    const onOutside = (/** @type {MouseEvent} */ event) => {
      const target = /** @type {Node} */ (event.target);
      if (rootRef.current && !rootRef.current.contains(target)) {
        setOpen(false);
      }
    };
    const onKey = (/** @type {KeyboardEvent} */ event) => {
      if (event.key === "Escape") setOpen(false);
    };
    document.addEventListener("mousedown", onOutside);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onOutside);
      document.removeEventListener("keydown", onKey);
    };
  }, [open]);

  useEffect(() => {
    if (!open) return;
    const frame = requestAnimationFrame(() => {
      menuRef.current?.querySelector("button")?.focus();
    });
    return () => cancelAnimationFrame(frame);
  }, [open, menuRef]);

  async function choose(selection) {
    if (busy) return;
    setBusy(selection);
    setError("");
    try {
      await setThemeSelection(selection);
    } catch (err) {
      setError(err?.message || "Could not change the theme.");
    } finally {
      setBusy("");
    }
  }

  async function importFile(/** @type {Event} */ event) {
    const input = /** @type {HTMLInputElement} */ (event.currentTarget);
    const file = input.files?.[0];
    input.value = "";
    if (!file) return;
    setBusy("import");
    setError("");
    try {
      await importThemeFile(file.name, await file.text());
    } catch (err) {
      setError(err?.message || "Could not import the theme.");
    } finally {
      setBusy("");
    }
  }

  async function retry() {
    setBusy("retry");
    setError("");
    try {
      await initTheme();
    } finally {
      setBusy("");
      setPayload(getThemePayload());
    }
  }

  const mode = payload?.mode ?? null;
  const builtins = payload?.builtins || [];
  const darkBuiltins = builtins.filter((entry) => entry.type === "dark");
  const lightBuiltins = builtins.filter((entry) => entry.type !== "dark");
  const imported = payload?.imported || [];
  const label = themeLabel(payload);

  const builtinOption = (entry) => html`
    <button
      type="button"
      key=${entry.id}
      role="menuitemradio"
      aria-checked=${mode === entry.id}
      class="theme-option"
      disabled=${busy !== ""}
      onClick=${() => choose(entry.id)}
    >
      <span>${entry.label}</span>
      <span class="theme-check" aria-hidden="true">${mode === entry.id ? "✓" : ""}</span>
    </button>
  `;

  return html`
    <div class="theme-picker" ref=${rootRef}>
      <button
        type="button"
        class=${buttonClass}
        aria-haspopup="menu"
        aria-expanded=${open}
        title=${`Color theme: ${label}`}
        onClick=${() => setOpen(!open)}
      >
        Theme
      </button>
      ${open
        ? html`
            <div class="theme-menu" ref=${menuRef} role="menu" aria-label="Color theme">
              <div class="theme-menu-label">Color theme</div>
              <button
                type="button"
                role="menuitemradio"
                aria-checked=${mode === "system"}
                class="theme-option"
                disabled=${busy !== ""}
                onClick=${() => choose("system")}
              >
                <span>Follow system</span>
                <span class="theme-check" aria-hidden="true">${mode === "system" ? "✓" : ""}</span>
              </button>
              ${builtins.length
                ? html`<div class="theme-menu-divider"></div>`
                : null}
              ${darkBuiltins.map(builtinOption)}
              ${darkBuiltins.length && lightBuiltins.length
                ? html`<div class="theme-menu-divider"></div>`
                : null}
              ${lightBuiltins.map(builtinOption)}

              ${imported.length
                ? html`
                    <div class="theme-menu-divider"></div>
                    <div class="theme-menu-label">Imported</div>
                    ${imported.map((name) => html`
                      <button
                        type="button"
                        key=${name}
                        role="menuitemradio"
                        aria-checked=${mode === name}
                        class="theme-option"
                        title=${name}
                        disabled=${busy !== ""}
                        onClick=${() => choose(name)}
                      >
                        <span class="theme-option-name">${name}</span>
                        <span class="theme-check" aria-hidden="true">${mode === name ? "✓" : ""}</span>
                      </button>
                    `)}
                  `
                : null}

              <div class="theme-menu-divider"></div>
              <label class="theme-import">
                Open theme file…
                <input
                  type="file"
                  accept=".json,application/json"
                  disabled=${busy !== ""}
                  onChange=${importFile}
                />
              </label>

              ${busy
                ? html`<p class="theme-status">${busy === "import" ? "Importing theme…" : "Applying theme…"}</p>`
                : null}
              ${payload?.error
                ? html`<div class="theme-error">${payload.error}</div>`
                : null}
              ${error ? html`<div class="theme-error">${error}</div>` : null}
              ${payload === null && !busy
                ? html`
                    <div class="theme-error">
                      Could not load the theme list.
                      <button type="button" class="theme-retry" onClick=${retry}>Retry</button>
                    </div>
                  `
                : null}
            </div>
          `
        : null}
    </div>
  `;
}
