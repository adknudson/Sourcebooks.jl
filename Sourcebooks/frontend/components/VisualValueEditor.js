import { Fragment, h } from "preact";
import { useEffect, useRef, useState } from "preact/hooks";
import htm from "htm";
import { setTransparentDragImage } from "../common/Drag.js";
import {
  unicodeCompletionQuery,
  unicodeTabCompletion,
} from "../common/JuliaCompletion.js";
import {
  addMatrixColumn,
  addMatrixRow,
  arrowNavigationTarget,
  moveListItem,
  moveMatrixColumn,
  moveMatrixRow,
  parseDictRows,
  parseMatrixRows,
  parseVectorRows,
  removeMatrixColumn,
  removeMatrixRow,
  scalarText,
} from "../common/ValueEdit.js";

const html = htm.bind(h);

let nextRowId = 1;

function emptyFieldValue(kind) {
  return kind === "bool" ? false : "";
}

function scalarRange(min, max) {
  const hasMin = min !== undefined && min !== null;
  const hasMax = max !== undefined && max !== null;
  if (!hasMin && !hasMax) return null;
  return { min, max };
}

function rangePlaceholder(min, max) {
  const range = scalarRange(min, max);
  if (!range) return "";
  if (range.min !== undefined && range.min !== null &&
      range.max !== undefined && range.max !== null) {
    return `${range.min} to ${range.max}`;
  }
  if (range.min !== undefined && range.min !== null) {
    return `From ${range.min}`;
  }
  return `Up to ${range.max}`;
}

function dragOverClass(from, over, index) {
  if (from === null || from === undefined || over !== index || from === index) {
    return "";
  }
  return from < index ? " drop-after" : " drop-before";
}

function ScalarField({
  kind,
  value,
  onChange,
  symbols = null,
  requestSymbols = null,
  invalid = false,
  label = "",
  placeholder = "",
  bare = false,
  fieldId = "",
}) {
  const inputRef = useRef(null);
  const pendingSelectionRef = useRef(null);
  const cycleRef = useRef(null);
  const [completions, setCompletions] = useState(null);
  const [completionIndex, setCompletionIndex] = useState(0);

  const popupLocation = (input) => {
    const rect = input.getBoundingClientRect();
    const width = Math.max(120, rect.width);
    const maxLeft = Math.max(8, window.innerWidth - width - 8);
    const above = window.innerHeight - rect.bottom < 180 && rect.top > 180;
    return {
      left: Math.max(8, Math.min(rect.left, maxLeft)),
      top: above ? rect.top - 2 : rect.bottom + 2,
      minWidth: width,
      above,
    };
  };

  const updateCompletions = (text, cursor, sourceSymbols) => {
    const completion = unicodeTabCompletion(text, cursor, sourceSymbols);
    if (!completion) {
      setCompletions(null);
      setCompletionIndex(0);
      return null;
    }
    const input = inputRef.current;
    if (!input) return completion;
    setCompletions({ ...completion, ...popupLocation(input) });
    setCompletionIndex(0);
    return completion;
  };

  const applyCompletion = (completion, option, index) => {
    const input = inputRef.current;
    const text = input ? input.value : String(value ?? "");
    const nextText = text.slice(0, completion.from) + option.apply +
      text.slice(completion.to);
    const nextCursor = completion.from + option.apply.length;
    cycleRef.current = completion.options.length > 1
      ? { from: completion.from, cursorAfter: nextCursor,
          options: completion.options, index }
      : null;
    pendingSelectionRef.current = nextCursor;
    setCompletions(null);
    setCompletionIndex(0);
    onChange(nextText);
  };

  useEffect(() => {
    const input = inputRef.current;
    if (!input || pendingSelectionRef.current === null) return;
    const position = pendingSelectionRef.current;
    pendingSelectionRef.current = null;
    input.focus();
    input.setSelectionRange(position, position);
  });

  useEffect(() => {
    if (kind !== "string") return;
    const input = inputRef.current;
    if (!input || document.activeElement !== input) return;
    const cursor = input.selectionStart ?? input.value.length;
    updateCompletions(input.value, cursor, symbols);
  }, [kind, symbols]);

  const completionOpen = completions !== null;
  useEffect(() => {
    if (!completionOpen) return;
    const reposition = () => {
      const input = inputRef.current;
      if (!input) return;
      setCompletions((current) => current
        ? { ...current, ...popupLocation(input) }
        : current);
    };
    window.addEventListener("resize", reposition);
    window.addEventListener("scroll", reposition, true);
    return () => {
      window.removeEventListener("resize", reposition);
      window.removeEventListener("scroll", reposition, true);
    };
  }, [completionOpen]);

  const handleKeyDown = async (event) => {
    if (kind !== "string") return;
    if (completions && (event.key === "ArrowDown" || event.key === "ArrowUp")) {
      event.preventDefault();
      const step = event.key === "ArrowDown" ? 1 : -1;
      setCompletionIndex((current) =>
        (current + step + completions.options.length) %
        completions.options.length);
      return;
    }
    const plainEnter = !event.ctrlKey && !event.metaKey &&
      !event.altKey && !event.shiftKey;
    if (completions && event.key === "Enter" && plainEnter) {
      event.preventDefault();
      const option = completions.options[completionIndex] ?? completions.options[0];
      if (option) applyCompletion(completions, option, completionIndex);
      return;
    }
    if (completions && event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      setCompletions(null);
      return;
    }
    if (event.key !== "Tab" || event.shiftKey || event.ctrlKey ||
        event.altKey || event.metaKey) {
      return;
    }
    const input = event.currentTarget;
    const text = input.value;
    if (input.selectionStart !== input.selectionEnd) return;
    const cursor = input.selectionStart ?? text.length;
    if (completions) {
      event.preventDefault();
      const option = completions.options[completionIndex] ?? completions.options[0];
      if (option) applyCompletion(completions, option, completionIndex);
      return;
    }
    const cycle = cycleRef.current;
    if (cycle && cursor === cycle.cursorAfter &&
        text.slice(cycle.from, cycle.cursorAfter) ===
          cycle.options[cycle.index].apply &&
        cycle.options.length > 1) {
      event.preventDefault();
      const nextIndex = (cycle.index + 1) % cycle.options.length;
      const option = cycle.options[nextIndex];
      const nextText = text.slice(0, cycle.from) + option.apply +
        text.slice(cycle.cursorAfter);
      const nextCursor = cycle.from + option.apply.length;
      cycleRef.current = { ...cycle, index: nextIndex, cursorAfter: nextCursor };
      pendingSelectionRef.current = nextCursor;
      setCompletions(null);
      onChange(nextText);
      return;
    }
    let completion = unicodeTabCompletion(text, cursor, symbols);
    if (!completion && !symbols && requestSymbols &&
        unicodeCompletionQuery(text, cursor)) {
      event.preventDefault();
      let loaded = null;
      try {
        loaded = await requestSymbols();
      } catch {
        loaded = null;
      }
      completion = unicodeTabCompletion(text, cursor, loaded);
    }
    if (!completion) {
      cycleRef.current = null;
      setCompletions(null);
      return;
    }
    event.preventDefault();
    applyCompletion(completion, completion.options[0], 0);
  };

  if (kind === "bool") {
    if (bare) {
      return html`
        <input type="checkbox" class="sb-value-grid-checkbox"
          checked=${Boolean(value)} aria-label=${label || "Value"}
          data-sb-value-field=${fieldId || undefined}
          onChange=${(event) => onChange(event.currentTarget.checked)} />
      `;
    }
    return html`
      <label class="sb-value-checkbox">
        <input type="checkbox" checked=${Boolean(value)}
          data-sb-value-field=${fieldId || undefined}
          onChange=${(event) => onChange(event.currentTarget.checked)} />
        <span>${label || "Value"}</span>
      </label>
    `;
  }
  const inputMode = kind === "integer"
    ? "numeric"
    : kind === "float" ? "decimal" : null;
  const onInput = (event) => {
    cycleRef.current = null;
    const nextValue = event.currentTarget.value;
    const cursor = event.currentTarget.selectionStart ?? nextValue.length;
    onChange(nextValue);
    if (kind === "string") {
      updateCompletions(nextValue, cursor, symbols);
    } else {
      setCompletions(null);
    }
  };
  const onBlur = () => setCompletions(null);
  const input = html`
    <input
      ref=${inputRef}
      class=${bare ? "sb-value-grid-input" : undefined}
      type="text"
      inputmode=${inputMode ?? undefined}
      value=${value ?? ""}
      placeholder=${placeholder}
      aria-label=${bare ? (label || undefined) : undefined}
      aria-invalid=${invalid ? "true" : undefined}
      data-sb-value-field=${fieldId || undefined}
      onKeyDown=${handleKeyDown}
      onInput=${onInput}
      onBlur=${onBlur}
    />
  `;
  const popup = completions
    ? html`
      <div
        class=${`sb-value-completion-popup${completions.above ? " above" : ""}`}
        role="listbox"
        style=${`left:${completions.left}px; top:${completions.top}px; min-width:${completions.minWidth}px;`}>
        ${completions.options.slice(0, 50).map((option, index) => html`
          <button
            type="button"
            role="option"
            key=${`${option.label}:${index}`}
            class=${`sb-value-completion-option${index === completionIndex ? " selected" : ""}`}
            aria-selected=${index === completionIndex ? "true" : "false"}
            onMouseDown=${(event) => event.preventDefault()}
            onMouseEnter=${() => setCompletionIndex(index)}
            onClick=${() => applyCompletion(completions, option, index)}>
            <span class="sb-value-completion-label">${option.label}</span>
            <span class="sb-value-completion-detail">${option.detail}</span>
          </button>
        `)}
      </div>
    `
    : null;
  if (bare) {
    return html`<${Fragment}>${input}${popup}</${Fragment}>`;
  }
  return html`
    <${Fragment}>
      <label class="sb-value-field">
        ${label ? html`<span class="sb-value-label">${label}</span>` : null}
        ${input}
      </label>
      ${popup}
    </${Fragment}>
  `;
}

/**
 * Edit one eligible vector, dictionary, or matrix value in a modal.
 *
 * @param {{
 *   target: { name: string, kind: string, anchor: Element | null },
 *   request: (type: string, payload?: any) => Promise<any>,
 *   requestSymbols?: () => Promise<any>,
 *   sendAction: (type: string, payload?: any, options?: any) => Promise<any>,
 *   onClose: () => void,
 * }} props
 */
export function VisualValueEditor({
  target,
  request,
  requestSymbols = null,
  sendAction,
  onClose,
}) {
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [data, setData] = useState(/** @type {any} */ (null));
  const [items, setItems] = useState(/** @type {{ id: number, value: any }[]} */ ([]));
  const [dictRows, setDictRows] = useState(
    /** @type {{ id: number, key: any, value: any }[]} */ ([]),
  );
  const [matrixRows, setMatrixRows] = useState(/** @type {any[][]} */ ([]));
  const [matrixColumns, setMatrixColumns] = useState(0);
  const [matrixDrag, setMatrixDrag] = useState(
    /** @type {{ kind: "row" | "column", index: number } | null} */ (null),
  );
  const [matrixDragOver, setMatrixDragOver] = useState(
    /** @type {{ kind: "row" | "column", index: number } | null} */ (null),
  );
  const [symbols, setSymbols] = useState(null);
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState("");
  const [saved, setSaved] = useState(false);
  const [pendingFocus, setPendingFocus] = useState(
    /** @type {{ row: number, column: number, caret: "start" | "end" } | null} */ (null),
  );
  const formRef = useRef(/** @type {HTMLFormElement | null} */ (null));
  const saveRef = useRef(/** @type {(() => void) | null} */ (null));
  const savingRef = useRef(false);

  const focusField = (row, column, caret = "end") => {
    const field = formRef.current?.querySelector(
      `[data-sb-value-field="${row}:${column}"]`,
    );
    if (!(field instanceof HTMLInputElement)) return false;
    field.focus();
    if (field.type !== "checkbox") {
      const position = caret === "start" ? 0 : field.value.length;
      field.setSelectionRange(position, position);
    }
    field.scrollIntoView?.({ block: "nearest", inline: "nearest" });
    return true;
  };

  useEffect(() => {
    let cancelled = false;
    const load = requestSymbols
      ? requestSymbols
      : () => request("complete_symbols").then((reply) => ({
          latex: reply.latex || {},
          emoji: reply.emoji || {},
        }));
    load()
      .then((loaded) => {
        if (!cancelled) setSymbols(loaded || null);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [request, requestSymbols]);
  const [dragIndex, setDragIndex] = useState(/** @type {number | null} */ (null));
  const [dragOverIndex, setDragOverIndex] = useState(/** @type {number | null} */ (null));

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setLoadError("");
    setSaveError("");
    setSaved(false);
    setPendingFocus(null);
    setData(null);
    setItems([]);
    setDictRows([]);
    setMatrixRows([]);
    setMatrixColumns(0);
    setMatrixDrag(null);
    setMatrixDragOver(null);
    setDragIndex(null);
    setDragOverIndex(null);
    request("visual_edit_data", { name: target.name })
      .then((payload) => {
        if (cancelled) return;
        setData(payload);
        if (payload.editor_kind === "vector") {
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
        } else if (payload.editor_kind === "matrix") {
          const itemRows = Array.isArray(payload.items) ? payload.items : [];
          setMatrixRows(itemRows.map((row) =>
            (Array.isArray(row) ? row : []).map((value) =>
              scalarText(payload.element_kind, value))));
          const columnCount = typeof payload.columns === "number"
            ? payload.columns
            : (itemRows[0]?.length ?? 0);
          setMatrixColumns(columnCount);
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

  useEffect(() => {
    setSaved(false);
  }, [items, dictRows, matrixRows, matrixColumns]);

  useEffect(() => {
    if (!pendingFocus) return;
    if (focusField(pendingFocus.row, pendingFocus.column, pendingFocus.caret)) {
      setPendingFocus(null);
    }
  }, [pendingFocus, items, dictRows, matrixRows, matrixColumns, data]);

  useEffect(() => {
    const onKeyDown = (event) => {
      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "s") {
        event.preventDefault();
        event.stopPropagation();
        saveRef.current?.();
        return;
      }
      if (event.key === "Escape" && !saving) {
        event.stopPropagation();
        onClose();
      }
    };
    document.addEventListener("keydown", onKeyDown);
    return () => document.removeEventListener("keydown", onKeyDown);
  }, [onClose, saving]);

  const vectorCheck = data?.editor_kind === "vector"
    ? parseVectorRows(data.element_kind, items.map((item) => item.value))
    : null;
  const dictCheck = data?.editor_kind === "dict"
    ? parseDictRows(
        data.key_kind,
        data.value_kind,
        dictRows,
        scalarRange(data.key_min, data.key_max),
        scalarRange(data.value_min, data.value_max),
      )
    : null;
  const matrixCheck = data?.editor_kind === "matrix"
    ? parseMatrixRows(data.element_kind, matrixRows)
    : null;

  const updateItem = (index, value) => {
    setItems((current) => current.map((item, position) =>
      position === index ? { ...item, value } : item));
  };

  const handleDragStart = (event, index) => {
    setDragIndex(index);
    setDragOverIndex(index);
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("text/plain", String(index));
    const row = event.currentTarget.closest(".sb-value-grid-row");
    setTransparentDragImage(event.dataTransfer, row || event.currentTarget, event, {
      label: `Item ${index + 1}`,
      maxWidth: 420,
    });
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

  const updateMatrixCell = (rowIndex, columnIndex, value) => {
    setMatrixRows((current) => current.map((row, rowPosition) =>
      rowPosition === rowIndex
        ? row.map((cell, columnPosition) =>
            columnPosition === columnIndex ? value : cell)
        : row));
  };

  const appendVectorItem = () => {
    if (!data) return -1;
    const row = items.length;
    setItems((current) => [...current, {
      id: nextRowId++,
      value: emptyFieldValue(data.element_kind),
    }]);
    return row;
  };

  const appendDictRow = () => {
    if (!data) return -1;
    const row = dictRows.length;
    setDictRows((current) => [...current, {
      id: nextRowId++,
      key: emptyFieldValue(data.key_kind),
      value: emptyFieldValue(data.value_kind),
    }]);
    return row;
  };

  const appendMatrixRow = () => {
    if (!data) return -1;
    const fill = emptyFieldValue(data.element_kind);
    if (matrixRows.length === 0 && matrixColumns === 0) {
      setMatrixColumns(1);
      setMatrixRows([[fill]]);
      return 0;
    }
    const next = addMatrixRow(matrixRows, matrixColumns, fill);
    setMatrixRows(next);
    return next.length - 1;
  };

  const handleAddMatrixRow = () => {
    appendMatrixRow();
  };

  const handleAddRowShortcut = () => {
    if (!data || savingRef.current) return;
    let row = -1;
    if (data.editor_kind === "vector") {
      row = appendVectorItem();
    } else if (data.editor_kind === "dict") {
      row = appendDictRow();
    } else if (data.editor_kind === "matrix") {
      row = appendMatrixRow();
    }
    if (row >= 0) setPendingFocus({ row, column: 0, caret: "end" });
  };

  const handleRemoveMatrixRow = (index) => {
    setMatrixRows((current) => removeMatrixRow(current, index));
  };

  const handleAddMatrixColumn = () => {
    if (!data) return;
    const fill = emptyFieldValue(data.element_kind);
    if (matrixRows.length === 0 && matrixColumns === 0) {
      setMatrixColumns(1);
      setMatrixRows([[fill]]);
      return;
    }
    setMatrixColumns((current) => current + 1);
    setMatrixRows((current) => addMatrixColumn(current, fill));
  };

  const handleRemoveMatrixColumn = (index) => {
    setMatrixColumns((current) =>
      (index >= 0 && index < current ? current - 1 : current));
    setMatrixRows((current) => removeMatrixColumn(current, index));
  };

  const handleMatrixDragStart = (event, kind, index) => {
    setMatrixDrag({ kind, index });
    setMatrixDragOver({ kind, index });
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("text/plain", `${kind}:${index}`);
    const item = kind === "column"
      ? event.currentTarget.closest(".sb-value-matrix-col-head")
      : event.currentTarget.closest(".sb-value-matrix-row");
    setTransparentDragImage(event.dataTransfer, item || event.currentTarget, event, {
      label: kind === "column" ? `Column ${index + 1}` : `Row ${index + 1}`,
      maxWidth: kind === "column" ? 160 : 420,
      maxHeight: 48,
    });
  };

  const handleMatrixDragOver = (event, kind, index) => {
    if (!matrixDrag || matrixDrag.kind !== kind) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = "move";
    if (matrixDragOver?.kind !== kind || matrixDragOver.index !== index) {
      setMatrixDragOver({ kind, index });
    }
  };

  const handleMatrixDrop = (event, kind, index) => {
    if (!matrixDrag || matrixDrag.kind !== kind) return;
    event.preventDefault();
    if (kind === "row") {
      setMatrixRows((current) =>
        moveMatrixRow(current, matrixDrag.index, index));
    } else {
      setMatrixRows((current) =>
        moveMatrixColumn(current, matrixDrag.index, index));
    }
    setMatrixDrag(null);
    setMatrixDragOver(null);
  };

  const handleMatrixDragEnd = () => {
    setMatrixDrag(null);
    setMatrixDragOver(null);
  };

  const saveValue = async (closeOnSuccess) => {
    if (!data || savingRef.current) return;
    let payloadValue;
    if (data.editor_kind === "vector") {
      if (!vectorCheck?.ok) return;
      payloadValue = vectorCheck.value;
    } else if (data.editor_kind === "dict") {
      if (!dictCheck?.ok) return;
      payloadValue = dictCheck.value;
    } else if (data.editor_kind === "matrix") {
      if (!matrixCheck?.ok) return;
      payloadValue = matrixRows.length === 0 && matrixColumns > 0
        ? { rows: 0, columns: matrixColumns, items: [] }
        : matrixCheck.value;
    } else {
      return;
    }
    savingRef.current = true;
    setSaving(true);
    setSaveError("");
    setSaved(false);
    try {
      await sendAction("update_visual_value",
        { name: data.name, value: payloadValue }, { quiet: true });
      if (closeOnSuccess) {
        onClose();
      } else {
        setSaved(true);
      }
    } catch (error) {
      setSaveError(error?.message || "Could not save this value.");
    } finally {
      savingRef.current = false;
      setSaving(false);
    }
  };

  saveRef.current = () => {
    saveValue(true);
  };

  const handleSubmit = async (event) => {
    event.preventDefault();
    await saveValue(true);
  };

  const handleDialogKeyDown = (event) => {
    if (event.defaultPrevented) return;
    const target = event.target;
    if (!(target instanceof HTMLInputElement)) return;
    const fieldId = target.dataset.sbValueField;
    if (!fieldId) return;

    if (event.key === "Enter") {
      // Enter on a field must never submit the form by accident.
      event.preventDefault();
      const modifier = event.ctrlKey || event.metaKey;
      if (modifier && !event.shiftKey && !event.altKey) {
        handleAddRowShortcut();
      } else if (event.shiftKey && !modifier && !event.altKey) {
        saveValue(false);
      }
      return;
    }

    const plainArrow = !event.ctrlKey && !event.metaKey &&
      !event.altKey && !event.shiftKey &&
      (event.key === "ArrowUp" || event.key === "ArrowDown" ||
        event.key === "ArrowLeft" || event.key === "ArrowRight");
    if (!plainArrow) return;

    const [row, column] = fieldId.split(":").map(Number);
    if (!Number.isInteger(row) || !Number.isInteger(column)) return;
    const rows = data?.editor_kind === "vector"
      ? items.length
      : data?.editor_kind === "dict"
        ? dictRows.length
        : data?.editor_kind === "matrix"
          ? matrixRows.length
          : 0;
    const columns = data?.editor_kind === "dict"
      ? 2
      : data?.editor_kind === "matrix"
        ? matrixColumns
        : 1;
    const checkbox = target.type === "checkbox";
    let atStart = checkbox;
    let atEnd = checkbox;
    if (!checkbox) {
      const start = target.selectionStart ?? target.value.length;
      const end = target.selectionEnd ?? target.value.length;
      if (start !== end) return;
      atStart = start === 0;
      atEnd = end === target.value.length;
    }
    const next = arrowNavigationTarget({
      rows,
      columns,
      row,
      column,
      key: event.key,
      atStart,
      atEnd,
    });
    if (!next) return;
    event.preventDefault();
    const caret = event.key === "ArrowUp" || event.key === "ArrowLeft"
      ? "end"
      : "start";
    focusField(next.row, next.column, caret);
  };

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
            class=${`sb-value-grid-row${dragIndex === index ? " dragging" : ""}${dragOverClass(dragIndex, dragOverIndex, index)}`}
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
                symbols=${symbols}
                requestSymbols=${requestSymbols}
                label=${`Item ${index + 1}`}
                fieldId=${`${index}:0`}
                invalid=${Boolean(vectorCheck?.errors?.[index])}
                onChange=${(value) => updateItem(index, value)}
              />
              ${vectorCheck?.errors?.[index]
                ? html`<p class="sb-value-grid-error" role="alert">${vectorCheck.errors[index]}</p>`
                : null}
            </div>
            <div class="sb-value-grid-actions" role="cell">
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
        aria-label="Add item" title="Add item (Ctrl+Enter)"
        onClick=${() => appendVectorItem()}>+</button>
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
                  symbols=${symbols}
                  requestSymbols=${requestSymbols}
                  label="Key"
                  placeholder=${rangePlaceholder(data.key_min, data.key_max)}
                  fieldId=${`${index}:0`}
                  invalid=${keyInvalid}
                  onChange=${(value) => updateDictRow(index, "key", value)}
                />
                <${ScalarField}
                  kind=${data.value_kind}
                  value=${row.value}
                  symbols=${symbols}
                  requestSymbols=${requestSymbols}
                  label="Value"
                  placeholder=${rangePlaceholder(data.value_min, data.value_max)}
                  fieldId=${`${index}:1`}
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
    <button type="button" class="secondary" title="Add row (Ctrl+Enter)"
      onClick=${() => appendDictRow()}>Add row</button>
  ` : null;

  const matrixFields = data?.editor_kind === "matrix" ? html`
    <div class="sb-value-type-line">Element type: ${data.element_type}</div>
    <div class="sb-value-matrix">
      <div class="sb-value-grid-scroll">
        <table class="sb-value-matrix-grid" role="grid" aria-label="Matrix values">
          <thead>
            <tr>
              <th scope="col" class="sb-value-matrix-corner">#</th>
              ${Array.from({ length: matrixColumns }, (_, columnIndex) => {
                const dragFrom = matrixDrag?.kind === "column"
                  ? matrixDrag.index
                  : null;
                const dragOverIndex = matrixDragOver?.kind === "column"
                  ? matrixDragOver.index
                  : null;
                const dragging = dragFrom === columnIndex;
                return html`
                  <th scope="col"
                    class=${`sb-value-matrix-col-head${dragging ? " dragging" : ""}${dragOverClass(dragFrom, dragOverIndex, columnIndex)}`}
                    key=${`matrix-col-${columnIndex}`}
                    onDragOver=${(event) =>
                      handleMatrixDragOver(event, "column", columnIndex)}
                    onDrop=${(event) =>
                      handleMatrixDrop(event, "column", columnIndex)}>
                    <span class="sb-value-grid-drag sb-value-matrix-drag"
                      draggable="true" title="Drag to reorder column"
                      aria-hidden="true"
                      onDragStart=${(event) =>
                        handleMatrixDragStart(event, "column", columnIndex)}
                      onDragEnd=${handleMatrixDragEnd}>⋮⋮</span>
                    <span>${columnIndex + 1}</span>
                    <button type="button" class="sb-grid-action-btn danger"
                      title="Remove column"
                      aria-label=${`Remove column ${columnIndex + 1}`}
                      onClick=${() => handleRemoveMatrixColumn(columnIndex)}>×</button>
                  </th>
                `;
              })}
            </tr>
          </thead>
          <tbody>
            ${matrixRows.map((row, rowIndex) => {
              const dragFrom = matrixDrag?.kind === "row"
                ? matrixDrag.index
                : null;
              const dragOverIndex = matrixDragOver?.kind === "row"
                ? matrixDragOver.index
                : null;
              const dragging = dragFrom === rowIndex;
              return html`
                <tr key=${`matrix-row-${rowIndex}`}
                  class=${`sb-value-matrix-row${dragging ? " dragging" : ""}${dragOverClass(dragFrom, dragOverIndex, rowIndex)}`}
                  onDragOver=${(event) =>
                    handleMatrixDragOver(event, "row", rowIndex)}
                  onDrop=${(event) =>
                    handleMatrixDrop(event, "row", rowIndex)}>
                  <th scope="row" class="sb-value-matrix-row-head">
                    <span class="sb-value-grid-drag sb-value-matrix-drag"
                      draggable="true" title="Drag to reorder row"
                      aria-hidden="true"
                      onDragStart=${(event) =>
                        handleMatrixDragStart(event, "row", rowIndex)}
                      onDragEnd=${handleMatrixDragEnd}>⋮⋮</span>
                    <span>${rowIndex + 1}</span>
                    <button type="button" class="sb-grid-action-btn danger"
                      title="Remove row"
                      aria-label=${`Remove row ${rowIndex + 1}`}
                      onClick=${() => handleRemoveMatrixRow(rowIndex)}>×</button>
                  </th>
                  ${row.map((cell, columnIndex) => html`
                    <td class="sb-value-matrix-cell" role="gridcell"
                      key=${`matrix-cell-${rowIndex}-${columnIndex}`}>
                      <${ScalarField}
                        bare=${true}
                        kind=${data.element_kind}
                        value=${cell}
                        symbols=${symbols}
                        requestSymbols=${requestSymbols}
                        label=${`Row ${rowIndex + 1}, column ${columnIndex + 1}`}
                        fieldId=${`${rowIndex}:${columnIndex}`}
                        invalid=${Boolean(matrixCheck?.errors?.[rowIndex]?.[columnIndex])}
                        onChange=${(value) =>
                          updateMatrixCell(rowIndex, columnIndex, value)}
                      />
                      ${matrixCheck?.errors?.[rowIndex]?.[columnIndex]
                        ? html`<p class="sb-value-grid-error" role="alert">
                            ${matrixCheck.errors[rowIndex][columnIndex]}
                          </p>`
                        : null}
                    </td>
                  `)}
                </tr>
              `;
            })}
          </tbody>
        </table>
        ${matrixRows.length === 0
          ? html`<p class="sb-value-grid-empty">
              The matrix is empty${matrixColumns > 0 ? ` (${matrixColumns} columns)` : ""}.
            </p>`
          : null}
      </div>
      <div class="sb-value-matrix-actions">
        <button type="button" class="secondary" title="Add row (Ctrl+Enter)"
          onClick=${handleAddMatrixRow}>Add row</button>
        <button type="button" class="secondary" title="Add column"
          onClick=${handleAddMatrixColumn}>Add column</button>
      </div>
    </div>
  ` : null;

  const unsupported = data?.editable &&
    data.editor_kind !== "vector" && data.editor_kind !== "dict" &&
    data.editor_kind !== "matrix";

  const form = html`
    <form
      ref=${formRef}
      class="sb-value-dialog"
      role="dialog"
      aria-modal="true"
      aria-label=${`Edit ${target.name}`}
      onSubmit=${handleSubmit}
      onKeyDown=${handleDialogKeyDown}
      onClick=${(event) => event.stopPropagation()}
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
            : unsupported
              ? html`<p class="sb-value-error" role="alert">
                  This visual editor is not available.
                </p>`
              : html`
                  <div class="sb-value-body">
                    ${vectorFields}
                    ${dictFields}
                    ${matrixFields}
                    ${saveError
                      ? html`<p class="sb-value-error" role="alert">${saveError}</p>`
                      : null}
                  </div>
                  <footer class="sb-value-footer">
                    ${saved
                      ? html`<span class="sb-value-saved" role="status">Saved</span>`
                      : null}
                    <button type="button" class="secondary" disabled=${saving}
                      onClick=${onClose}>Cancel</button>
                    <button type="submit" disabled=${saving}
                      title="Save and close (Ctrl+S)">
                      ${saving ? "Saving…" : "Save"}
                    </button>
                  </footer>
                `}
    </form>
  `;

  return html`
    <div class="sb-pkg-overlay" onClick=${() => {
      if (!saving) onClose();
    }}>
      ${form}
    </div>
  `;
}
