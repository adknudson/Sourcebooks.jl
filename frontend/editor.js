import { h, render } from "preact";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "preact/hooks";
import htm from "htm";
import { createSessionConnection } from "./common/Connection.js";
import { dependencyGraph, dependencyMarks } from "./common/Dependencies.js";
import { prettytime } from "./common/TimeFormat.js";
import { summaryWidth } from "./common/Summary.js";
import { usePopoverPosition } from "./common/Popover.js";
import {
  EDGES,
  TOOL_DEFINITIONS,
  defaultLayout,
  edgeSize,
  findTool,
  hideAllTools,
  hideTool,
  moveTool,
  parseLayout,
  serializeLayout,
  setActiveTool,
  setEdgeSize,
  setSlotVisible,
  showTool,
  slotLabel,
  slotPlacementValue,
  toggleTool,
  toolDefinition,
  toolsForEdge,
  visibleSlots,
} from "./common/Layout.js";
import { SheetTabs } from "./components/SheetTabs.js";
import { Cell } from "./components/Cell.js";
import { DiagnosticLinks } from "./components/DiagnosticLinks.js";
import { ExplorerPanel } from "./components/ExplorerPanel.js";
import { ImportsPanel } from "./components/ImportsPanel.js";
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
  const [importsSaving, setImportsSaving] = useState(false);
  const [focusCellId, setFocusCellId] = useState(/** @type {string | null} */ (null));
  const [jumpCellId, setJumpCellId] = useState(/** @type {string | null} */ (null));
  const [dragCellId, setDragCellId] = useState(/** @type {string | null} */ (null));
  const [dropSlot, setDropSlot] = useState(/** @type {number | null} */ (null));
  const [focusedCell, setFocusedCell] = useState(/** @type {string | null} */ (null));
  const [traceCell, setTraceCell] = useState(/** @type {string | null} */ (null));
  const [themeError, setThemeError] = useState(() => getThemePayload()?.error || "");
  const [layout, setLayout] = useState(() => defaultLayout());
  const [layoutWarning, setLayoutWarning] = useState("");
  const [viewMenuOpen, setViewMenuOpen] = useState(false);
  const [narrow, setNarrow] = useState(() => window.matchMedia("(max-width: 720px)").matches);
  const [narrowTool, setNarrowTool] = useState(/** @type {string | null} */ (null));
  const [toolDrag, setToolDrag] = useState(/** @type {{ toolId: string, startX: number, startY: number, x: number, y: number, active: boolean } | null} */ (null));

  useEffect(() => {
    const unsubscribe = subscribeTheme((dark, next) => setThemeError(next?.error || ""));
    return () => {
      unsubscribe();
    };
  }, []);

  useEffect(() => {
    const query = window.matchMedia("(max-width: 720px)");
    const onChange = () => setNarrow(query.matches);
    query.addEventListener?.("change", onChange);
    return () => query.removeEventListener?.("change", onChange);
  }, []);

  const connectionRef = useRef(/** @type {ReturnType<typeof createSessionConnection> | null} */ (null));
  const sessionRef = useRef(session);
  const localCodesRef = useRef(localCodes);
  localCodesRef.current = localCodes;
  const pendingRuns = useRef(new Map());
  const layoutRef = useRef(layout);
  const layoutVersionRef = useRef(-1);
  const layoutLoadedRef = useRef(false);
  const suppressStripClickRef = useRef(0);
  const viewWrapRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewMenuRef = usePopoverPosition(viewMenuOpen, "start");

  const applyLayout = useCallback((next) => {
    layoutRef.current = next;
    setLayout(next);
  }, []);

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

    // A session snapshot can arrive after a newer layout message. The version
    // guard keeps that stale snapshot from overwriting the local layout.
    const storedVersion = nextSession.layout_version ?? 0;
    if (!layoutLoadedRef.current || storedVersion > layoutVersionRef.current) {
      layoutLoadedRef.current = true;
      layoutVersionRef.current = storedVersion;
      if (typeof nextSession.layout === "string" && nextSession.layout.length > 0) {
        const parsed = parseLayout(nextSession.layout);
        applyLayout(parsed.layout);
        setLayoutWarning(parsed.warning);
      } else {
        applyLayout(defaultLayout());
        setLayoutWarning("");
      }
    }
  }, [applyLayout, pruneDrafts]);

  const applyRemoteLayout = useCallback((text, version) => {
    if (Number.isFinite(version) && version <= layoutVersionRef.current) return;
    layoutLoadedRef.current = true;
    layoutVersionRef.current = Number.isFinite(version) ? version : layoutVersionRef.current;
    const parsed = parseLayout(text);
    applyLayout(parsed.layout);
    setLayoutWarning(parsed.warning);
  }, [applyLayout]);

  useEffect(() => {
    if (!initialSessionId) {
      setFatalError("Missing session id in the URL.");
      return;
    }

    const conn = createSessionConnection({
      sessionId: initialSessionId,
      onSession: applySessionSnapshot,
      onLayout: applyRemoteLayout,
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
  }, [applySessionSnapshot, applyRemoteLayout]);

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

  // A layout write is UI state. It must not touch the project save indicator or
  // the project files, so it does not go through sendAction.
  const saveLayout = useCallback((next) => {
    const conn = connectionRef.current;
    if (!conn) return;
    conn.send("set_layout", { layout: serializeLayout(next) })
      .then((reply) => {
        if (reply?.layout_version) {
          layoutVersionRef.current = Math.max(layoutVersionRef.current, reply.layout_version);
        }
        if (reply?.warning) setLayoutWarning(reply.warning);
      })
      .catch((err) => {
        setLayoutWarning(err?.message || "The layout could not be saved.");
      });
  }, []);

  const updateLayout = useCallback((mutator, { persist = true } = {}) => {
    const next = mutator(layoutRef.current);
    if (next === layoutRef.current) return next;
    applyLayout(next);
    if (persist) saveLayout(next);
    return next;
  }, [applyLayout, saveLayout]);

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

  const selectSheet = useCallback((name) => {
    setFocusCellId(null);
    setActiveSheet(name);
  }, []);

  const showToolById = useCallback((toolId) => {
    if (narrow) {
      setNarrowTool(toolId);
      return;
    }
    updateLayout((current) => showTool(current, toolId));
  }, [narrow, updateLayout]);

  const toggleToolById = useCallback((toolId) => {
    if (narrow) {
      setNarrowTool((current) => (current === toolId ? null : toolId));
      return;
    }
    updateLayout((current) => toggleTool(current, toolId));
  }, [narrow, updateLayout]);

  const setToolPlacement = useCallback((toolId, value) => {
    if (value === "hidden") {
      updateLayout((current) => hideTool(current, toolId));
      return;
    }
    const [edge, rawIndex] = value.split(":");
    updateLayout((current) => moveTool(current, toolId, edge, Number(rawIndex)));
  }, [updateLayout]);

  const beginSplitterDrag = useCallback((edge, event) => {
    event.preventDefault();
    event.currentTarget.setPointerCapture?.(event.pointerId);
    const startX = event.clientX;
    const startY = event.clientY;
    const startSize = edgeSize(layoutRef.current, edge);

    const onMove = (/** @type {PointerEvent} */ moveEvent) => {
      const delta = edge === "right"
        ? startX - moveEvent.clientX
        : edge === "bottom"
          ? startY - moveEvent.clientY
          : moveEvent.clientX - startX;
      updateLayout((current) => setEdgeSize(current, edge, startSize + delta), { persist: false });
    };
    const onUp = () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onUp);
      saveLayout(layoutRef.current);
    };
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onUp);
  }, [saveLayout, updateLayout]);

  const onSplitterKey = useCallback((edge, event) => {
    const step = 20;
    let delta = 0;
    if (edge === "bottom") {
      if (event.key === "ArrowUp") delta = step;
      else if (event.key === "ArrowDown") delta = -step;
    } else if (event.key === "ArrowLeft") {
      delta = edge === "right" ? step : -step;
    } else if (event.key === "ArrowRight") {
      delta = edge === "right" ? -step : step;
    }
    if (delta === 0) return;
    event.preventDefault();
    updateLayout((current) => setEdgeSize(current, edge, edgeSize(current, edge) + delta));
  }, [updateLayout]);

  const hideSlot = useCallback((edge, index) => {
    updateLayout((current) => setSlotVisible(current, edge, index, false));
    // Return focus to the edge strip so keyboard users keep their place.
    requestAnimationFrame(() => {
      document.querySelector(`.sb-strip-${edge} .sb-strip-btn`)?.focus();
    });
  }, [updateLayout]);

  // Tool drag uses pointer events, while cell and sheet drag keep HTML5 DnD.
  useEffect(() => {
    if (!toolDrag) return;
    const onMove = (/** @type {PointerEvent} */ event) => {
      setToolDrag((current) => {
        if (!current) return current;
        const distance = Math.hypot(event.clientX - current.startX, event.clientY - current.startY);
        return { ...current, x: event.clientX, y: event.clientY, active: current.active || distance > 5 };
      });
    };
    const onUp = (/** @type {PointerEvent} */ event) => {
      if (toolDrag.active) {
        const target = document.elementFromPoint(event.clientX, event.clientY)
          ?.closest?.("[data-tool-drop]");
        if (target) {
          const edge = target.getAttribute("data-tool-drop") || "";
          const index = Number(target.getAttribute("data-tool-slot"));
          if (EDGES.includes(edge) && Number.isInteger(index)) {
            updateLayout((current) => moveTool(current, toolDrag.toolId, edge, index));
          }
        }
        suppressStripClickRef.current = Date.now() + 250;
      }
      setToolDrag(null);
    };
    window.addEventListener("pointermove", onMove);
    window.addEventListener("pointerup", onUp);
    window.addEventListener("pointercancel", onUp);
    return () => {
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onUp);
    };
  }, [toolDrag, updateLayout]);

  useEffect(() => {
    if (!viewMenuOpen) return;
    const onDown = (/** @type {MouseEvent} */ event) => {
      if (viewWrapRef.current && !viewWrapRef.current.contains(event.target)) {
        setViewMenuOpen(false);
      }
    };
    const onKey = (/** @type {KeyboardEvent} */ event) => {
      if (event.key === "Escape") setViewMenuOpen(false);
    };
    document.addEventListener("mousedown", onDown);
    document.addEventListener("keydown", onKey);
    return () => {
      document.removeEventListener("mousedown", onDown);
      document.removeEventListener("keydown", onKey);
    };
  }, [viewMenuOpen]);

  // Alt+1…9 toggles tools by registry order. Ctrl+Shift+F12 hides all tools.
  useEffect(() => {
    const onKeyDown = (/** @type {KeyboardEvent} */ event) => {
      if (event.ctrlKey && event.shiftKey && event.key === "F12") {
        event.preventDefault();
        if (!narrow) updateLayout((current) => hideAllTools(current));
        return;
      }
      if (!event.altKey || event.ctrlKey || event.metaKey) return;
      const match = /^Digit([1-9])$/.exec(event.code);
      if (!match) return;
      const tool = TOOL_DEFINITIONS[Number(match[1]) - 1];
      if (!tool) return;
      event.preventDefault();
      toggleToolById(tool.id);
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [narrow, toggleToolById, updateLayout]);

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

  const toolTitle = (toolId) => toolDefinition(toolId)?.title ?? toolId;

  const renderToolBody = (toolId) => {
    if (toolId === "explorer") {
      return html`
        <${ExplorerPanel}
          sheets=${session.sheets || []}
          activeSheet=${activeSheet}
          onSelect=${selectSheet}
        />
      `;
    }
    if (toolId === "imports") {
      return html`
        <${ImportsPanel}
          imports=${session.imports || []}
          importError=${session.import_error}
          saving=${importsSaving}
          onApply=${handleApplyImports}
        />
      `;
    }
    if (toolId === "variables") {
      return html`
        <${VariableExplorer}
          entries=${session.catalog ?? []}
          activeSheet=${currentSheet}
          marks=${marks}
          tracedCell=${tracedCell}
          onJump=${handleJumpToCell}
          onTrace=${setTraceCell}
        />
      `;
    }
    return html`<p class="muted">Unknown tool: ${toolId}</p>`;
  };

  const renderSlot = (edge, slot, index) => {
    const activeId = slot.active && slot.tools.includes(slot.active) ? slot.active : slot.tools[0];
    return html`
      <section class="sb-tool-slot" key=${`${edge}-${index}`} aria-label=${toolTitle(activeId)}>
        <header class="sb-tool-header">
          ${slot.tools.length > 1
            ? html`
                <div class="sb-tool-tabs" role="tablist">
                  ${slot.tools.map((toolId) => html`
                    <button
                      type="button"
                      role="tab"
                      key=${toolId}
                      class="sb-tool-tab ${toolId === activeId ? "active" : ""}"
                      aria-selected=${toolId === activeId}
                      onClick=${() => updateLayout((current) => setActiveTool(current, edge, index, toolId))}
                    >${toolTitle(toolId)}</button>
                  `)}
                </div>
              `
            : html`<h2 class="sb-tool-title">${toolTitle(activeId)}</h2>`}
          <button
            type="button"
            class="secondary sb-tool-close"
            aria-label=${`Hide ${toolTitle(activeId)}`}
            title="Hide tool"
            onClick=${() => hideSlot(edge, index)}
          >✕</button>
        </header>
        <div class="sb-tool-body">${renderToolBody(activeId)}</div>
      </section>
    `;
  };

  const renderStrip = (edge) => {
    const entries = toolsForEdge(layout, edge);
    if (entries.length === 0) return null;
    return html`
      <div class="sb-strip sb-strip-${edge}" role="toolbar" aria-label=${`${edge} tools`}>
        ${entries.map(({ toolId, slot }) => {
          const definition = toolDefinition(toolId);
          const active = slot.visible && slot.active === toolId;
          return html`
            <button
              type="button"
              key=${toolId}
              class="sb-strip-btn ${active ? "active" : ""}"
              aria-pressed=${active}
              aria-label=${toolTitle(toolId)}
              title=${toolTitle(toolId)}
              onPointerDown=${(event) => {
                if (event.button !== 0) return;
                setToolDrag({
                  toolId,
                  startX: event.clientX,
                  startY: event.clientY,
                  x: event.clientX,
                  y: event.clientY,
                  active: false,
                });
              }}
              onClick=${() => {
                if (Date.now() < suppressStripClickRef.current) return;
                toggleToolById(toolId);
              }}
            >${definition?.icon ?? "◆"}</button>
          `;
        })}
      </div>
    `;
  };

  const renderEdgeSlots = (edge) => {
    const slots = visibleSlots(layout, edge);
    if (slots.length === 0) return null;
    return html`
      <div class="sb-edge-slots">
        ${slots.map(({ slot, index }) => renderSlot(edge, slot, index))}
      </div>
    `;
  };

  const leftSize = edgeSize(layout, "left");
  const rightSize = edgeSize(layout, "right");
  const bottomSize = edgeSize(layout, "bottom");

  const dropTargets = html`
    <div class="sb-tool-drop-overlay">
      ${EDGES.map((edge) => html`
        <div class="sb-tool-drop-edge sb-tool-drop-${edge}">
          ${(edge === "bottom" ? [0] : [0, 1]).map((index) => html`
            <div
              class="sb-tool-drop-target"
              data-tool-drop=${edge}
              data-tool-slot=${index}
            >${slotLabel(edge, index)}</div>
          `)}
        </div>
      `)}
    </div>
  `;

  return html`
    <div class="sb-editor-shell ${narrow ? "sb-narrow" : ""}">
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

            <div class="sb-view-wrap" ref=${viewWrapRef}>
              <button
                type="button"
                class="secondary sb-topbar-btn ${session.import_error ? "has-error" : ""}"
                aria-expanded=${viewMenuOpen}
                aria-haspopup="menu"
                onClick=${() => setViewMenuOpen((open) => !open)}
                title="Show, hide, and place tool windows"
              >
                View
                ${session.import_error
                  ? html`<span class="sb-tab-dot error" title="Module import error"></span>`
                  : null}
              </button>
              ${viewMenuOpen
                ? html`
                    <div class="sb-popover-menu sb-view-menu" ref=${viewMenuRef} role="menu">
                      <div class="sb-menu-label">Tool windows</div>
                      ${TOOL_DEFINITIONS.map((tool) => {
                        const found = findTool(layout, tool.id);
                        const openNow = Boolean(found?.slot.visible);
                        return html`
                          <div class="sb-view-menu-row" role="none" key=${tool.id}>
                            <span class="sb-view-menu-title">${tool.title}</span>
                            ${narrow
                              ? html`
                                  <button
                                    type="button"
                                    role="menuitem"
                                    onClick=${() => {
                                      setNarrowTool(tool.id);
                                      setViewMenuOpen(false);
                                    }}
                                  >Open</button>
                                `
                              : html`
                                  <select
                                    class="sb-view-menu-select"
                                    aria-label=${`Placement for ${tool.title}`}
                                    value=${slotPlacementValue(layout, tool.id)}
                                    onChange=${(event) => setToolPlacement(tool.id, event.currentTarget.value)}
                                  >
                                    <option value="left:0">Left top</option>
                                    <option value="left:1">Left bottom</option>
                                    <option value="right:0">Right top</option>
                                    <option value="right:1">Right bottom</option>
                                    <option value="bottom:0">Bottom</option>
                                    <option value="hidden">Hidden</option>
                                  </select>
                                  <button
                                    type="button"
                                    role="menuitem"
                                    onClick=${() => {
                                      toggleToolById(tool.id);
                                      setViewMenuOpen(false);
                                    }}
                                  >${openNow ? "Hide" : "Show"}</button>
                                `}
                          </div>
                        `;
                      })}
                      <div class="sb-menu-divider"></div>
                      <button
                        type="button"
                        role="menuitem"
                        onClick=${() => {
                          if (!narrow) updateLayout((current) => hideAllTools(current));
                          setNarrowTool(null);
                          setViewMenuOpen(false);
                        }}
                      >Hide all tools</button>
                      ${narrow
                        ? null
                        : html`
                            <div class="sb-menu-hint">
                              Alt+1…${TOOL_DEFINITIONS.length} toggles tools. Ctrl+Shift+F12 hides all.
                            </div>
                          `}
                    </div>
                  `
                : null}
            </div>

            <${ThemePicker} buttonClass="secondary sb-topbar-btn" align="start" />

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
          onSelectSheet=${selectSheet}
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
              <button type="button" class="secondary" onClick=${() => showToolById("imports")}>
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

      ${layoutWarning
        ? html`
            <div class="sb-banner notice">
              <div><strong>Layout:</strong> ${layoutWarning}</div>
              <button
                type="button"
                class="secondary sb-dismiss-btn"
                onClick=${() => setLayoutWarning("")}
                aria-label="Dismiss"
              >✕</button>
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
        ${narrow
          ? null
          : html`
              <div class="sb-side sb-side-left">
                ${renderStrip("left")}
                ${leftSize > 0
                  ? html`
                      <div class="sb-edge-pane" style=${`flex: 0 0 ${leftSize}px;`}>
                        ${renderEdgeSlots("left")}
                      </div>
                      <div
                        class="sb-splitter sb-splitter-vertical"
                        role="separator"
                        aria-orientation="vertical"
                        aria-label="Resize left tool windows"
                        tabIndex="0"
                        onPointerDown=${(event) => beginSplitterDrag("left", event)}
                        onKeyDown=${(event) => onSplitterKey("left", event)}
                      ></div>
                    `
                  : null}
              </div>
            `}

        <div class="sb-center">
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

          ${narrow
            ? null
            : html`
                ${bottomSize > 0
                  ? html`
                      <div
                        class="sb-splitter sb-splitter-horizontal"
                        role="separator"
                        aria-orientation="horizontal"
                        aria-label="Resize bottom tool windows"
                        tabIndex="0"
                        onPointerDown=${(event) => beginSplitterDrag("bottom", event)}
                        onKeyDown=${(event) => onSplitterKey("bottom", event)}
                      ></div>
                      <div class="sb-edge-pane sb-edge-bottom" style=${`flex: 0 0 ${bottomSize}px;`}>
                        ${renderEdgeSlots("bottom")}
                      </div>
                    `
                  : null}
                ${renderStrip("bottom")}
              `}
        </div>

        ${narrow
          ? null
          : html`
              <div class="sb-side sb-side-right">
                ${rightSize > 0
                  ? html`
                      <div
                        class="sb-splitter sb-splitter-vertical"
                        role="separator"
                        aria-orientation="vertical"
                        aria-label="Resize right tool windows"
                        tabIndex="0"
                        onPointerDown=${(event) => beginSplitterDrag("right", event)}
                        onKeyDown=${(event) => onSplitterKey("right", event)}
                      ></div>
                      <div class="sb-edge-pane" style=${`flex: 0 0 ${rightSize}px;`}>
                        ${renderEdgeSlots("right")}
                      </div>
                    `
                  : null}
                ${renderStrip("right")}
              </div>
            `}
      </div>

      ${toolDrag?.active
        ? html`
            ${dropTargets}
            <div
              class="sb-tool-drag-ghost"
              style=${`left: ${toolDrag.x}px; top: ${toolDrag.y}px;`}
            >${toolTitle(toolDrag.toolId)}</div>
          `
        : null}

      ${narrow && narrowTool
        ? html`
            <div class="sb-drawer-backdrop" onClick=${() => setNarrowTool(null)}>
              <aside
                class="sb-drawer sb-tool-drawer"
                role="dialog"
                aria-label=${toolTitle(narrowTool)}
                onClick=${(event) => event.stopPropagation()}
              >
                <div class="sb-drawer-header">
                  <h2>${toolTitle(narrowTool)}</h2>
                  <button
                    type="button"
                    class="secondary sb-close-btn"
                    onClick=${() => setNarrowTool(null)}
                    aria-label="Close"
                  >✕</button>
                </div>
                <div class="sb-tool-body">${renderToolBody(narrowTool)}</div>
              </aside>
            </div>
          `
        : null}
    </div>
  `;
}

initTheme().finally(() => {
  render(html`<${EditorApp} />`, document.getElementById("app"));
});
