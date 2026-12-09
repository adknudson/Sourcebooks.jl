import { h, render } from "preact";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "preact/hooks";
import htm from "htm";
import { createSessionConnection } from "./common/Connection.js";
import { dependencyGraph, dependencyMarks } from "./common/Dependencies.js";
import { prettytime } from "./common/TimeFormat.js";
import { summaryWidth } from "./common/Summary.js";
import { SheetTabs } from "./components/SheetTabs.js";
import { Cell } from "./components/Cell.js";
import { DiagnosticLinks } from "./components/DiagnosticLinks.js";
import { ImportsDrawer } from "./components/ImportsDrawer.js";
import { VariableExplorer } from "./components/VariableExplorer.js";
import { ThemePicker } from "./components/ThemePicker.js";
import { getThemePayload, initTheme, subscribeTheme } from "./theme.js";

const html = htm.bind(h);

// Remove the one-time token parameter while keeping the session id in the URL.
const initialParams = new URLSearchParams(location.search);
const initialToken = initialParams.get("token") || "";
if (initialParams.has("token")) {
  const clean = new URL(location.href);
  clean.searchParams.delete("token");
  history.replaceState(null, "", clean.pathname + clean.search + clean.hash);
}

const initialSessionId = initialParams.get("id") || "";

function formatActionError(err) {
  if (err && err.code === "sheet_cycle" && Array.isArray(err.sheets)) {
    const cyclePath =
      err.sheets.length > 0 ? [...err.sheets, err.sheets[0]].join(" → ") : "";
    const symbols = Array.isArray(err.symbols) && err.symbols.length
      ? `Shared values: ${err.symbols.join(", ")}.`
      : "";
    return {
      kind: "cycle",
      title: "Sheet dependency cycle rejected",
      message: `Your last valid session state was kept. Cycle: ${cyclePath}. ${symbols}`.trim(),
      cells: Array.isArray(err.cells) ? err.cells : [],
    };
  }
  return {
    kind: "error",
    title: "Action failed",
    message: err?.message || "Could not complete the request.",
  };
}

function EditorApp() {
  const [session, setSession] = useState(/** @type {any} */ (null));
  const [activeSheet, setActiveSheet] = useState(/** @type {string | null} */ (null));
  const [localCodes, setLocalCodes] = useState(/** @type {Record<string, string>} */ ({}));
  const [runningIds, setRunningIds] = useState(() => new Set());
  const [saveState, setSaveState] = useState(/** @type {"saved" | "saving" | "error"} */ ("saved"));
  const [connected, setConnected] = useState(false);
  const [closed, setClosed] = useState(false);
  const [fatalError, setFatalError] = useState("");
  const [banner, setBanner] = useState(/** @type {{ kind: string, title?: string, message: string, cells?: string[] } | null} */ (null));
  const [importsOpen, setImportsOpen] = useState(false);
  const [importsSaving, setImportsSaving] = useState(false);
  const [focusCellId, setFocusCellId] = useState(/** @type {string | null} */ (null));
  const [jumpCellId, setJumpCellId] = useState(/** @type {string | null} */ (null));
  const [dragCellId, setDragCellId] = useState(/** @type {string | null} */ (null));
  const [dropSlot, setDropSlot] = useState(/** @type {number | null} */ (null));
  const [explorerOpen, setExplorerOpen] = useState(() => !window.matchMedia("(max-width: 720px)").matches);
  const [focusedCell, setFocusedCell] = useState(/** @type {string | null} */ (null));
  const [traceCell, setTraceCell] = useState(/** @type {string | null} */ (null));
  const [themeError, setThemeError] = useState(() => getThemePayload()?.error || "");

  useEffect(() => {
    const unsubscribe = subscribeTheme((dark, next) => setThemeError(next?.error || ""));
    return () => {
      unsubscribe();
    };
  }, []);

  const connectionRef = useRef(/** @type {ReturnType<typeof createSessionConnection> | null} */ (null));
  const sessionRef = useRef(session);
  const localCodesRef = useRef(localCodes);
  localCodesRef.current = localCodes;
  const pendingRuns = useRef(new Map());

  const pruneDrafts = useCallback((nextSession) => {
    setLocalCodes((prev) => {
      let changed = false;
      const next = { ...prev };
      for (const [id, draft] of Object.entries(prev)) {
        const cell = nextSession.cells?.[id];
        if (!cell || (cell.code === draft && !pendingRuns.current.has(id))) {
          delete next[id];
          changed = true;
        }
      }
      return changed ? next : prev;
    });
  }, []);

  const applySessionSnapshot = useCallback((nextSession, selectedSheet) => {
    sessionRef.current = nextSession;
    setSession(nextSession);
    setFatalError("");
    setClosed(false);
    document.title = `${nextSession.name} — Sourcebooks`;
    pruneDrafts(nextSession);

    setActiveSheet((current) => {
      const order = nextSession.sheet_order || [];
      if (selectedSheet && order.includes(selectedSheet)) return selectedSheet;
      if (current && order.includes(current)) return current;
      return order[0] || null;
    });
  }, [pruneDrafts]);

  useEffect(() => {
    if (!initialSessionId) {
      setFatalError("Missing session id in the URL.");
      return;
    }

    const conn = createSessionConnection({
      sessionId: initialSessionId,
      onSession: applySessionSnapshot,
      onSessionClosed: () => {
        setClosed(true);
      },
      onError: (err) => {
        if (!sessionRef.current) {
          setFatalError(err.message || "Could not open this session.");
        } else {
          setBanner(formatActionError(err));
        }
      },
      onConnectionChange: setConnected,
    });
    connectionRef.current = conn;
    return () => {
      conn.close();
      connectionRef.current = null;
    };
  }, [applySessionSnapshot]);

  const sendAction = useCallback(async (type, payload = {}) => {
    const conn = connectionRef.current;
    if (!conn) throw new Error("Not connected to the server.");
    setSaveState("saving");
    try {
      const reply = await conn.send(type, payload);
      setSaveState("saved");
      setBanner(null);
      return reply;
    } catch (err) {
      setSaveState("error");
      setBanner(formatActionError(err));
      throw err;
    }
  }, []);

  const handleOutputPage = useCallback(async (cellId, page) => {
    const conn = connectionRef.current;
    if (!conn) throw new Error("Not connected to the server.");
    const reply = await conn.send("get_output_page", { cell_id: cellId, page });
    return reply.output.body;
  }, []);

  const handleJumpToCell = useCallback((cellId) => {
    const cell = sessionRef.current?.cells?.[cellId];
    if (!cell) return;
    setFocusCellId(null);
    setActiveSheet(cell.sheet);
    setJumpCellId(cellId);
  }, []);

  useLayoutEffect(() => {
    if (!jumpCellId) return;
    const cell = document.getElementById(`cell-${jumpCellId}`);
    cell?.focus({ preventScroll: true });
    cell?.scrollIntoView({ block: "center" });
    setJumpCellId(null);
  }, [jumpCellId, activeSheet]);

  const currentSheet = useMemo(() => {
    if (!session || !activeSheet) return null;
    return (session.sheets || []).find((sheet) => sheet.name === activeSheet) || null;
  }, [session, activeSheet]);

  const graph = useMemo(() => dependencyGraph(session?.cells ?? {}), [session?.cells]);
  const tracedCell = traceCell && graph.upstream.has(traceCell) ? traceCell : null;
  const focusedHere = focusedCell && session?.cells?.[focusedCell]?.sheet === activeSheet ? focusedCell : null;
  const marks = useMemo(() => dependencyMarks(graph, tracedCell ?? focusedHere, tracedCell !== null),
    [graph, tracedCell, focusedHere]);

  const activeCells = useMemo(() => {
    if (!session || !currentSheet) return [];
    return (currentSheet.display_order || [])
      .map((id) => session.cells?.[id])
      .filter(Boolean);
  }, [session, currentSheet]);

  const compatibleSheets = useMemo(() => {
    if (!session || !currentSheet) return [];
    return (session.sheets || []).filter((sheet) => sheet.kind === currentSheet.kind);
  }, [session, currentSheet]);

  const dirtyCellIds = useMemo(() => {
    if (!session) return [];
    return Object.entries(localCodes)
      .filter(([id, draft]) => session.cells?.[id] && session.cells[id].code !== draft)
      .map(([id]) => id);
  }, [session, localCodes]);

  const handleChangeCode = useCallback((cellId, code) => {
    const remote = sessionRef.current?.cells?.[cellId]?.code ?? "";
    setLocalCodes((prev) => {
      // A pending save can change the saved code after undo restores its old value.
      if (code === remote && !pendingRuns.current.has(cellId)) {
        if (!(cellId in prev)) return prev;
        const next = { ...prev };
        delete next[cellId];
        return next;
      }
      return { ...prev, [cellId]: code };
    });
  }, []);

  const runCodeAction = useCallback(async (type, payload, cellIds) => {
    const pending = pendingRuns.current;
    for (const id of cellIds) pending.set(id, (pending.get(id) ?? 0) + 1);
    setRunningIds(new Set(pending.keys()));
    try {
      await sendAction(type, payload);
    } finally {
      for (const id of cellIds) {
        const count = pending.get(id) - 1;
        if (count === 0) pending.delete(id);
        else pending.set(id, count);
      }
      setRunningIds(new Set(pending.keys()));
      pruneDrafts(sessionRef.current);
    }
  }, [pruneDrafts, sendAction]);

  const handleRunCell = useCallback(
    async (cellId) => {
      const cell = sessionRef.current?.cells?.[cellId];
      if (!cell) return;
      const code = localCodesRef.current[cellId] ?? cell.code;
      await runCodeAction("update_cell", { cell_id: cellId, code, force_run: true }, [cellId]);
    },
    [runCodeAction],
  );

  const handleRunAllDirty = useCallback(async () => {
    const current = sessionRef.current;
    if (!current) return;
    const updates = Object.entries(localCodesRef.current)
      .filter(([id, draft]) => current.cells?.[id] && current.cells[id].code !== draft)
      .map(([cell_id, code]) => ({ cell_id, code }));
    if (updates.length === 0) return;

    await runCodeAction("run_multiple_cells", { updates }, updates.map((update) => update.cell_id));
  }, [runCodeAction]);

  // Ctrl+S / Cmd+S runs all modified cells and saves, matching Pluto.jl.
  useEffect(() => {
    const onKeyDown = (/** @type {KeyboardEvent} */ event) => {
      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "s") {
        event.preventDefault();
        handleRunAllDirty();
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [handleRunAllDirty]);

  const handleAddCell = useCallback(
    async (sheetName, index) => {
      const payload = { sheet: sheetName, code: "" };
      if (index != null) payload.index = index;
      const reply = await sendAction("add_cell", payload);
      if (reply?.cell_id) {
        setFocusCellId(reply.cell_id);
      }
      return reply;
    },
    [sendAction],
  );

  const handleRunAndAdd = useCallback(
    async (cellId) => {
      const current = sessionRef.current;
      const cell = current?.cells?.[cellId];
      if (!cell || !cell.sheet) return;

      const draft = localCodesRef.current[cellId];
      if (draft !== undefined && draft !== cell.code) {
        try {
          await handleRunCell(cellId);
        } catch {
          return;
        }
      }
      const latestSheet = (sessionRef.current?.sheets || []).find((s) => s.name === cell.sheet);
      const pos = latestSheet ? latestSheet.display_order.indexOf(cellId) : -1;
      const insertIndex = pos >= 0 ? pos + 2 : undefined;
      await handleAddCell(cell.sheet, insertIndex);
    },
    [handleRunCell, handleAddCell],
  );

  const handleAddRelative = useCallback(
    (cellId, offset) => {
      if (!currentSheet) return;
      const pos = currentSheet.display_order.indexOf(cellId);
      if (pos === -1) return;
      const index = offset < 0 ? pos + 1 : pos + 2;
      handleAddCell(currentSheet.name, index);
    },
    [currentSheet, handleAddCell],
  );

  const handleDeleteCell = useCallback(
    async (cellId) => {
      await sendAction("delete_cell", { cell_id: cellId });
      setLocalCodes((prev) => {
        if (!(cellId in prev)) return prev;
        const next = { ...prev };
        delete next[cellId];
        return next;
      });
    },
    [sendAction],
  );

  const handleToggleFold = useCallback(
    async (cellId, folded) => {
      await sendAction("set_folded", { cell_id: cellId, folded });
    },
    [sendAction],
  );

  const handleToggleDisabled = useCallback(
    async (cellId, disabled) => {
      await sendAction("set_disabled", { cell_id: cellId, disabled });
    },
    [sendAction],
  );

  const handleSetCellWidth = useCallback(
    async (cellId, width) => {
      if (!sessionRef.current?.cells?.[cellId]) return;
      await sendAction("update_cell", { cell_id: cellId, metadata_patch: { width } });
    },
    [sendAction],
  );

  const handlePrintSheet = useCallback(() => {
    if (!session || !currentSheet || currentSheet.kind !== "summary") return;
    const params = new URLSearchParams({ sheet: currentSheet.name });
    if (initialToken) params.set("token", initialToken);
    window.open(`/print/${session.id}?${params.toString()}`, "_blank", "noopener");
  }, [session, currentSheet]);

  const handleMoveCellToSheet = useCallback(
    async (cellId, targetSheetName) => {
      const target = (sessionRef.current?.sheets || []).find((s) => s.name === targetSheetName);
      const index = target ? target.display_order.length + 1 : 1;
      await sendAction("move_cell", { cell_id: cellId, sheet: targetSheetName, index });
      setActiveSheet(targetSheetName);
      setFocusCellId(cellId);
    },
    [sendAction],
  );

  const handleMoveCellDelta = useCallback(
    async (cellId, delta) => {
      if (!currentSheet) return;
      const pos = currentSheet.display_order.indexOf(cellId);
      if (pos === -1) return;
      const nextZeroBased = pos + delta;
      if (nextZeroBased < 0 || nextZeroBased >= currentSheet.display_order.length) return;
      await sendAction("move_cell", { cell_id: cellId, index: nextZeroBased + 1 });
    },
    [currentSheet, sendAction],
  );

  const handleFocusNeighbor = useCallback(
    (cellId, delta, atEnd = false) => {
      if (!currentSheet) return;
      const order = currentSheet.display_order || [];
      const pos = order.indexOf(cellId);
      if (pos === -1) return;
      const neighborId = order[pos + delta];
      if (!neighborId) return;
      window.dispatchEvent(
        new CustomEvent("sb-focus-cell", { detail: { cellId: neighborId, atEnd } }),
      );
    },
    [currentSheet],
  );

  const handleCellDragStart = useCallback((cellId, event) => {
    setDragCellId(cellId);
    event.dataTransfer?.setData("text/x-sb-cell", cellId);
    if (event.dataTransfer) event.dataTransfer.effectAllowed = "move";
  }, []);

  const handleCellDrop = useCallback(
    async (slotIndex, event) => {
      event.preventDefault();
      const sourceId = dragCellId || event.dataTransfer?.getData("text/x-sb-cell");
      setDragCellId(null);
      setDropSlot(null);
      if (!sourceId || !currentSheet) return;
      const order = currentSheet.display_order || [];
      const oldPos = order.indexOf(sourceId);
      if (oldPos === -1) return;
      let targetPos = slotIndex;
      if (oldPos < targetPos) targetPos -= 1;
      if (targetPos === oldPos) return;
      await sendAction("move_cell", { cell_id: sourceId, index: targetPos + 1 });
    },
    [dragCellId, currentSheet, sendAction],
  );

  const handleAddSheet = useCallback(
    async (name, kind) => {
      await sendAction("add_sheet", { name, kind });
    },
    [sendAction],
  );

  const handleRenameSheet = useCallback(
    async (name, newName) => {
      await sendAction("rename_sheet", { name, new_name: newName });
    },
    [sendAction],
  );

  const handleDeleteSheet = useCallback(
    async (name) => {
      await sendAction("delete_sheet", { name });
    },
    [sendAction],
  );

  const handleMoveSheet = useCallback(
    async (name, index) => {
      await sendAction("move_sheet", { name, index });
    },
    [sendAction],
  );

  const handleApplyImports = useCallback(
    async (lines) => {
      setImportsSaving(true);
      try {
        await sendAction("set_imports", { imports: lines });
      } finally {
        setImportsSaving(false);
      }
    },
    [sendAction],
  );

  if (fatalError) {
    return html`
      <div class="sb-fatal">
        <h1>Could not open project</h1>
        <p>${fatalError}</p>
        <a class="sb-home-link-btn" href="/">Back to Home</a>
      </div>
    `;
  }

  if (!session) {
    return html`
      <div class="sb-fatal">
        <p class="loading">Connecting to session…</p>
      </div>
    `;
  }

  const totalNs =
    ((session.stats?.topology_time || 0) + (session.stats?.evaluation_time || 0)) * 1e9;
  const evaluatedCount = session.stats?.cells_evaluated ?? 0;
  // An existing project can use sheet1.jl as its module entry file.
  const firstCalculationSheet = session.name.toLowerCase() === "sheet1" ? "sheet2.jl" : "sheet1.jl";

  return html`
    <div class="sb-editor-shell">
      <div class="sb-chrome">
        <header class="sb-topbar">
          <div class="sb-topbar-left">
            <a class="sb-home-btn" href="/" title="Back to Home">← Home</a>
            <span class="sb-divider" aria-hidden="true"></span>
            <h1 class="sb-project-title" title=${session.root}>${session.name}</h1>
            <span class="sb-status-pill ${session.status}">
              <span class="status-dot ${session.status}"></span>
              ${session.status}
            </span>
          </div>

          <div class="sb-topbar-right">
            ${dirtyCellIds.length > 0
              ? html`
                  <button
                    type="button"
                    class="sb-run-dirty-btn"
                    title="Run all modified cells (Ctrl+S)"
                    onClick=${handleRunAllDirty}
                  >
                    Run ${dirtyCellIds.length} changed
                  </button>
                `
              : null}

            <button
              type="button"
              class="secondary sb-topbar-btn ${session.import_error ? "has-error" : ""}"
              onClick=${() => setImportsOpen(true)}
              title="Manage module-level using and import lines"
            >
              Imports
              ${session.imports?.length
                ? html`<span class="badge">${session.imports.length}</span>`
                : null}
              ${session.import_error
                ? html`<span class="sb-tab-dot error" title="Module import error"></span>`
                : null}
            </button>

            <${ThemePicker} buttonClass="secondary sb-topbar-btn" align="start" />

            <button type="button" class="secondary sb-topbar-btn"
              aria-expanded=${explorerOpen} aria-controls="sb-variable-explorer"
              onClick=${() => {
                if (explorerOpen) setTraceCell(null);
                setExplorerOpen(!explorerOpen);
              }}>Variables</button>

            <span class="sb-save-indicator ${saveState}" title=${`Last saved ${session.last_saved || ""}`}>
              ${saveState === "saving" ? "Saving…" : saveState === "error" ? "Save failed" : "Saved"}
            </span>

            <span
              class="sb-stats"
              title=${`Last pass: ${evaluatedCount} cell(s) evaluated in ${prettytime(totalNs)}`}
            >
              ${evaluatedCount} ${evaluatedCount === 1 ? "cell" : "cells"} · ${prettytime(totalNs)}
            </span>

            <span class="live ${connected ? "on" : "off"}">
              ${connected ? "Live" : "Reconnecting"}
            </span>
          </div>
        </header>

        <${SheetTabs}
          sheets=${session.sheets || []}
          activeSheet=${activeSheet}
          marks=${marks}
          onSelectSheet=${(name) => {
            setFocusCellId(null);
            setActiveSheet(name);
          }}
          onAddSheet=${handleAddSheet}
          onRenameSheet=${handleRenameSheet}
          onDeleteSheet=${handleDeleteSheet}
          onMoveSheet=${handleMoveSheet}
        />
      </div>

      ${closed
        ? html`
            <div class="sb-banner error">
              <div>
                <strong>Session shut down.</strong> This project is no longer running in Julia.
              </div>
              <a class="sb-home-link-btn" href="/">Return to Home</a>
            </div>
          `
        : null}

      ${session.import_error
        ? html`
            <div class="sb-banner error">
              <div>
                <strong>Module import error:</strong> ${session.import_error}
              </div>
              <button type="button" class="secondary" onClick=${() => setImportsOpen(true)}>
                Edit imports
              </button>
            </div>
          `
        : null}

      ${themeError
        ? html`
            <div class="sb-banner error">
              <div>
                <strong>Theme error:</strong> ${themeError}
              </div>
            </div>
          `
        : null}

      ${banner
        ? html`
            <div class="sb-banner ${banner.kind === "notice" ? "notice" : "error"}">
              <div>
                ${banner.title ? html`<strong>${banner.title}: </strong>` : null}
                ${banner.message}
                <${DiagnosticLinks} cellIds=${banner.cells} cells=${session.cells} onJump=${handleJumpToCell} />
              </div>
              <button
                type="button"
                class="secondary sb-dismiss-btn"
                onClick=${() => setBanner(null)}
                aria-label="Dismiss"
              >
                ✕
              </button>
            </div>
          `
        : null}

      <div class="sb-workspace">
      <main class="sb-canvas-scroll"
        onFocusIn=${(event) => setFocusedCell(event.target.closest(".sb-cell")?.dataset.cellId ?? null)}
        onFocusOut=${(event) => {
          if (!event.currentTarget.contains(event.relatedTarget)) setFocusedCell(null);
        }}>
        <div class="sb-canvas ${currentSheet?.kind === "summary" ? "sheet-summary" : "sheet-calculation"}">
          ${!currentSheet
            ? html`
                <div class="sb-empty-sheet">
                  <p>This project has no sheets yet.</p>
                  <div class="sb-add-bar">
                    <button type="button" onClick=${() => handleAddSheet(firstCalculationSheet, "calculation")}>
                      + Add Calculation Sheet
                    </button>
                    <button
                      type="button"
                      class="secondary"
                      onClick=${() => handleAddSheet("summary.jl", "summary")}
                    >
                      + Add Summary Sheet
                    </button>
                  </div>
                </div>
              `
            : html`
                <div class="sb-sheet-header">
                  <div class="sb-sheet-heading">
                    <span class="sb-sheet-kind-badge ${currentSheet.kind}">
                      ${currentSheet.kind === "summary" ? "Summary Sheet" : "Calculation Sheet"}
                    </span>
                    <span class="muted">
                      ${currentSheet.kind === "summary"
                        ? "Summary cells only. Summary code never feeds calculations."
                        : "Define inputs and Transform calculations. Press Shift+Enter to run, Ctrl+Enter to run and add below."}
                    </span>
                  </div>
                  ${currentSheet.kind === "summary"
                    ? html`
                        <div class="sb-sheet-actions">
                          <button type="button" class="secondary sb-print-btn" onClick=${handlePrintSheet}>
                            Print
                          </button>
                        </div>
                      `
                    : null}
                </div>

                ${activeCells.length === 0
                  ? html`
                      <div class="sb-empty-sheet">
                        <p>No cells in <code>${currentSheet.name}</code> yet.</p>
                      </div>
                    `
                  : html`
                      <div class="sb-cell-list">
                        ${activeCells.map(
                          (cell, index) => html`
                            <div
                              key=${cell.id}
                              class="sb-cell-slot"
                              data-width=${currentSheet.kind === "summary" ? summaryWidth(cell.metadata) : undefined}
                            >
                              <div
                                class="sb-drop-zone ${dragCellId ? "dragging" : ""} ${dropSlot === index ? "active" : ""}"
                                onDragOver=${(event) => {
                                  if (!dragCellId) return;
                                  event.preventDefault();
                                  setDropSlot(index);
                                }}
                                onDragLeave=${() => {
                                  if (dropSlot === index) setDropSlot(null);
                                }}
                                onDrop=${(event) => handleCellDrop(index, event)}
                              ></div>

                              <${Cell}
                                cell=${cell}
                                cells=${session.cells}
                                compatibleSheets=${compatibleSheets}
                                localCode=${localCodes[cell.id] ?? cell.code}
                                running=${runningIds.has(cell.id)}
                                focusAfterCreation=${focusCellId === cell.id}
                                isFirst=${index === 0}
                                dependency=${marks.get(cell.id)}
                                onChangeCode=${handleChangeCode}
                                onRunCell=${handleRunCell}
                                onRunAndAdd=${handleRunAndAdd}
                                onAddBefore=${(id) => handleAddRelative(id, -1)}
                                onAddAfter=${(id) => handleAddRelative(id, +1)}
                                onDelete=${handleDeleteCell}
                                onToggleFold=${handleToggleFold}
                                onToggleDisabled=${handleToggleDisabled}
                                onMoveSheet=${handleMoveCellToSheet}
                                onMoveDelta=${handleMoveCellDelta}
                                onFocusNeighbor=${handleFocusNeighbor}
                                onJump=${handleJumpToCell}
                                onOutputPage=${handleOutputPage}
                                onSetWidth=${handleSetCellWidth}
                                onDragStart=${handleCellDragStart}
                                onDragEnd=${() => {
                                  setDragCellId(null);
                                  setDropSlot(null);
                                }}
                              />
                            </div>
                          `,
                        )}

                        <div
                          class="sb-drop-zone tail ${dragCellId ? "dragging" : ""} ${dropSlot === activeCells.length ? "active" : ""}"
                          onDragOver=${(event) => {
                            if (!dragCellId) return;
                            event.preventDefault();
                            setDropSlot(activeCells.length);
                          }}
                          onDragLeave=${() => {
                            if (dropSlot === activeCells.length) setDropSlot(null);
                          }}
                          onDrop=${(event) => handleCellDrop(activeCells.length, event)}
                        ></div>
                      </div>
                    `}

                <div class="sb-add-bar">
                  <button
                    type="button"
                    class="secondary"
                    onClick=${() => handleAddCell(currentSheet.name)}
                  >
                    + Add cell
                  </button>
                </div>
              `}
        </div>
      </main>
      <${VariableExplorer}
        open=${explorerOpen}
        entries=${session.catalog ?? []}
        activeSheet=${currentSheet}
        marks=${marks}
        tracedCell=${tracedCell}
        onJump=${handleJumpToCell}
        onTrace=${setTraceCell}
      />
      </div>

      <${ImportsDrawer}
        open=${importsOpen}
        imports=${session.imports || []}
        importError=${session.import_error}
        saving=${importsSaving}
        onApply=${handleApplyImports}
        onClose=${() => setImportsOpen(false)}
      />
    </div>
  `;
}

initTheme().finally(() => {
  render(html`<${EditorApp} />`, document.getElementById("app"));
});
