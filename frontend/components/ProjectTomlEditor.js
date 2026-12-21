import { h } from "preact";
import { useEffect, useLayoutEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import {
  Compartment,
  EditorState,
  EditorView,
  autocomplete,
  completionKeymap,
  defaultKeymap,
  drawSelection,
  highlightSpecialChars,
  history,
  historyKeymap,
  keymap,
  lineNumbers,
  placeholder,
} from "../imports/CodemirrorSetup.js";
import { isDarkTheme, subscribeTheme } from "../theme.js";

const html = htm.bind(h);

const PACKAGE_SECTIONS = new Set(["deps", "compat", "extras", "weakdeps", "sources"]);

function sectionAt(doc, pos) {
  const lines = doc.slice(0, pos).split("\n");
  for (let index = lines.length - 2; index >= 0; index -= 1) {
    const match = /^\s*\[([^\]]+)\]/.exec(lines[index]);
    if (match) return match[1].trim();
  }
  return "";
}

function projectTomlCompletionSource(request, loadPackages) {
  return async (ctx) => {
    const line = ctx.state.doc.lineAt(ctx.pos);
    const before = line.text.slice(0, ctx.pos - line.from);
    if (/^\s*\[/.test(before)) return null;
    const section = sectionAt(ctx.state.doc.toString(), ctx.pos);
    if (!PACKAGE_SECTIONS.has(section)) return null;

    const eq = before.indexOf("=");
    if (eq === -1) {
      const partial = /[A-Za-z0-9_]*$/.exec(before)[0];
      const data = await loadPackages().catch(() => null);
      if (!data) return null;
      const options = [];
      const seen = new Set();
      for (const entry of data.installed || []) {
        if (seen.has(entry.name)) continue;
        seen.add(entry.name);
        options.push({ label: entry.name, apply: entry.name, type: "package", detail: "installed" });
      }
      for (const name of data.available || []) {
        if (seen.has(name)) continue;
        seen.add(name);
        options.push({ label: name, apply: name, type: "package" });
      }
      return {
        from: ctx.pos - partial.length,
        to: ctx.pos,
        options: options.filter((option) => option.label.startsWith(partial)).slice(0, 200),
        validFor: /^[A-Za-z0-9_]*$/,
      };
    }
    if (section !== "compat") return null;
    const keyMatch = /^\s*([A-Za-z][A-Za-z0-9_]*)\s*=/.exec(before);
    if (!keyMatch) return null;
    let start = eq + 1;
    while (start < before.length && (before[start] === " " || before[start] === "\t")) start += 1;
    const quoted = before[start] === '"';
    if (quoted) start += 1;
    const partial = before.slice(start);
    if (partial.includes('"') || partial.includes(",")) return null;
    const prefix = partial.replace(/^=\s*/, "");
    let data = null;
    try {
      data = await request("package_versions", { name: keyMatch[1] });
    } catch {
      return null;
    }
    const seen = new Set();
    const options = [];
    for (const entry of data?.entries || []) {
      for (const version of entry.versions || []) {
        if (seen.has(version)) continue;
        seen.add(version);
        if (!version.startsWith(prefix)) continue;
        options.push({
          label: version,
          apply: quoted ? version : `"=${version}"`,
          type: "version",
          detail: entry.registry || "",
        });
      }
    }
    return {
      from: line.from + start,
      to: ctx.pos,
      options,
      validFor: /^[0-9.]*$/,
    };
  };
}

/**
 * Modal editor for the whole `Project.toml` file. Save validates the text,
 * checks the revision the dialog loaded, then resolves, instantiates, and
 * restarts the worker through the normal package job path.
 *
 * @param {{
 *   request: (type: string, payload?: any) => Promise<any>,
 *   runEnvironmentAction: (type: string, payload?: any) => Promise<any>,
 *   onClose: () => void,
 * }} props
 */
export function ProjectTomlEditor({ request, runEnvironmentAction, onClose }) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewRef = useRef(/** @type {EditorView | null} */ (null));
  const themeCompartmentRef = useRef(new Compartment());
  const [data, setData] = useState(/** @type {any} */ (null));
  const [loadKey, setLoadKey] = useState(0);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setLoadError("");
    setData(null);
    Promise.resolve()
      .then(() => request("read_project_toml"))
      .then((reply) => {
        if (cancelled) return;
        setData(reply);
        setError("");
      })
      .catch((err) => {
        if (!cancelled) setLoadError(err?.message || "Could not read Project.toml.");
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [request, loadKey]);

  useLayoutEffect(() => {
    const host = hostRef.current;
    if (!host || !data) return;
    let packages = null;
    const loadPackages = () => {
      if (packages === null) {
        packages = Promise.resolve()
          .then(() => request("list_packages"))
          .catch(() => null);
      }
      return packages;
    };
    const themeCompartment = themeCompartmentRef.current;
    const state = EditorState.create({
      doc: String(data.text ?? ""),
      extensions: [
        themeCompartment.of(EditorView.theme({}, { dark: isDarkTheme() })),
        lineNumbers(),
        history(),
        drawSelection(),
        highlightSpecialChars(),
        placeholder("[deps]\nTOML = \"...\""),
        EditorState.readOnly.of(!data.writable),
        autocomplete.autocompletion({
          override: [projectTomlCompletionSource(request, loadPackages)],
          defaultKeymap: false,
          maxRenderedOptions: 200,
        }),
        keymap.of([
          {
            key: "Mod-s",
            preventDefault: true,
            run: () => {
              saveRef.current?.();
              return true;
            },
          },
          ...completionKeymap,
          ...defaultKeymap,
          ...historyKeymap,
        ]),
      ],
    });
    const view = new EditorView({ state, parent: host });
    viewRef.current = view;
    const unsubscribeTheme = subscribeTheme(() => {
      view.dispatch({
        effects: themeCompartment.reconfigure(EditorView.theme({}, { dark: isDarkTheme() })),
      });
    });
    return () => {
      unsubscribeTheme();
      view.destroy();
      viewRef.current = null;
    };
  }, [data, loading, loadError, request]);

  async function save() {
    if (!data || !data.writable || saving) return;
    const text = viewRef.current?.state.doc.toString() ?? String(data.text ?? "");
    setSaving(true);
    setError("");
    try {
      await runEnvironmentAction("write_project_toml", {
        text,
        revision: data.revision,
      });
      onClose();
    } catch (err) {
      setError(err?.message || "Could not save Project.toml.");
    } finally {
      setSaving(false);
    }
  }
  const saveRef = useRef(save);
  saveRef.current = save;

  return html`
    <div class="sb-pkg-overlay" onClick=${() => {
      if (!saving) onClose();
    }}>
      <section
        class="sb-pkg-dialog sb-toml-dialog"
        role="dialog"
        aria-modal="true"
        aria-label="Edit Project.toml"
        onClick=${(event) => event.stopPropagation()}
      >
        <header class="sb-pkg-dialog-header">
          <h2>Project.toml</h2>
          <button type="button" class="secondary" aria-label="Close Project.toml editor"
            disabled=${saving} onClick=${onClose}>✕</button>
        </header>
        <div class="sb-toml-body">
          ${loading
            ? html`<p class="muted">Loading Project.toml…</p>`
            : loadError
              ? html`<p class="sb-version-error" role="alert">${loadError}</p>`
              : html`
                  ${data?.writable === false
                    ? html`<p class="sb-version-note">The project files are read-only.</p>`
                    : null}
                  <div class="sb-toml-editor" ref=${hostRef}></div>
                  ${error
                    ? html`
                        <div class="sb-version-error" role="alert">
                          <p>${error}</p>
                          <button type="button" class="secondary" disabled=${saving}
                            onClick=${() => setLoadKey((key) => key + 1)}>Reload from disk</button>
                        </div>
                      `
                    : null}
                `}
        </div>
        <footer class="sb-toml-footer">
          <button type="button" class="secondary" disabled=${saving || loading}
            onClick=${() => setLoadKey((key) => key + 1)}>Reload</button>
          <button type="button" class="secondary" disabled=${saving} onClick=${onClose}>Cancel</button>
          <button type="button" disabled=${saving || loading || !data?.writable}
            onClick=${save}>${saving ? "Applying…" : "Save and apply"}</button>
        </footer>
      </section>
    </div>
  `;
}
