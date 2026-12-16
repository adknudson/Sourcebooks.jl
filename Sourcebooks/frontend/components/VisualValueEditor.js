import { h } from "preact";
import { useEffect, useLayoutEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { positionPopover } from "../common/Popover.js";
import {
  moveListItem,
  parseDictRows,
  parseScalar,
  parseVectorRows,
  scalarText,
} from "../common/ValueEdit.js";

const html = htm.bind(h);

let nextRowId = 1;

function emptyFieldValue(kind) {
  return kind === "bool" ? false : "";
}

function ScalarField({
  kind,
  value,
  onChange,
  invalid = false,
  label = "",
  placeholder = "",
  bare = false,
}) {
  if (kind === "bool") {
    if (bare) {
      return html`
        <input type="checkbox" class="sb-value-grid-checkbox"
          checked=${Boolean(value)} aria-label=${label || "Value"}
          onChange=${(event) => onChange(event.currentTarget.checked)} />
      `;
    }
    return html`
      <label class="sb-value-checkbox">
        <input type="checkbox" checked=${Boolean(value)}
          onChange=${(event) => onChange(event.currentTarget.checked)} />
        <span>${label || "Value"}</span>
      </label>
    `;
  }
  const inputType = kind === "integer" || kind === "float" ? "number" : "text";
  const step = kind === "integer" ? "1" : kind === "float" ? "any" : null;
  if (bare) {
    return html`
      <input
        class="sb-value-grid-input"
        type=${inputType}
        step=${step ?? undefined}
        value=${value ?? ""}
        placeholder=${placeholder}
        aria-label=${label || undefined}
        aria-invalid=${invalid ? "true" : undefined}
        onInput=${(event) => onChange(event.currentTarget.value)}
      />
    `;
  }
  return html`
    <label class="sb-value-field">
      ${label ? html`<span class="sb-value-label">${label}</span>` : null}
      <input
        type=${inputType}
        step=${step ?? undefined}
        value=${value ?? ""}
        placeholder=${placeholder}
        aria-invalid=${invalid ? "true" : undefined}
        onInput=${(event) => onChange(event.currentTarget.value)}
      />
    </label>
  `;
}

/**
 * Edit one eligible bound value in place. Scalars use a popover and
 * vectors or dictionaries use a modal.
 *
 * @param {{
 *   target: { name: string, kind: string, anchor: Element | null },
 *   request: (type: string, payload?: any) => Promise<any>,
 *   sendAction: (type: string, payload?: any, options?: any) => Promise<any>,
 *   onClose: () => void,
 * }} props
 */
export function VisualValueEditor({ target, request, sendAction, onClose }) {
  const modal = target.kind !== "scalar";
  const formRef = useRef(/** @type {HTMLFormElement | null} */ (null));
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [data, setData] = useState(/** @type {any} */ (null));
  const [scalarValue, setScalarValue] = useState(/** @type {any} */ (""));
  const [scalarError, setScalarError] = useState("");
  const [items, setItems] = useState(/** @type {{ id: number, value: any }[]} */ ([]));
  const [dictRows, setDictRows] = useState(
    /** @type {{ id: number, key: any, value: any }[]} */ ([]),
  );
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState("");
  const [dragIndex, setDragIndex] = useState(/** @type {number | null} */ (null));
  const [dragOverIndex, setDragOverIndex] = useState(/** @type {number | null} */ (null));

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setLoadError("");
    setSaveError("");
    setScalarError("");
    setData(null);
    setItems([]);
    setDictRows([]);
    request("visual_edit_data", { name: target.name })
      .then((payload) => {
        if (cancelled) return;
        setData(payload);
        if (payload.editor_kind === "scalar") {
          setScalarValue(scalarText(payload.scalar_kind, payload.value));
        } else if (payload.editor_kind === "vector") {
          setItems((payload.items ?? []).map((value) => ({
            id: nextRowId++,
            value: scalarText(payload.element_kind, value),
          })));
        } else if (payload.editor_kind === "dict") {
          setDictRows((payload.entries ?? []).map(([key, value]) => ({
            id: nextRowId++,
            key: scalarText(payload.key_kind, key),
            value: scalarText(payload.value_kind, value),
          })));
        }
        setLoading(false);
      })
      .catch((error) => {
        if (cancelled) return;
        setLoadError(error?.message || "Could not load this value.");
        setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [target.name, request]);

  useLayoutEffect(() => {
    if (modal) return;
    const form = formRef.current;
    if (!form) return;
    const anchor = target.anchor;
    if (!anchor) {
      form.style.position = "fixed";
      form.style.left = "50%";
      form.style.top = "20vh";
      form.style.visibility = "visible";
      return;
    }
    const update = () => positionPopover(anchor, form, "start");
    update();
    window.addEventListener("resize", update);
    window.addEventListener("scroll", update, true);
    return () => {
      window.removeEventListener("resize", update);
      window.removeEventListener("scroll", update, true);
    };
  }, [modal, target, loading, data]);

  useEffect(() => {
    const onKeyDown = (event) => {
      if (event.key === "Escape" && !saving) {
        event.stopPropagation();
        onClose();
      }
    };
    document.addEventListener("keydown", onKeyDown);
    return () => document.removeEventListener("keydown", onKeyDown);
  }, [onClose, saving]);

  useEffect(() => {
    if (modal) return;
    const onPointerDown = (event) => {
      const form = formRef.current;
      const anchor = target.anchor;
      if (!form || !anchor) return;
      if (form.contains(event.target) || anchor.contains(event.target)) return;
      if (!saving) onClose();
    };
    document.addEventListener("mousedown", onPointerDown);
    return () => document.removeEventListener("mousedown", onPointerDown);
  }, [modal, target, saving, onClose]);

  const vectorCheck = data?.editor_kind === "vector"
    ? parseVectorRows(data.element_kind, items.map((item) => item.value))
    : null;
  const dictCheck = data?.editor_kind === "dict"
    ? parseDictRows(data.key_kind, data.value_kind, dictRows)
    : null;

  const updateItem = (index, value) => {
    setItems((current) => current.map((item, position) =>
      position === index ? { ...item, value } : item));
  };

  const moveItem = (index, delta) => {
    setItems((current) => moveListItem(current, index, index + delta));
  };

  const handleDragStart = (event, index) => {
    setDragIndex(index);
    setDragOverIndex(index);
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("text/plain", String(index));
  };

  const handleDragOver = (event, index) => {
    if (dragIndex === null) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = "move";
    if (dragOverIndex !== index) setDragOverIndex(index);
  };

  const handleDrop = (event, index) => {
    if (dragIndex === null) return;
    event.preventDefault();
    setItems((current) => moveListItem(current, dragIndex, index));
    setDragIndex(null);
    setDragOverIndex(null);
  };

  const handleDragEnd = () => {
    setDragIndex(null);
    setDragOverIndex(null);
  };

  const updateDictRow = (index, field, value) => {
    setDictRows((current) => current.map((row, position) =>
      position === index ? { ...row, [field]: value } : row));
  };

  const handleSubmit = async (event) => {
    event.preventDefault();
    if (!data || saving) return;
    let payloadValue;
    if (data.editor_kind === "scalar") {
      const parsed = parseScalar(data.scalar_kind, scalarValue);
      if (!parsed.ok) {
        setScalarError(parsed.error || "Enter a valid value.");
        return;
      }
      setScalarError("");
      payloadValue = parsed.value;
    } else if (data.editor_kind === "vector") {
      if (!vectorCheck?.ok) return;
      payloadValue = vectorCheck.value;
    } else if (data.editor_kind === "dict") {
      if (!dictCheck?.ok) return;
      payloadValue = dictCheck.value;
    } else {
      return;
    }
    setSaving(true);
    setSaveError("");
    try {
      await sendAction("update_visual_value",
        { name: data.name, value: payloadValue }, { quiet: true });
      onClose();
    } catch (error) {
      setSaveError(error?.message || "Could not save this value.");
    } finally {
      setSaving(false);
    }
  };

  const scalarFields = data?.editor_kind === "scalar" ? html`
    <${ScalarField}
      kind=${data.scalar_kind}
      value=${scalarValue}
      label=${data.name}
      invalid=${Boolean(scalarError)}
      onChange=${(value) => {
        setScalarValue(value);
        if (scalarError) setScalarError("");
      }}
    />
    ${scalarError ? html`<p class="sb-value-error" role="alert">${scalarError}</p>` : null}
  ` : null;

  const vectorFields = data?.editor_kind === "vector" ? html`
    <div class="sb-value-type-line">Element type: ${data.element_type}</div>
    <div class="sb-value-grid" role="table" aria-label="Vector values">
      <div class="sb-value-grid-scroll">
        <div class="sb-value-grid-row sb-value-grid-head" role="row">
          <span class="sb-value-grid-index" role="columnheader">#</span>
          <span class="sb-value-grid-cell" role="columnheader">Value</span>
          <span class="sb-value-grid-actions" role="columnheader"></span>
        </div>
        ${items.map((item, index) => html`
          <div
            class=${`sb-value-grid-row${dragIndex === index ? " dragging" : ""}${dragOverIndex === index && dragIndex !== index ? " drag-over" : ""}`}
            role="row"
            key=${item.id}
            onDragOver=${(event) => handleDragOver(event, index)}
            onDrop=${(event) => handleDrop(event, index)}
          >
            <span class="sb-value-grid-index" role="rowheader" draggable="true"
              title="Drag to reorder"
              onDragStart=${(event) => handleDragStart(event, index)}
              onDragEnd=${handleDragEnd}>
              <span class="sb-value-grid-drag" aria-hidden="true">⋮⋮</span>
              <span>${index + 1}</span>
            </span>
            <div class="sb-value-grid-cell" role="cell">
              <${ScalarField}
                bare=${true}
                kind=${data.element_kind}
                value=${item.value}
                label=${`Item ${index + 1}`}
                invalid=${Boolean(vectorCheck?.errors?.[index])}
                onChange=${(value) => updateItem(index, value)}
              />
              ${vectorCheck?.errors?.[index]
                ? html`<p class="sb-value-grid-error" role="alert">${vectorCheck.errors[index]}</p>`
                : null}
            </div>
            <div class="sb-value-grid-actions" role="cell">
              <button type="button" class="sb-grid-action-btn" disabled=${index === 0}
                title="Move item up" aria-label="Move item up"
                onClick=${() => moveItem(index, -1)}>↑</button>
              <button type="button" class="sb-grid-action-btn"
                disabled=${index === items.length - 1}
                title="Move item down" aria-label="Move item down"
                onClick=${() => moveItem(index, 1)}>↓</button>
              <button type="button" class="sb-grid-action-btn danger"
                title="Remove item" aria-label="Remove item"
                onClick=${() => setItems((current) =>
                  current.filter((_, position) => position !== index))}>×</button>
            </div>
          </div>
        `)}
        ${items.length === 0
          ? html`<p class="sb-value-grid-empty">The vector is empty.</p>`
          : null}
      </div>
      <button type="button" class="sb-value-grid-add"
        aria-label="Add item" title="Add item"
        onClick=${() => setItems((current) => [...current, {
          id: nextRowId++,
          value: emptyFieldValue(data.element_kind),
        }])}>+</button>
    </div>
  ` : null;

  const dictFields = data?.editor_kind === "dict" ? html`
    <div class="sb-value-type-line">
      Key type: ${data.key_type} · Value type: ${data.dict_value_type}
    </div>
    <div class="sb-value-rows">
      ${dictRows.length === 0
        ? html`<p class="muted">The dictionary is empty.</p>`
        : dictRows.map((row, index) => {
            const keyInvalid = Boolean(dictCheck?.keyErrors?.[index]) ||
              Boolean(dictCheck?.duplicateRows?.has(index));
            const valueInvalid = Boolean(dictCheck?.valueErrors?.[index]);
            return html`
              <div class="sb-value-row sb-value-dict-row" key=${row.id}>
                <${ScalarField}
                  kind=${data.key_kind}
                  value=${row.key}
                  label="Key"
                  invalid=${keyInvalid}
                  onChange=${(value) => updateDictRow(index, "key", value)}
                />
                <${ScalarField}
                  kind=${data.value_kind}
                  value=${row.value}
                  label="Value"
                  invalid=${valueInvalid}
                  onChange=${(value) => updateDictRow(index, "value", value)}
                />
                <button type="button" class="danger" aria-label="Remove row"
                  onClick=${() => setDictRows((current) =>
                    current.filter((_, position) => position !== index))}>Remove</button>
                ${dictCheck?.duplicateRows?.has(index)
                  ? html`<p class="sb-value-error" role="alert">Duplicate key.</p>`
                  : null}
                ${dictCheck?.keyErrors?.[index]
                  ? html`<p class="sb-value-error" role="alert">${dictCheck.keyErrors[index]}</p>`
                  : null}
                ${dictCheck?.valueErrors?.[index]
                  ? html`<p class="sb-value-error" role="alert">${dictCheck.valueErrors[index]}</p>`
                  : null}
              </div>
            `;
          })}
    </div>
    <button type="button" class="secondary"
      onClick=${() => setDictRows((current) => [...current, {
        id: nextRowId++,
        key: emptyFieldValue(data.key_kind),
        value: emptyFieldValue(data.value_kind),
      }])}>Add row</button>
  ` : null;

  const form = html`
    <form
      ref=${formRef}
      class=${modal ? "sb-value-dialog" : "sb-value-popover"}
      role=${modal ? "dialog" : undefined}
      aria-modal=${modal ? "true" : undefined}
      aria-label=${`Edit ${target.name}`}
      onSubmit=${handleSubmit}
      onKeyDown=${(event) => {
        if (!modal && event.key === "Enter") return;
        if (modal && event.key === "Enter" && data?.editor_kind !== "scalar" &&
            event.target instanceof HTMLInputElement) {
          event.preventDefault();
        }
      }}
      onClick=${modal ? (event) => event.stopPropagation() : undefined}
    >
      <header class="sb-value-header">
        <div>
          <h2>Edit ${target.name}</h2>
          <div class="sb-value-meta">
            <code>${target.name}</code>
            ${data?.value_type ? html`<span>${data.value_type}</span>` : null}
            ${data?.sheet ? html`<span>${data.sheet}</span>` : null}
            ${data?.cell
              ? html`<span class="sb-value-cell" title=${data.cell}>${data.cell}</span>`
              : null}
          </div>
        </div>
        <button type="button" class="secondary" aria-label="Close value editor"
          disabled=${saving} onClick=${onClose}>✕</button>
      </header>
      ${loading
        ? html`<p class="muted">Loading…</p>`
        : loadError
          ? html`<p class="sb-value-error" role="alert">${loadError}</p>`
          : !data?.editable
            ? html`<p class="sb-value-error" role="alert">
                ${data?.reason || "This value is not editable."}
              </p>`
            : html`
                <div class="sb-value-body">
                  ${scalarFields}
                  ${vectorFields}
                  ${dictFields}
                  ${saveError
                    ? html`<p class="sb-value-error" role="alert">${saveError}</p>`
                    : null}
                </div>
                <footer class="sb-value-footer">
                  <button type="button" class="secondary" disabled=${saving}
                    onClick=${onClose}>Cancel</button>
                  <button type="submit" disabled=${saving}>
                    ${saving ? "Saving…" : "Save"}
                  </button>
                </footer>
              `}
    </form>
  `;

  if (!modal) return form;
  return html`
    <div class="sb-pkg-overlay" onClick=${() => {
      if (!saving) onClose();
    }}>
      ${form}
    </div>
  `;
}
