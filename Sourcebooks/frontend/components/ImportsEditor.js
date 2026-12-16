import { h } from "preact";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import {
  Compartment,
  Decoration,
  EditorState,
  EditorView,
  StateEffect,
  StateField,
  Transaction,
  ViewPlugin,
  WidgetType,
  autocomplete,
  completionKeymap,
  defaultKeymap,
  drawSelection,
  highlightSpecialChars,
  history,
  historyKeymap,
  julia,
  keymap,
  lineNumbers,
  placeholder,
} from "../imports/CodemirrorPlutoSetup.js";
import { importNameRanges, importStatusMap, markFor } from "../common/Imports.js";
import { positionPopover } from "../common/Popover.js";
import { isDarkTheme, subscribeTheme } from "../theme.js";
import { PackageVersionControls } from "./PackageVersionControls.js";

const html = htm.bind(h);

const IMPORT_STATEMENT = /(?:^|\s)(?:using|import)\s+[^;\n]*$/;
const STATUS_DEBOUNCE_MS = 250;
const GLYPHS = { check: "✓", cloud: "☁", error: "⚠" };

/**
 * Complete package names from the project environment and the registry. The
 * icon type tells the user whether the package is installed already.
 *
 * @param {() => Promise<{ installed: Array<{ name: string, version: string }>, available: string[] } | null>} loadPackages
 */
function packageCompletionSource(loadPackages) {
  return async (ctx) => {
    const line = ctx.state.doc.lineAt(ctx.pos);
    const before = line.text.slice(0, ctx.pos - line.from);
    if (!IMPORT_STATEMENT.test(before)) return null;
    const partial = /[A-Za-z0-9_]*$/.exec(before)[0];
    const data = await loadPackages();
    if (!data) return null;

    const options = [];
    for (const entry of data.installed || []) {
      options.push({
        label: entry.name,
        apply: entry.name,
        type: "package-installed",
        detail: entry.version ? `v${entry.version}` : "installed",
        boost: 2,
      });
    }
    const known = new Set(options.map((option) => option.label));
    for (const name of data.available || []) {
      known.add(name);
      options.push({
        label: name,
        apply: name,
        type: "package-available",
        detail: "will be installed",
      });
    }
    const matching = partial
      ? options.filter((option) => option.label.startsWith(partial))
      : options;
    if (partial && matching.length === 0 && !known.has(partial)) {
      matching.push({
        label: partial,
        apply: partial,
        type: "package-missing",
        detail: "not found",
        boost: -1,
      });
    }
    return {
      from: ctx.pos - partial.length,
      to: ctx.pos,
      options: matching,
      validFor: /^[A-Za-z0-9_]*$/,
    };
  };
}

const setImportStatus = StateEffect.define();

const importStatusField = StateField.define({
  create: () => new Map(),
  update(statuses, transaction) {
    for (const effect of transaction.effects) {
      if (effect.is(setImportStatus)) return effect.value;
    }
    return statuses;
  },
});

class ImportMarkWidget extends WidgetType {
  constructor(name, entry) {
    super();
    this.name = name;
    this.entry = entry;
  }

  eq(other) {
    return other.name === this.name && other.entry?.status === this.entry?.status;
  }

  toDOM(view) {
    const mark = markFor(this.entry?.status);
    const span = document.createElement("span");
    span.className = `sb-import-mark ${mark.tone}`;
    span.dataset.package = this.name;
    span.setAttribute("role", "img");
    span.setAttribute("aria-label", `${this.name}: ${mark.label}`);
    span.title = mark.label;
    span.textContent = GLYPHS[mark.icon] || GLYPHS.error;
    span.addEventListener("mousedown", (event) => event.preventDefault());
    span.addEventListener("click", (event) => {
      event.preventDefault();
      event.stopPropagation();
      view.dom.dispatchEvent(new CustomEvent("sb-import-mark", {
        detail: { name: this.name, anchor: span },
        bubbles: true,
      }));
    });
    return span;
  }

  ignoreEvent() {
    return true;
  }
}

function buildImportMarks(view) {
  const statuses = view.state.field(importStatusField);
  const ranges = [];
  for (const range of importNameRanges(view.state.doc.toString())) {
    const entry = statuses.get(range.name);
    if (!entry) continue;
    ranges.push(Decoration.widget({
      widget: new ImportMarkWidget(range.name, entry),
      side: 1,
    }).range(range.to));
  }
  return Decoration.set(ranges, true);
}

const importMarkPlugin = ViewPlugin.fromClass(
  class {
    constructor(view) {
      this.decorations = buildImportMarks(view);
    }

    update(update) {
      const statusChanged =
        update.state.field(importStatusField) !== update.startState.field(importStatusField);
      if (update.docChanged || statusChanged) {
        this.decorations = buildImportMarks(update.view);
      }
    }
  },
  { decorations: (plugin) => plugin.decorations },
);

/**
 * CodeMirror editor for the shared module imports. A status mark follows each
 * package name, and the mark opens a popup for a package that Apply will
 * install or that no registry lists.
 *
 * @param {{
 *   value: string,
 *   onChange: (text: string) => void,
 *   requestPackages: () => Promise<any>,
 *   requestStatus?: (text: string) => Promise<any>,
 *   statusRevision?: string,
 *   request?: (type: string, payload?: any) => Promise<any>,
 *   runEnvironmentAction?: (type: string, payload?: any) => Promise<any>,
 *   onSave?: () => void,
 * }} props
 */
export function ImportsEditor({
  value,
  onChange,
  requestPackages,
  requestStatus,
  statusRevision,
  request,
  runEnvironmentAction,
  onSave,
}) {
  const hostRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewRef = useRef(/** @type {EditorView | null} */ (null));
  const themeCompartmentRef = useRef(new Compartment());
  const syncingRef = useRef(false);
  const onChangeRef = useRef(onChange);
  const requestPackagesRef = useRef(requestPackages);
  const requestStatusRef = useRef(requestStatus);
  const onSaveRef = useRef(onSave);
  const statusTimerRef = useRef(0);
  const statusRequestRef = useRef(0);
  const menuRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const [popup, setPopup] = useState(/** @type {any} */ (null));
  onChangeRef.current = onChange;
  requestPackagesRef.current = requestPackages;
  requestStatusRef.current = requestStatus;
  onSaveRef.current = onSave;

  const scheduleStatus = useCallback(() => {
    const ticket = ++statusRequestRef.current;
    clearTimeout(statusTimerRef.current);
    if (!requestStatusRef.current) return;
    statusTimerRef.current = setTimeout(() => {
      const view = viewRef.current;
      if (!view) return;
      const text = view.state.doc.toString();
      Promise.resolve()
        .then(() => requestStatusRef.current?.(text))
        .then((entries) => {
          if (viewRef.current !== view || ticket !== statusRequestRef.current) return;
          setPopup(null);
          view.dispatch({ effects: setImportStatus.of(importStatusMap(entries)) });
        })
        .catch(() => {});
    }, STATUS_DEBOUNCE_MS);
  }, []);

  useLayoutEffect(() => {
    const host = hostRef.current;
    if (!host) return;
    const themeCompartment = themeCompartmentRef.current;

    let packages = null;
    const loadPackages = () => {
      if (packages === null) {
        packages = Promise.resolve()
          .then(() => requestPackagesRef.current())
          .catch(() => null);
      }
      return packages;
    };

    const state = EditorState.create({
      doc: value,
      extensions: [
        themeCompartment.of(EditorView.theme({}, { dark: isDarkTheme() })),
        julia(),
        lineNumbers(),
        history(),
        drawSelection(),
        highlightSpecialChars(),
        placeholder("using TOML\nusing Dates"),
        autocomplete.autocompletion({
          override: [packageCompletionSource(loadPackages)],
          defaultKeymap: false,
          maxRenderedOptions: 200,
        }),
        keymap.of([
          {
            key: "Mod-s",
            preventDefault: true,
            run: () => {
              onSaveRef.current?.();
              return true;
            },
          },
          ...completionKeymap,
          ...defaultKeymap,
          ...historyKeymap,
        ]),
        importStatusField,
        importMarkPlugin,
        EditorView.updateListener.of((update) => {
          if (update.docChanged && !syncingRef.current) {
            setPopup(null);
            onChangeRef.current(update.state.doc.toString());
            scheduleStatus();
          }
        }),
      ],
    });

    const view = new EditorView({ state, parent: host });
    viewRef.current = view;
    const onMark = (event) => {
      const { name, anchor } = event.detail || {};
      const entry = view.state.field(importStatusField).get(name);
      if (entry) {
        setPopup({ name, entry, anchor });
      }
    };
    host.addEventListener("sb-import-mark", onMark);
    const unsubscribeTheme = subscribeTheme(() => {
      view.dispatch({
        effects: themeCompartment.reconfigure(EditorView.theme({}, { dark: isDarkTheme() })),
      });
    });

    return () => {
      clearTimeout(statusTimerRef.current);
      host.removeEventListener("sb-import-mark", onMark);
      unsubscribeTheme();
      view.destroy();
      viewRef.current = null;
    };
  }, []);

  useEffect(() => {
    const view = viewRef.current;
    if (!view) return;
    const current = view.state.doc.toString();
    if (current === value) return;
    syncingRef.current = true;
    try {
      view.dispatch({
        changes: { from: 0, to: view.state.doc.length, insert: value },
        annotations: Transaction.addToHistory.of(false),
      });
    } finally {
      syncingRef.current = false;
    }
    setPopup(null);
    scheduleStatus();
  }, [value, scheduleStatus]);

  useEffect(() => {
    scheduleStatus();
  }, [scheduleStatus, statusRevision]);

  useLayoutEffect(() => {
    if (!popup || !menuRef.current) return;
    const menu = menuRef.current;
    const update = () => {
      if (popup.anchor.isConnected) positionPopover(popup.anchor, menu, "start");
      else setPopup(null);
    };
    update();
    window.addEventListener("resize", update);
    window.addEventListener("scroll", update, true);
    return () => {
      window.removeEventListener("resize", update);
      window.removeEventListener("scroll", update, true);
    };
  }, [popup]);

  useEffect(() => {
    if (!popup) return;
    const close = (event) => {
      if (menuRef.current?.contains(event.target)) return;
      if (event.target instanceof Element && event.target.closest(".sb-import-mark")) return;
      setPopup(null);
    };
    const onKey = (event) => {
      if (event.key === "Escape") setPopup(null);
    };
    window.addEventListener("mousedown", close);
    window.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("mousedown", close);
      window.removeEventListener("keydown", onKey);
    };
  }, [popup]);

  return html`
    <div class="sb-cm-host sb-imports-editor" ref=${hostRef}></div>
    ${popup
      ? html`
          <div
            class="sb-popover-menu sb-import-popover"
            ref=${menuRef}
            role="dialog"
            aria-label=${`Package ${popup.name}`}
          >
            <strong class="sb-import-popover-name">${popup.name}</strong>
            ${popup.entry.status === "installed"
              ? popup.entry.stdlib
                ? html`<p>Standard library. No version picker.</p>`
                : request && runEnvironmentAction
                  ? html`
                      <${PackageVersionControls}
                        name=${popup.name}
                        request=${request}
                        onAddRegistry=${() => runEnvironmentAction("add_registry", {})}
                        onChoose=${async (choice) => {
                          await runEnvironmentAction("set_package_compat", {
                            name: popup.name,
                            action: choice.action,
                            value: choice.value || "",
                          });
                          setPopup(null);
                        }}
                      />
                    `
                  : null
              : popup.entry.status === "stdlib"
                ? html`<p>Standard library. No version picker.</p>`
                : popup.entry.status === "missing"
                  ? html`
                      <p>
                        Apply installs a compatible version.
                        ${popup.entry.version ? ` Latest registered version: ${popup.entry.version}.` : ""}
                      </p>
                      ${popup.entry.repo
                        ? html`
                            <a href=${popup.entry.repo} target="_blank" rel="noreferrer">
                              Open repository
                            </a>
                          `
                        : null}
                    `
                  : html`
                      <p>No registry lists this package. Check the spelling.</p>
                    `}
          </div>
        `
      : null}
  `;
}
