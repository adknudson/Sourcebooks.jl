import { h, render } from "preact";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "preact/hooks";
import htm from "htm";
import { createSessionConnection } from "./common/Connection.js";
import {
  captureDeletedCell,
  createUndoDeleteNotice,
  undoDeletePayload,
} from "./common/UndoDelete.js";
import { mergeSession } from "./common/Session.js";
import { cellSource, pruneCellDrafts } from "./common/CellDrafts.js";
import { dropSlotForY } from "./common/CellDrop.js";
import { dependencyGraph, dependencyMarks } from "./common/Dependencies.js";
import { prettytime } from "./common/TimeFormat.js";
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
  moveToolRelative,
  parseLayout,
  resizeSlotBoundary,
  serializeLayout,
  setActiveTool,
  setEdgeSize,
  setFormatOnSave,
  setSlotVisible,
  showTool,
  slotLabel,
  slotPlacementValue,
  toggleTool,
  toolDefinition,
  toolsForEdge,
  visibleSlotFractions,
} from "./common/Layout.js";
import {
  activeGroupOf,
  activeTabOf,
  allGroups,
  closeGroup,
  closeSheetTabs,
  closeTab,
  findGroup,
  focusGroup,
  moveTab,
  moveTabSplit,
  openDocument,
  pinTab,
  removeMissingSheets,
  renameSheetTabs,
  reorderTab,
  setActiveTab,
  sheetTab,
  tabKey,
} from "./common/Editors.js";
import { SolutionView } from "./components/SolutionView.js";
import { dropSide, setTransparentDragImage } from "./common/Drag.js";
import { Cell } from "./components/Cell.js";
import { DiagnosticLinks } from "./components/DiagnosticLinks.js";
import { DocsPanel } from "./components/DocsPanel.js";
import { ImportsPanel } from "./components/ImportsPanel.js";
import { ProcessPanel } from "./components/ProcessPanel.js";
import { ProjectTomlEditor } from "./components/ProjectTomlEditor.js";
import { ProjectTree } from "./components/ProjectTree.js";
import { TextViewer } from "./components/TextViewer.js";
import { VariableExplorer } from "./components/VariableExplorer.js";
import { VisualValueEditor } from "./components/VisualValueEditor.js";
import { ThemePicker } from "./components/ThemePicker.js";
import { setupMathJax } from "./common/SetupMathJax.js";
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

const MAX_PKG_LINES = 2000;

function fileViewKey(groupId, path) {
  return JSON.stringify([groupId, path]);
}

function sheetNamesOf(currentSession) {
  return (currentSession?.sheets || []).map((sheet) => sheet.name);
}

function cellDropSlot(event) {
  const cells = event.currentTarget.querySelectorAll(".sb-cell-slot > .sb-cell");
  const rects = Array.from(cells, (cell) => cell.getBoundingClientRect());
  return dropSlotForY(rects, event.clientY);
}

function closestGroupTab(event) {
  const target = event.target;
  return target && typeof target.closest === "function"
    ? target.closest(".sb-group-tab")
    : null;
}

function tabDropZone(event) {
  const group = event.currentTarget;
  const rect = group.getBoundingClientRect();
  const header = group.querySelector(":scope > .sb-group-header");
  const headerBottom = header ? header.getBoundingClientRect().bottom : rect.top;
  if (event.clientY <= headerBottom) return "center";
  const x = (event.clientX - rect.left) / Math.max(1, rect.width);
  const y = (event.clientY - headerBottom) / Math.max(1, rect.bottom - headerBottom);
  const edge = 0.25;
  if (x < edge) return "left";
  if (x > 1 - edge) return "right";
  if (y < edge) return "top";
  if (y > 1 - edge) return "bottom";
  return "center";
}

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
  const [localCodes, setLocalCodes] = useState(/** @type {Record<string, string>} */ ({}));
  const [formatEdits, setFormatEdits] = useState(
    /** @type {Record<string, { code: string, token: number }>} */ ({}),
  );
  const [runningIds, setRunningIds] = useState(() => new Set());
  const [saveState, setSaveState] = useState(/** @type {"saved" | "saving" | "error"} */ ("saved"));
  const [connected, setConnected] = useState(false);
  const [closed, setClosed] = useState(false);
  const [fatalError, setFatalError] = useState("");
  const [banner, setBanner] = useState(/** @type {{ kind: string, title?: string, message: string, cells?: string[] } | null} */ (null));
  const [undoNotice, setUndoNotice] = useState(/** @type {{ cell: any, restoring: boolean, error: string } | null} */ (null));
  const undoDelete = useMemo(() => createUndoDeleteNotice(setUndoNotice, (err) => formatActionError(err).message), []);
  const [importsSaving, setImportsSaving] = useState(false);
  const [importsDraft, setImportsDraft] = useState(null);
  const [importsError, setImportsError] = useState("");
  const importsApplyRef = useRef(null);
  const environmentJobsRef = useRef(new Map());
  const [projectTomlOpen, setProjectTomlOpen] = useState(false);
  const [restarting, setRestarting] = useState(false);
  const [startingProject, setStartingProject] = useState(false);
  const [focusCell, setFocusCell] = useState(/** @type {{ groupId: string, cellId: string } | null} */ (null));
  const [jumpTarget, setJumpTarget] = useState(/** @type {{ groupId: string, cellId: string } | null} */ (null));
  const [dragCellId, setDragCellId] = useState(/** @type {string | null} */ (null));
  const [dropSlot, setDropSlot] = useState(/** @type {number | null} */ (null));
  const [draggedTab, setDraggedTab] = useState(/** @type {{ groupId: string, key: string } | null} */ (null));
  const [tabDropTarget, setTabDropTarget] = useState(
    /** @type {{ groupId: string, zone: string } | null} */ (null),
  );
  const [tabReorderTarget, setTabReorderTarget] = useState(
    /** @type {{ groupId: string, key: string, position: "before" | "after" } | null} */ (null),
  );
  const [focusedCell, setFocusedCell] = useState(/** @type {string | null} */ (null));
  const [traceCell, setTraceCell] = useState(/** @type {string | null} */ (null));
  const [valueEditTarget, setValueEditTarget] = useState(/** @type {{ name: string, kind: string, anchor: Element | null } | null} */ (null));
  const [themeError, setThemeError] = useState(() => getThemePayload()?.error || "");
  const [layout, setLayout] = useState(() => defaultLayout());
  const [layoutWarning, setLayoutWarning] = useState("");
  const [viewMenuOpen, setViewMenuOpen] = useState(false);
  const [narrow, setNarrow] = useState(() => window.matchMedia("(max-width: 720px)").matches);
  const [narrowTool, setNarrowTool] = useState(/** @type {string | null} */ (null));
  const [toolDrag, setToolDrag] = useState(/** @type {{ toolId: string, startX: number, startY: number, x: number, y: number, active: boolean } | null} */ (null));
  const [toolIconTarget, setToolIconTarget] = useState(
    /** @type {{ edge: string, toolId: string, position: "before" | "after" } | null} */ (null),
  );
  const [fileDocs, setFileDocs] = useState(() => new Map());
  const [dirtyFiles, setDirtyFiles] = useState(() => new Set());
  const [projectTree, setProjectTree] = useState(/** @type {any} */ (null));
  const [treeLoading, setTreeLoading] = useState(false);
  const [treeError, setTreeError] = useState("");
  const [treeTruncated, setTreeTruncated] = useState(false);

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
  const completionSymbolsRef = useRef(/** @type {Promise<any> | null} */ (null));
  const docsRequestRef = useRef(0);
  const docsTimerRef = useRef(/** @type {number | null} */ (null));
  const docsCursorRef = useRef("");
  const [docsState, setDocsState] = useState(/** @type {any} */ (null));
  const pkgBufferRef = useRef(/** @type {string[]} */ ([]));
  const pkgFlushRef = useRef(0);
  const pkgJobRef = useRef(0);
  const [pkg, setPkg] = useState(/** @type {{ label: string, status: string, lines: string[] }} */ (
    { label: "", status: "idle", lines: [] }
  ));
  const [pkgExpanded, setPkgExpanded] = useState(false);
  const layoutRef = useRef(layout);
  const layoutVersionRef = useRef(-1);
  const layoutLoadedRef = useRef(false);
  const fileDocsRef = useRef(fileDocs);
  fileDocsRef.current = fileDocs;
  const dirtyFilesRef = useRef(dirtyFiles);
  dirtyFilesRef.current = dirtyFiles;
  const fileRequests = useRef(new Map());
  const fileViewStates = useRef(new Map());
  const suppressStripClickRef = useRef(0);
  const viewWrapRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const workspaceRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const dropOverlayRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const viewMenuRef = usePopoverPosition(viewMenuOpen, "start");

  const draggingTool = Boolean(toolDrag?.active);

  useLayoutEffect(() => {
    if (!draggingTool) return;
    const overlay = dropOverlayRef.current;
    const workspace = workspaceRef.current;
    if (!overlay || !workspace) return;

    const rem = parseFloat(getComputedStyle(document.documentElement).fontSize) || 16;
    const leftWidth = workspace.querySelector(".sb-side-left")?.getBoundingClientRect().width ?? 0;
    const rightWidth = workspace.querySelector(".sb-side-right")?.getBoundingClientRect().width ?? 0;
    const gap = rem;
    const leftEdge = Math.max(18 * rem, leftWidth);
    const rightEdge = Math.max(18 * rem, rightWidth);
    overlay.style.setProperty("--sb-left-drop-width", `${Math.max(15 * rem, leftEdge - 3 * rem)}px`);
    overlay.style.setProperty("--sb-right-drop-width", `${Math.max(15 * rem, rightEdge - 3 * rem)}px`);
    overlay.style.setProperty("--sb-bottom-drop-left", `${leftEdge + gap}px`);
    overlay.style.setProperty("--sb-bottom-drop-right", `${rightEdge + gap}px`);
  }, [draggingTool, layout, narrow]);

  const applyLayout = useCallback((next) => {
    layoutRef.current = next;
    setLayout(next);
  }, []);

  const pruneDrafts = useCallback((nextSession) => {
    setLocalCodes((prev) => pruneCellDrafts(
      prev,
      nextSession.cells ?? {},
      (cellId) => pendingRuns.current.has(cellId),
    ));
  }, []);

  const applySessionFrame = useCallback((nextSession, frame) => {
    if (!nextSession) return;
    const structural = frame?.kind === "structural" || !sessionRef.current;
    const merged = structural
      ? nextSession
      : mergeSession(sessionRef.current, nextSession);

    sessionRef.current = merged;
    setSession(merged);
    setFatalError("");
    setClosed(false);
    pruneDrafts(merged);

    // A value or status frame leaves the layout and title alone.
    if (!structural) return;

    document.title = `${merged.name} — Sourcebooks`;

    const storedVersion = merged.layout_version ?? 0;
    let nextLayout = layoutRef.current;
    if (!layoutLoadedRef.current || storedVersion > layoutVersionRef.current) {
      layoutLoadedRef.current = true;
      layoutVersionRef.current = storedVersion;
      const sheetNames = sheetNamesOf(merged);
      const parsed = parseLayout(merged.layout, sheetNames[0]);
      const editors = removeMissingSheets(parsed.layout.editors, sheetNames);
      nextLayout = { ...parsed.layout, editors };
      setLayoutWarning(parsed.warning);
    }
    if (nextLayout !== layoutRef.current) {
      applyLayout(nextLayout);
    }
  }, [applyLayout, pruneDrafts]);

  const applyRemoteLayout = useCallback((text, version) => {
    if (Number.isFinite(version) && version <= layoutVersionRef.current) return;
    layoutLoadedRef.current = true;
    layoutVersionRef.current = Number.isFinite(version) ? version : layoutVersionRef.current;
    const sheetNames = sheetNamesOf(sessionRef.current);
    const parsed = parseLayout(text, sheetNames[0]);
    const editors = removeMissingSheets(parsed.layout.editors, sheetNames);
    applyLayout(editors === parsed.layout.editors ? parsed.layout : { ...parsed.layout, editors });
    setLayoutWarning(parsed.warning);
  }, [applyLayout]);

  // Package lines arrive one message at a time. Buffer them to one frame, so a
  // fast install does not re-render the terminal per line.
  const flushPackageLines = useCallback(() => {
    pkgFlushRef.current = 0;
    const pending = pkgBufferRef.current;
    if (pending.length === 0) return;
    pkgBufferRef.current = [];
    setPkg((prev) => {
      const lines = prev.lines.concat(pending);
      if (lines.length > MAX_PKG_LINES) lines.splice(0, lines.length - MAX_PKG_LINES);
      return { ...prev, status: "running", lines };
    });
  }, []);

  const finishImports = useCallback((error = "") => {
    const applying = importsApplyRef.current;
    if (!applying) return;
    importsApplyRef.current = null;
    setImportsSaving(false);
    setSaveState(error ? "error" : "saved");
    setImportsError(error);
    if (!error) setImportsDraft((draft) => draft === applying.draft ? null : draft);
    setBanner(error ? formatActionError(new Error(error)) : null);
  }, []);

  const handlePackageMessage = useCallback((message) => {
    if (message.job < pkgJobRef.current) return;
    if (message.job > pkgJobRef.current || message.type === "pkg_state") {
      pkgJobRef.current = message.job;
      pkgBufferRef.current = [];
      setPkg({ label: message.label, status: message.status || "running", lines: message.lines || [] });
    }
    if (message.type === "pkg_output") {
      pkgBufferRef.current.push(message.line ?? "");
      if (!pkgFlushRef.current) {
        pkgFlushRef.current = requestAnimationFrame(flushPackageLines);
      }
    } else if (message.type === "pkg_done") {
      flushPackageLines();
      setPkg((prev) => ({
        ...prev,
        label: message.label || prev.label,
        status: message.status || "ok",
      }));
    }
    if (message.status && message.status !== "running") {
      const pending = environmentJobsRef.current.get(message.job);
      if (pending) {
        environmentJobsRef.current.delete(message.job);
        if (message.status === "ok") {
          pending.resolve(message);
        } else {
          pending.reject(new Error(
            "Could not update the package environment. The previous files were restored. See the package output in the Imports pane.",
          ));
        }
      }
    }
    const applying = importsApplyRef.current;
    if (applying?.job === message.job && message.status && message.status !== "running") {
      finishImports(message.status === "ok" ? "" : "Could not apply imports. See the package output in the Imports pane.");
    } else if (applying?.job != null && applying.job < message.job) {
      finishImports("Could not confirm the import result. Check the saved imports before applying again.");
    }
  }, [finishImports, flushPackageLines]);

  useEffect(() => () => {
    if (pkgFlushRef.current) cancelAnimationFrame(pkgFlushRef.current);
  }, []);

  useEffect(() => {
    if (!initialSessionId) {
      setFatalError("Missing session id in the URL.");
      return;
    }

    const conn = createSessionConnection({
      sessionId: initialSessionId,
      onSession: applySessionFrame,
      onLayout: applyRemoteLayout,
      onPackage: handlePackageMessage,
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
  }, [applySessionFrame, applyRemoteLayout, handlePackageMessage]);

  const sendAction = useCallback(async (type, payload = {}, { quiet = false } = {}) => {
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
      // The undo notice shows its own failure text, so it asks for no banner.
      if (!quiet) setBanner(formatActionError(err));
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

  const updateEditors = useCallback((mutator) => {
    updateLayout((current) => {
      const editors = mutator(current.editors);
      return editors === current.editors ? current : { ...current, editors };
    });
  }, [updateLayout]);

  // Read-only requests stay outside the save indicator and the project lock.
  const request = useCallback(async (type, payload = {}) => {
    const conn = connectionRef.current;
    if (!conn) throw new Error("Not connected to the server.");
    return conn.send(type, payload);
  }, []);

  // Completion is read-only. The editor source catches failures, so a slow
  // request never blocks typing.
  const requestCompletion = useCallback(
    (payload) => request("complete", payload),
    [request],
  );

  // Syntax diagnostics are read-only and stay outside the save indicator.
  const requestDiagnostics = useCallback(
    (payload) => request("diagnostics", payload),
    [request],
  );

  // Julia owns the LaTeX and emoji tables. Fetch them once per editor and share
  // the promise between cells.
  const requestCompletionSymbols = useCallback(() => {
    if (!completionSymbolsRef.current) {
      completionSymbolsRef.current = request("complete_symbols")
        .then((reply) => ({ latex: reply.latex || {}, emoji: reply.emoji || {} }))
        .catch((err) => {
          completionSymbolsRef.current = null;
          throw err;
        });
    }
    return completionSymbolsRef.current;
  }, [request]);

  // Docs lookups are read-only, so they stay outside the save indicator.
  const loadDocs = useCallback(async (query) => {
    const text = String(query || "").trim();
    if (!text) return;
    const ticket = ++docsRequestRef.current;
    setDocsState((prev) => ({
      query: text,
      title: prev?.query === text ? prev.title : "",
      body: prev?.query === text ? prev.body : null,
      suggestions: prev?.query === text ? prev.suggestions : [],
      loading: true,
      error: "",
    }));
    try {
      const reply = await request("docs", { query: text });
      if (docsRequestRef.current !== ticket) return;
      setDocsState({
        query: reply.query || text,
        title: reply.title || "",
        body: reply.body ?? null,
        suggestions: reply.suggestions ?? [],
        loading: false,
        error: "",
      });
    } catch (err) {
      if (docsRequestRef.current !== ticket) return;
      setDocsState((prev) => ({
        query: text,
        title: prev?.title || "",
        body: prev?.body ?? null,
        suggestions: prev?.suggestions ?? [],
        loading: false,
        error: err?.message || "Could not look up docs.",
      }));
    }
  }, [request]);

  const docsVisible = useCallback(() => {
    const found = findTool(layoutRef.current, "docs");
    return Boolean(found && found.slot.visible);
  }, []);

  // A hidden pane ignores cursor moves. The last name is kept, so opening the
  // pane later can still use it.
  const handleCursorQuery = useCallback((query) => {
    const text = String(query || "").trim();
    if (!text || text === docsCursorRef.current) return;
    docsCursorRef.current = text;
    if (!docsVisible()) return;
    clearTimeout(docsTimerRef.current);
    docsTimerRef.current = setTimeout(() => loadDocs(text), 350);
  }, [docsVisible, loadDocs]);

  useEffect(() => () => clearTimeout(docsTimerRef.current), []);

  // Load the server buffer after reconnect so the editor can finish a pending Apply.
  useEffect(() => {
    if (connected) request("get_pkg_state").then(handlePackageMessage).catch(() => {});
  }, [connected, handlePackageMessage, request]);

  const refreshProjectTree = useCallback(async () => {
    setTreeLoading(true);
    setTreeError("");
    try {
      const reply = await request("list_project_files");
      setProjectTree(reply.tree ?? null);
      setTreeTruncated(Boolean(reply.truncated));
    } catch (err) {
      setTreeError(err?.message || "Could not list project files.");
    } finally {
      setTreeLoading(false);
    }
  }, [request]);

  const loadFile = useCallback(async (path, { reload = false } = {}) => {
    if (!path || fileRequests.current.has(path)) return;
    const previous = fileDocsRef.current.get(path);
    if (previous && !reload) return;
    const pending = Symbol(path);
    fileRequests.current.set(path, pending);
    const data = previous?.data;
    setFileDocs((prev) => new Map(prev).set(path, { ...previous, loading: true, error: "" }));
    let entry;
    try {
      const reply = await request("read_text_file", { path });
      const changed = data && (
        data.revision !== reply.revision ||
        data.size !== reply.size ||
        data.text !== reply.text ||
        data.binary !== reply.binary ||
        data.invalid_utf8 !== reply.invalid_utf8
      );
      entry = changed ? { data, pending: reply } : { data: reply };
    } catch (err) {
      entry = { data, error: err?.message || "Could not read this file." };
    }
    if (fileRequests.current.get(path) !== pending) return;
    fileRequests.current.delete(path);
    setFileDocs((prev) => new Map(prev).set(path, entry));
  }, [request]);

  const acceptChangedFile = useCallback((path) => {
    setFileDocs((prev) => {
      const entry = prev.get(path);
      if (!entry?.pending || entry.loading) return prev;
      return new Map(prev).set(path, { data: entry.pending });
    });
  }, []);

  const keepOpenCopy = useCallback((path) => {
    setFileDocs((prev) => {
      const entry = prev.get(path);
      if (!entry?.pending) return prev;
      return new Map(prev).set(path, { data: entry.data, error: entry.error });
    });
  }, []);

  const handleFileDirtyChange = useCallback((path, dirty) => {
    setDirtyFiles((prev) => {
      if (dirty === prev.has(path)) return prev;
      const next = new Set(prev);
      if (dirty) next.add(path);
      else next.delete(path);
      return next;
    });
  }, []);

  const renderMarkdown = useCallback(async (text) => {
    const reply = await request("render_markdown", { text });
    return typeof reply?.body === "string" ? reply.body : "";
  }, [request]);

  const sheetListKey = sheetNamesOf(session).join("|");
  const folderListKey = (session?.folders || []).join("|");
  const projectTreeKey = `${sheetListKey}::${folderListKey}`;
  useEffect(() => {
    if (!session) return;
    refreshProjectTree();
  }, [session?.id, projectTreeKey, refreshProjectTree]);

  const handleOutputPage = useCallback(async (cellId, page) => {
    const conn = connectionRef.current;
    if (!conn) throw new Error("Not connected to the server.");
    const reply = await conn.send("get_output_page", { cell_id: cellId, page });
    return reply.output.body;
  }, []);

  const handleJumpToCell = useCallback((cellId) => {
    const cell = sessionRef.current?.cells?.[cellId];
    if (!cell) return;
    const editors = layoutRef.current.editors;
    const groupId = editors.activeGroup;
    setNarrowTool(null);
    updateEditors((current) => openDocument(current, groupId, sheetTab(cell.sheet)));
    setFocusCell(null);
    setJumpTarget({ groupId, cellId });
  }, [updateEditors]);

  useLayoutEffect(() => {
    if (!jumpTarget) return;
    const cell = document.getElementById(`cell-${jumpTarget.groupId}-${jumpTarget.cellId}`);
    cell?.focus({ preventScroll: true });
    cell?.scrollIntoView({ block: "center" });
    setJumpTarget(null);
  }, [jumpTarget]);

  const editors = layout.editors;
  const activeGroup = useMemo(() => activeGroupOf(editors), [editors]);
  const activeTab = activeGroup ? activeTabOf(activeGroup) : null;
  const activeSheet = activeTab?.kind === "sheet" ? activeTab.id : null;

  useEffect(() => {
    if (!session?.id) return;
    const groups = allGroups(editors.root);
    const openPaths = new Set();
    const openViews = new Set();
    for (const group of groups) {
      for (const tab of group.tabs) {
        if (tab.kind !== "file") continue;
        openPaths.add(tab.id);
        openViews.add(fileViewKey(group.id, tab.id));
      }
    }
    for (const path of fileRequests.current.keys()) {
      if (!openPaths.has(path)) fileRequests.current.delete(path);
    }
    for (const key of fileViewStates.current.keys()) {
      if (!openViews.has(key)) fileViewStates.current.delete(key);
    }
    setFileDocs((prev) => {
      const entries = [...prev].filter(([path]) => openPaths.has(path));
      return entries.length === prev.size ? prev : new Map(entries);
    });
    setDirtyFiles((prev) => {
      const entries = [...prev].filter((path) => openPaths.has(path));
      return entries.length === prev.size ? prev : new Set(entries);
    });
    if (!connected) return;
    for (const group of groups) {
      const tab = activeTabOf(group);
      if (tab?.kind === "file") loadFile(tab.id);
    }
  }, [editors, session?.id, connected, loadFile]);

  const currentSheet = useMemo(() => {
    if (!session || !activeSheet) return null;
    return (session.sheets || []).find((sheet) => sheet.name === activeSheet) || null;
  }, [session, activeSheet]);

  const graph = useMemo(() => dependencyGraph(session?.cells ?? {}), [session?.cells]);
  const tracedCell = traceCell && graph.upstream.has(traceCell) ? traceCell : null;
  const focusedHere = focusedCell && session?.cells?.[focusedCell]?.sheet === activeSheet ? focusedCell : null;
  const marks = useMemo(() => dependencyMarks(graph, tracedCell ?? focusedHere, tracedCell !== null),
    [graph, tracedCell, focusedHere]);
  const editEntryByCell = useMemo(() => {
    const entries = new Map();
    for (const entry of session?.catalog ?? []) {
      if (entry.visual_editor) entries.set(entry.cell, entry);
    }
    return entries;
  }, [session?.catalog]);
  const handleEditValue = useCallback((entry, anchor) => {
    if (!entry?.editable || !entry.visual_editor) return;
    setValueEditTarget({
      name: entry.name,
      kind: entry.visual_editor.kind,
      anchor: anchor ?? null,
    });
  }, []);
  const closeValueEditor = useCallback(() => setValueEditTarget(null), []);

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

  const applyFormattedCode = useCallback((cellId, before, formatted) => {
    if (typeof formatted !== "string" || formatted === before) return;
    const currentDraft = localCodesRef.current[cellId];
    if (currentDraft !== undefined && currentDraft !== before) return;
    setLocalCodes((prev) => {
      if (prev[cellId] !== before) return prev;
      const next = { ...prev };
      delete next[cellId];
      return next;
    });
    setFormatEdits((prev) => ({
      ...prev,
      [cellId]: { code: formatted, token: (prev[cellId]?.token ?? 0) + 1 },
    }));
  }, []);

  const handleFormatCell = useCallback(async (cellId) => {
    const cell = sessionRef.current?.cells?.[cellId];
    if (!cell) return;
    const code = localCodesRef.current[cellId] ?? cell.code;
    try {
      const reply = await sendAction("format_cell", { cell_id: cellId, code });
      applyFormattedCode(cellId, code, reply?.code);
    } catch {
      // The server reports the syntax diagnostic through the editor banner.
    }
  }, [applyFormattedCode, sendAction]);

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
      const formatOnSave = layoutRef.current.formatOnSave === true;
      const payload = { cell_id: cellId, code, force_run: true };
      if (formatOnSave) payload.format = true;
      await runCodeAction("update_cell", payload, [cellId]);
      if (formatOnSave) {
        const saved = sessionRef.current?.cells?.[cellId]?.code;
        applyFormattedCode(cellId, code, saved);
      }
    },
    [applyFormattedCode, runCodeAction],
  );

  const handleRunAllDirty = useCallback(async () => {
    const current = sessionRef.current;
    if (!current) return;
    const disabledSheets = new Set(
      (current.sheets || []).filter((sheet) => sheet.disabled).map((sheet) => sheet.name),
    );
    const updates = Object.entries(localCodesRef.current)
      .filter(([id, draft]) => {
        const cell = current.cells?.[id];
        return cell && !disabledSheets.has(cell.sheet) && cell.code !== draft;
      })
      .map(([cell_id, code]) => ({ cell_id, code }));
    if (updates.length === 0) return;

    const formatOnSave = layoutRef.current.formatOnSave === true;
    const payload = { updates };
    if (formatOnSave) payload.format = true;
    await runCodeAction("run_multiple_cells", payload, updates.map((update) => update.cell_id));
    if (formatOnSave) {
      for (const update of updates) {
        const saved = sessionRef.current?.cells?.[update.cell_id]?.code;
        applyFormattedCode(update.cell_id, update.code, saved);
      }
    }
  }, [applyFormattedCode, runCodeAction]);

  const handleRestartProject = useCallback(async () => {
    if (restarting) return;
    const current = sessionRef.current;
    if (!current) return;
    const confirmed = window.confirm(
      "Restart the project?\n\nEvery runnable cell reruns in a fresh workspace. " +
        "Side effects such as random values and file writes repeat. " +
        "Project files are not changed.",
    );
    if (!confirmed) return;

    // Show the same per-cell run indicator for the whole workbook. Disabled
    // cells never run, so they stay quiet.
    const busyIds = Object.values(current.cells ?? {})
      .filter((cell) => cell.status !== "disabled")
      .map((cell) => cell.id);
    setRestarting(true);
    setRunningIds((prev) => new Set([...prev, ...busyIds]));
    try {
      await request("restart_project");
    } catch (err) {
      setBanner(formatActionError(err));
    } finally {
      setRestarting(false);
      setRunningIds((prev) => {
        const next = new Set(prev);
        for (const id of busyIds) {
          if (!pendingRuns.current.has(id)) next.delete(id);
        }
        return next;
      });
    }
  }, [request, restarting]);

  const handleStartProject = useCallback(async () => {
    if (startingProject) return;
    setStartingProject(true);
    try {
      await request("start_project");
    } catch (err) {
      setBanner(formatActionError(err));
    } finally {
      setStartingProject(false);
    }
  }, [request, startingProject]);

  // Ctrl+S / Cmd+S runs all modified cells and saves.
  useEffect(() => {
    const onKeyDown = (/** @type {KeyboardEvent} */ event) => {
      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "s") {
        const target = event.target;
        if (target && typeof target.closest === "function" && target.closest(".sb-text-view")) {
          return;
        }
        event.preventDefault();
        handleRunAllDirty();
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [handleRunAllDirty]);

  const handleAddCell = useCallback(
    async (sheetName, index, groupId) => {
      const sheet = (sessionRef.current?.sheets || []).find((entry) => entry.name === sheetName);
      if (!sheet || sheet.disabled) return;
      const payload = { sheet: sheetName, code: "" };
      if (index != null) payload.index = index;
      const reply = await sendAction("add_cell", payload);
      const targetGroup = groupId ?? layoutRef.current.editors.activeGroup;
      if (reply?.cell_id) {
        setFocusCell({ groupId: targetGroup, cellId: reply.cell_id });
      }
      return reply;
    },
    [sendAction],
  );

  const handleRunAndAdd = useCallback(
    async (groupId, cellId) => {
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
      await handleAddCell(cell.sheet, insertIndex, groupId);
    },
    [handleRunCell, handleAddCell],
  );

  const handleAddRelative = useCallback(
    (groupId, sheet, cellId, offset) => {
      if (!sheet) return;
      const pos = sheet.display_order.indexOf(cellId);
      if (pos === -1) return;
      const index = offset < 0 ? pos + 1 : pos + 2;
      handleAddCell(sheet.name, index, groupId);
    },
    [handleAddCell],
  );

  useEffect(() => undoDelete.dispose, [undoDelete]);

  const handleDeleteCell = useCallback(
    async (cellId) => {
      const deleted = captureDeletedCell(
        sessionRef.current,
        cellId,
        localCodesRef.current,
      );
      await sendAction("delete_cell", { cell_id: cellId });
      setLocalCodes((prev) => {
        if (!(cellId in prev)) return prev;
        const next = { ...prev };
        delete next[cellId];
        return next;
      });
      if (deleted) undoDelete.show(deleted);
    },
    [sendAction, undoDelete],
  );

  const handleUndoDelete = useCallback(async () => {
    const cell = await undoDelete.restore((entry) =>
      sendAction("add_cell", undoDeletePayload(entry), { quiet: true }));
    if (cell) handleJumpToCell(cell.id);
  }, [handleJumpToCell, sendAction, undoDelete]);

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

  const handlePrintSheet = useCallback((sheet) => {
    if (!session || !sheet || sheet.kind !== "summary") return;
    const params = new URLSearchParams({ sheet: sheet.name });
    if (initialToken) params.set("token", initialToken);
    window.open(`/print/${session.id}?${params.toString()}`, "_blank", "noopener");
  }, [session]);

  const handleMoveCellToSheet = useCallback(
    async (cellId, targetSheetName) => {
      const target = (sessionRef.current?.sheets || []).find((s) => s.name === targetSheetName);
      const index = target ? target.display_order.length + 1 : 1;
      await sendAction("move_cell", { cell_id: cellId, sheet: targetSheetName, index });
      const groupId = layoutRef.current.editors.activeGroup;
      updateEditors((current) => openDocument(current, groupId, sheetTab(targetSheetName)));
      setFocusCell({ groupId, cellId });
    },
    [sendAction, updateEditors],
  );

  const handleMoveCellDelta = useCallback(
    async (sheet, cellId, delta) => {
      if (!sheet) return;
      const pos = sheet.display_order.indexOf(cellId);
      if (pos === -1) return;
      const nextZeroBased = pos + delta;
      if (nextZeroBased < 0 || nextZeroBased >= sheet.display_order.length) return;
      await sendAction("move_cell", { cell_id: cellId, index: nextZeroBased + 1 });
    },
    [sendAction],
  );

  const handleFocusNeighbor = useCallback(
    (groupId, sheet, cellId, delta, atEnd = false) => {
      if (!sheet) return;
      const order = sheet.display_order || [];
      const pos = order.indexOf(cellId);
      if (pos === -1) return;
      const neighborId = order[pos + delta];
      if (!neighborId) return;
      window.dispatchEvent(
        new CustomEvent("sb-focus-cell", { detail: { cellId: neighborId, atEnd, group: groupId } }),
      );
    },
    [],
  );

  const handleCellDragStart = useCallback((cellId, event, code) => {
    setDragCellId(cellId);
    event.dataTransfer?.setData("text/x-sb-cell", cellId);
    if (event.dataTransfer) event.dataTransfer.effectAllowed = "move";
    const cellElement = event.currentTarget.closest(".sb-cell");
    const ghostTarget = cellElement?.querySelector(".sb-cell-body") ||
      cellElement || event.currentTarget;
    const firstLine = String(code || "").split("\n").find((line) => line.trim())?.trim() ||
      "Cell";
    const label = firstLine.length > 36 ? `${firstLine.slice(0, 35)}…` : firstLine;
    setTransparentDragImage(event.dataTransfer, ghostTarget, event, {
      label,
      maxWidth: 320,
      maxHeight: 44,
    });
  }, []);

  const handleCellDrop = useCallback(
    async (groupId, sheet, slotIndex, event) => {
      event.preventDefault();
      const sourceId = dragCellId || event.dataTransfer?.getData("text/x-sb-cell");
      setDragCellId(null);
      setDropSlot(null);
      if (!sourceId || !sheet) return;
      const order = sheet.display_order || [];
      const oldPos = order.indexOf(sourceId);
      if (oldPos === -1) return;
      let targetPos = slotIndex;
      if (oldPos < targetPos) targetPos -= 1;
      if (targetPos === oldPos) return;
      await sendAction("move_cell", { cell_id: sourceId, index: targetPos + 1 });
    },
    [dragCellId, sendAction],
  );

  const handleAddSheet = useCallback(
    async (name, kind) => {
      const reply = await sendAction("add_sheet", { name, kind });
      const sheet = reply?.sheet ?? name;
      const groupId = layoutRef.current.editors.activeGroup;
      updateEditors((current) => openDocument(current, groupId, sheetTab(sheet)));
      if (reply?.cell_id) {
        setFocusCell({ groupId, cellId: reply.cell_id });
      }
    },
    [sendAction, updateEditors],
  );

  const handleRenameSheet = useCallback(
    async (name, newName) => {
      const reply = await sendAction("rename_sheet", { name, new_name: newName });
      updateEditors((current) => renameSheetTabs(current, name, reply?.sheet ?? newName));
    },
    [sendAction, updateEditors],
  );

  const handleSetSheetDisabled = useCallback(
    async (name, disabled) => {
      await sendAction("set_sheet_disabled", { name, disabled });
      if (disabled) {
        const sheet = (sessionRef.current?.sheets || []).find((entry) => entry.name === name);
        const cellIds = new Set(sheet?.display_order || []);
        setLocalCodes((prev) => {
          let changed = false;
          const next = {};
          for (const [id, code] of Object.entries(prev)) {
            if (cellIds.has(id)) {
              changed = true;
              continue;
            }
            next[id] = code;
          }
          return changed ? next : prev;
        });
      }
    },
    [sendAction],
  );

  const handleDuplicateSheet = useCallback(
    async (name, newName) => {
      const reply = await sendAction("duplicate_sheet", { name, new_name: newName });
      const sheet = reply?.sheet ?? newName;
      const groupId = layoutRef.current.editors.activeGroup;
      updateEditors((current) => openDocument(current, groupId, sheetTab(sheet)));
      return reply;
    },
    [sendAction, updateEditors],
  );

  const handleDuplicateFolder = useCallback(
    async (name, newName) => {
      return await sendAction("duplicate_folder", { name, new_name: newName });
    },
    [sendAction],
  );

  const handleDuplicateItems = useCallback(
    async ({ sheets = [], folders = [] }) => {
      return await sendAction("duplicate_solution_items", { sheets, folders });
    },
    [sendAction],
  );

  const handleDeleteItems = useCallback(
    async ({ sheets = [], folders = [] }) => {
      const reply = await sendAction("delete_solution_items", { sheets, folders });
      const removed = Array.isArray(reply?.removed_sheets) ? reply.removed_sheets : sheets;
      if (removed.length > 0) {
        updateEditors((current) => {
          let next = current;
          for (const name of removed) next = closeSheetTabs(next, name);
          return next;
        });
      }
      return reply;
    },
    [sendAction, updateEditors],
  );

  const handleMoveItems = useCallback(
    async ({ sheets = [], folders = [], folder = "" }) => {
      const reply = await sendAction("move_solution_items", { sheets, folders, folder });
      const renamed = reply?.renamed || {};
      const entries = Object.entries(renamed);
      if (entries.length > 0) {
        updateEditors((current) => {
          let next = current;
          for (const [from, to] of entries) next = renameSheetTabs(next, from, to);
          return next;
        });
      }
      return reply;
    },
    [sendAction, updateEditors],
  );

  const handleAddFolder = useCallback(
    async (name) => {
      await sendAction("add_folder", { name });
    },
    [sendAction],
  );

  const pinSheet = useCallback((name) => {
    setFocusCell(null);
    setNarrowTool(null);
    const groupId = layoutRef.current.editors.activeGroup;
    updateEditors((current) => openDocument(current, groupId, sheetTab(name)));
  }, [updateEditors]);

  const selectSheet = useCallback((name) => {
    setFocusCell(null);
    setNarrowTool(null);
    const groupId = layoutRef.current.editors.activeGroup;
    updateEditors((current) => openDocument(current, groupId, sheetTab(name), { preview: true }));
  }, [updateEditors]);

  const pinActiveTab = useCallback((groupId) => {
    const current = layoutRef.current.editors;
    const group = findGroup(current.root, groupId);
    if (!group?.active) return;
    updateEditors((editors) => pinTab(editors, groupId, group.active));
  }, [updateEditors]);

  const pinTabInGroup = useCallback((groupId, key) => {
    updateEditors((current) => pinTab(current, groupId, key));
  }, [updateEditors]);

  const openFile = useCallback((path, groupId = null) => {
    setNarrowTool(null);
    const targetGroup = groupId || layoutRef.current.editors.activeGroup;
    updateEditors((current) => openDocument(current, targetGroup, { kind: "file", id: path }));
  }, [updateEditors]);

  const openTabFromGroup = useCallback((groupId, key) => {
    updateEditors((current) => setActiveTab(focusGroup(current, groupId), groupId, key));
  }, [updateEditors]);

  const closeTabFromGroup = useCallback((groupId, key) => {
    const group = findGroup(layoutRef.current.editors.root, groupId);
    const tab = group?.tabs.find((candidate) => tabKey(candidate) === key);
    if (tab?.kind === "file" && dirtyFilesRef.current.has(tab.id)) {
      const approved = window.confirm(
        `Close ${tab.id} without saving?\n\nUnsaved changes will be lost.`,
      );
      if (!approved) return;
    }
    updateEditors((current) => closeTab(current, groupId, key));
  }, [updateEditors]);

  const focusEditorGroup = useCallback((groupId) => {
    updateEditors((current) => focusGroup(current, groupId));
  }, [updateEditors]);

  const closeEditorGroup = useCallback((groupId) => {
    const group = findGroup(layoutRef.current.editors.root, groupId);
    if (group?.tabs.some((tab) => tab.kind === "file" && dirtyFilesRef.current.has(tab.id))) {
      const approved = window.confirm(
        "Close this editor group with unsaved file changes?\n\nUnsaved changes will be lost.",
      );
      if (!approved) return;
    }
    updateEditors((current) => closeGroup(current, groupId));
  }, [updateEditors]);

  const moveEditorTab = useCallback((fromGroupId, key, toGroupId) => {
    if (fromGroupId === toGroupId) {
      updateEditors((current) => setActiveTab(current, toGroupId, key));
      return;
    }
    updateEditors((current) => moveTab(current, fromGroupId, key, toGroupId));
  }, [updateEditors]);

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

  const runEnvironmentAction = useCallback(
    async (type, payload = {}) => {
      const reply = await request(type, payload);
      if (reply?.type !== "pkg_started") return reply;
      const pending = new Promise((resolve, reject) => {
        environmentJobsRef.current.set(reply.job, { resolve, reject });
      });
      handlePackageMessage(reply);
      showToolById("imports");
      request("get_pkg_state").then(handlePackageMessage).catch(() => {});
      return pending;
    },
    [handlePackageMessage, request, showToolById],
  );

  const saveFile = useCallback(async (path, text, options = {}) => {
    let reply = await request("write_text_file", {
      path,
      text,
      revision: options.revision ?? null,
      overwrite: options.overwrite === true,
      confirmed: options.confirmed === true,
    });
    if (reply?.environment) {
      const environment = reply.environment;
      const pending = new Promise((resolve, reject) => {
        environmentJobsRef.current.set(environment.job, { resolve, reject });
      });
      handlePackageMessage({
        type: "pkg_started",
        job: environment.job,
        label: environment.label,
        status: "running",
      });
      showToolById("imports");
      request("get_pkg_state").then(handlePackageMessage).catch(() => {});
      try {
        await pending;
      } catch (error) {
        try {
          const latest = await request("read_text_file", { path });
          setFileDocs((prev) => new Map(prev).set(path, { data: latest }));
        } catch {
          // Keep the old payload if the restored file cannot be read.
        }
        throw error;
      }
      try {
        reply = await request("read_text_file", { path });
      } catch {
        // The saved payload still describes the file.
      }
    }
    setFileDocs((prev) => new Map(prev).set(path, { data: reply }));
    refreshProjectTree().catch(() => {});
    return reply;
  }, [handlePackageMessage, refreshProjectTree, request, showToolById]);

  const handleApplyImports = useCallback(
    async () => {
      if (importsApplyRef.current) return;
      const draft = importsDraft ?? (sessionRef.current?.imports || []).join("\n");
      const lines = draft.split("\n").map((line) => line.trim()).filter(Boolean);
      const applying = { draft: importsDraft, job: null };
      importsApplyRef.current = applying;
      setImportsError("");
      setImportsSaving(true);
      try {
        const reply = await request("apply_imports", { imports: lines });
        if (reply.type !== "pkg_started") return finishImports();
        applying.job = reply.job;
        handlePackageMessage(reply);
        showToolById("imports");
        request("get_pkg_state").then(handlePackageMessage).catch(() => {});
      } catch (err) {
        finishImports(err?.message || "Failed to update imports.");
      }
    },
    [finishImports, handlePackageMessage, importsDraft, request, showToolById],
  );

  const requestImportStatus = useCallback(async (text) => {
    const reply = await request("import_status", {
      imports: String(text ?? "").split("\n"),
    });
    return reply?.entries || [];
  }, [request]);

  const handleDocsKey = useCallback((query) => {
    const text = String(query || "").trim();
    if (!text) return;
    docsCursorRef.current = text;
    showToolById("docs");
    clearTimeout(docsTimerRef.current);
    loadDocs(text);
  }, [loadDocs, showToolById]);

  const cancelPackage = useCallback(() => {
    request("cancel_pkg").catch((err) => setBanner(formatActionError(err)));
  }, [request]);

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

  const beginSlotSplitterDrag = useCallback((edge, firstIndex, event) => {
    event.preventDefault();
    event.currentTarget.setPointerCapture?.(event.pointerId);
    const handle = event.currentTarget;
    const pane = handle.parentElement;
    if (!pane) return;
    const rect = pane.getBoundingClientRect();
    const totalPixels = edge === "bottom" ? rect.width : rect.height;
    if (!(totalPixels > 0)) return;
    const startX = event.clientX;
    const startY = event.clientY;
    const startLayout = layoutRef.current;

    const onMove = (/** @type {PointerEvent} */ moveEvent) => {
      const pixels = edge === "bottom"
        ? moveEvent.clientX - startX
        : moveEvent.clientY - startY;
      updateLayout(
        () => resizeSlotBoundary(startLayout, edge, firstIndex, pixels / totalPixels),
        { persist: false },
      );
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

  const onSlotSplitterKey = useCallback((edge, firstIndex, event) => {
    const step = 0.04;
    let delta = 0;
    if (edge === "bottom") {
      if (event.key === "ArrowRight") delta = step;
      else if (event.key === "ArrowLeft") delta = -step;
    } else if (event.key === "ArrowDown") {
      delta = step;
    } else if (event.key === "ArrowUp") {
      delta = -step;
    }
    if (delta === 0) return;
    event.preventDefault();
    updateLayout((current) => resizeSlotBoundary(current, edge, firstIndex, delta));
  }, [updateLayout]);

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

  // Tool drag uses pointer events, while cell, sheet, and tab drag keep HTML5 DnD.
  useEffect(() => {
    if (!toolDrag) return;
    const onMove = (/** @type {PointerEvent} */ event) => {
      const distance = Math.hypot(event.clientX - toolDrag.startX, event.clientY - toolDrag.startY);
      const active = toolDrag.active || distance > 5;
      setToolDrag((current) => current
        ? { ...current, x: event.clientX, y: event.clientY, active: current.active || distance > 5 }
        : current);
      if (!active) {
        setToolIconTarget(null);
        return;
      }
      const icon = document.elementFromPoint(event.clientX, event.clientY)
        ?.closest?.("[data-strip-tool]");
      const targetTool = icon?.getAttribute("data-strip-tool");
      const edge = icon?.getAttribute("data-strip-edge") || "";
      if (!icon || !targetTool || targetTool === toolDrag.toolId || !EDGES.includes(edge)) {
        setToolIconTarget(null);
        return;
      }
      const rect = icon.getBoundingClientRect();
      const position = edge === "bottom"
        ? dropSide(event.clientX, rect.left, rect.width)
        : dropSide(event.clientY, rect.top, rect.height);
      setToolIconTarget((current) =>
        current?.edge === edge && current.toolId === targetTool && current.position === position
          ? current
          : { edge, toolId: targetTool, position });
    };
    const onUp = (/** @type {PointerEvent} */ event) => {
      if (toolDrag.active) {
        const point = document.elementFromPoint(event.clientX, event.clientY);
        const icon = point?.closest?.("[data-strip-tool]");
        const targetTool = icon?.getAttribute("data-strip-tool");
        const iconEdge = icon?.getAttribute("data-strip-edge") || "";
        let moved = false;
        if (icon && targetTool && targetTool !== toolDrag.toolId && EDGES.includes(iconEdge)) {
          const rect = icon.getBoundingClientRect();
          const position = toolIconTarget?.edge === iconEdge &&
              toolIconTarget.toolId === targetTool
            ? toolIconTarget.position
            : iconEdge === "bottom"
              ? dropSide(event.clientX, rect.left, rect.width)
              : dropSide(event.clientY, rect.top, rect.height);
          updateLayout((current) =>
            moveToolRelative(current, toolDrag.toolId, iconEdge, targetTool, position));
          moved = true;
        }
        if (!moved) {
          const target = point?.closest?.("[data-tool-drop]");
          if (target) {
            const edge = target.getAttribute("data-tool-drop") || "";
            const index = Number(target.getAttribute("data-tool-slot"));
            if (EDGES.includes(edge) && Number.isInteger(index)) {
              updateLayout((current) => moveTool(current, toolDrag.toolId, edge, index));
            }
          }
        }
        suppressStripClickRef.current = Date.now() + 250;
      }
      setToolIconTarget(null);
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
  }, [toolDrag, toolIconTarget, updateLayout]);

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
  // Ctrl+1…4 focuses an editor group.
  useEffect(() => {
    const onKeyDown = (/** @type {KeyboardEvent} */ event) => {
      if (event.ctrlKey && event.shiftKey && event.key === "F12") {
        event.preventDefault();
        if (narrow) setNarrowTool(null);
        else updateLayout((current) => hideAllTools(current));
        return;
      }
      if (event.ctrlKey && !event.altKey && !event.metaKey && !event.shiftKey) {
        const groupMatch = /^Digit([1-9])$/.exec(event.code);
        if (groupMatch) {
          const groups = allGroups(layoutRef.current.editors.root);
          const group = groups[Number(groupMatch[1]) - 1];
          if (group) {
            event.preventDefault();
            focusEditorGroup(group.id);
            document.getElementById(`sb-editor-group-${group.id}`)?.focus({ preventScroll: true });
          }
        }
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
  }, [narrow, focusEditorGroup, toggleToolById, updateLayout]);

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
  const runnerStatus = session.runner_status && session.runner_status !== "ready"
    ? session.runner_status
    : session.status;
  const runnerLabel = runnerStatus === "hydrating" ? "loading workspace" : runnerStatus;
  const runnerActive = Boolean(session.runner_status && session.runner_status !== "ready");
  const paused = session.runner_status === "paused";
  const canStartProject = paused || session.runner_status === "lost";
  const staleNotice = (() => {
    if (runnerStatus === "paused") {
      return {
        title: "Opened paused.",
        message: "Cick 'Run code' when ready.",
        action: "Run code",
      };
    }
    if (runnerStatus === "lost") {
      return {
        title: "Workspace stopped. Last results are not live.",
        message: "The project worker stopped. Restart the project to load fresh values.",
        action: "Restart project",
      };
    }
    return {
      title: "Loading workspace.",
      message: "Stored values are marked 'not live' until ready.",
    };
  })();

  const toolTitle = (toolId) => toolDefinition(toolId)?.title ?? toolId;
  const tabLabel = (tab) => tab.kind === "sheet" ? tab.id : tab.id.split("/").pop() || tab.id;

  const renderToolBody = (toolId) => {
    if (toolId === "solution") {
      return html`
        <div class="sb-explorer-body">
          <${SolutionView}
            projectName=${session.name}
            sheets=${session.sheets || []}
            folders=${session.folders || []}
            activeSheet=${activeSheet}
            marks=${marks}
            onSelectSheet=${selectSheet}
            onPinSheet=${pinSheet}
            onAddSheet=${handleAddSheet}
            onRenameSheet=${handleRenameSheet}
            onDuplicateSheet=${handleDuplicateSheet}
            onDuplicateFolder=${handleDuplicateFolder}
            onDuplicateItems=${handleDuplicateItems}
            onToggleSheetDisabled=${handleSetSheetDisabled}
            onDeleteItems=${handleDeleteItems}
            onMoveItems=${handleMoveItems}
            onAddFolder=${handleAddFolder}
          />
        </div>
      `;
    }
    if (toolId === "files") {
      return html`
        <div class="sb-explorer-body">
          <${ProjectTree}
            tree=${projectTree}
            loading=${treeLoading}
            error=${treeError}
            truncated=${treeTruncated}
            sheetNames=${sheetNamesOf(session)}
            onRefresh=${refreshProjectTree}
            onOpenFile=${openFile}
            onPreviewSheet=${selectSheet}
            onOpenSheet=${pinSheet}
          />
        </div>
      `;
    }
    if (toolId === "imports") {
      return html`
        <${ImportsPanel}
          draft=${importsDraft ?? (session.imports || []).join("\n")}
          onChange=${setImportsDraft}
          applyError=${importsError}
          importError=${session.import_error}
          saving=${importsSaving || pkg.status === "running"}
          onApply=${handleApplyImports}
          requestPackages=${() => request("list_packages")}
          requestStatus=${requestImportStatus}
          statusRevision=${`${connected}:${pkgJobRef.current}:${pkg.status}`}
          pkg=${pkg}
          onCancel=${cancelPackage}
          onExpand=${() => setPkgExpanded(true)}
          request=${request}
          runEnvironmentAction=${runEnvironmentAction}
          onEditProjectToml=${() => setProjectTomlOpen(true)}
        />
      `;
    }
    if (toolId === "docs") {
      return html`
        <${DocsPanel}
          docs=${docsState}
          onSearch=${loadDocs}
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
          onEditValue=${handleEditValue}
        />
      `;
    }
    return html`<p class="muted">Unknown tool: ${toolId}</p>`;
  };

  const renderSlot = (edge, slot, index, fraction = 1) => {
    const activeId = slot.active && slot.tools.includes(slot.active) ? slot.active : slot.tools[0];
    return html`
      <section
        class="sb-tool-slot"
        key=${`${edge}-${index}`}
        aria-label=${toolTitle(activeId)}
        style=${`flex: ${fraction} 1 0;`}
      >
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
      <div class="sb-strip sb-strip-${edge}" role="toolbar" aria-label=${`${edge} tools`}
        data-strip-edge=${edge}>
        ${entries.map(({ toolId, index, slot }) => {
          const definition = toolDefinition(toolId);
          const active = slot.visible && slot.active === toolId;
          const dropPosition = stripDropPosition(edge, toolId);
          const classes = [
            "sb-strip-btn",
            active ? "active" : "",
            toolDrag?.active && toolDrag.toolId === toolId ? "dragging" : "",
            dropPosition ? `drop-${dropPosition}` : "",
          ].filter(Boolean).join(" ");
          return html`
            <button
              type="button"
              key=${toolId}
              class=${classes}
              data-strip-slot=${index}
              data-strip-tool=${toolId}
              data-strip-edge=${edge}
              aria-pressed=${active}
              aria-label=${toolTitle(toolId)}
              title=${toolTitle(toolId)}
              onPointerDown=${(event) => {
                if (event.button !== 0) return;
                setToolIconTarget(null);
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
            >${toolId === "solution"
              ? html`
                  <svg class="sb-tool-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor"
                    stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                    <rect x="3" y="4" width="18" height="16" rx="2"/>
                    <path d="M3 9h18"/>
                    <path d="M9 9v11"/>
                  </svg>
                `
              : toolId === "files"
                ? html`
                    <svg class="sb-tool-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor"
                      stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <path d="M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"/>
                    </svg>
                  `
              : toolId === "imports"
                ? html`
                    <svg class="sb-tool-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor"
                      stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <path d="M12 3v11"/>
                      <path d="m8 10 4 4 4-4"/>
                      <path d="M4 15v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"/>
                    </svg>
                  `
                  : toolId === "variables"
                    ? html`
                        <span class="sb-tool-icon-braces" aria-hidden="true">
                          <span>{</span>
                          <span class="sb-tool-icon-variable">𝑥</span>
                          <span>}</span>
                        </span>
                      `
                    : definition?.icon ?? "◆"}</button>
          `;
        })}
      </div>
    `;
  };

  const renderEdgeSlots = (edge) => {
    const entries = visibleSlotFractions(layout, edge);
    if (entries.length === 0) return null;
    return html`
      <div class="sb-edge-slots">
        ${entries.flatMap(({ slot, index, fraction }, position) => {
          const children = [];
          if (position > 0) {
            const vertical = edge === "bottom";
            children.push(html`
              <div
                key=${`${edge}-${index}-splitter`}
                class="sb-splitter sb-slot-splitter ${vertical ? "sb-splitter-vertical" : "sb-splitter-horizontal"}"
                role="separator"
                aria-orientation=${vertical ? "vertical" : "horizontal"}
                aria-label=${vertical ? "Resize tool widths" : "Resize tool heights"}
                tabIndex="0"
                onPointerDown=${(event) => beginSlotSplitterDrag(
                  edge,
                  entries[position - 1].index,
                  event,
                )}
                onKeyDown=${(event) => onSlotSplitterKey(
                  edge,
                  entries[position - 1].index,
                  event,
                )}
              ></div>
            `);
          }
          children.push(renderSlot(edge, slot, index, fraction));
          return children;
        })}
      </div>
    `;
  };

  const handleTabDrop = (targetGroupId, zone, event) => {
    event.preventDefault();
    let data = draggedTab;
    if (!data) {
      try {
        data = JSON.parse(event.dataTransfer?.getData("text/x-sb-tab") || "null");
      } catch {
        data = null;
      }
    }
    setDraggedTab(null);
    setTabDropTarget(null);
    setTabReorderTarget(null);
    if (!data || typeof data.groupId !== "string" || typeof data.key !== "string") return;
    if (zone === "center") {
      if (data.groupId !== targetGroupId) moveEditorTab(data.groupId, data.key, targetGroupId);
      return;
    }
    updateEditors((current) => moveTabSplit(current, data.groupId, data.key, targetGroupId, zone));
  };

  const renderEditorGroup = (group) => {
    const tab = activeTabOf(group);
    const sheet = tab?.kind === "sheet"
      ? (session.sheets || []).find((candidate) => candidate.name === tab.id) || null
      : null;
    const sheetDisabled = Boolean(sheet?.disabled);
    const activeCells = sheet
      ? (sheet.display_order || []).map((id) => session.cells?.[id]).filter(Boolean)
      : [];
    const compatibleSheets = sheet
      ? (session.sheets || []).filter((candidate) =>
        candidate.kind === sheet.kind && !candidate.disabled)
      : [];

    let body;
    if (!tab) {
      body = html`
        <div class="sb-editor-empty">
          <p>No open sheets in this group.</p>
        </div>
      `;
    } else if (tab.kind === "file") {
      body = html`
        <${TextViewer}
          key=${tab.id}
          path=${tab.id}
          sessionId=${session.id}
          viewKey=${fileViewKey(group.id, tab.id)}
          viewStates=${fileViewStates.current}
          entry=${fileDocs.get(tab.id)}
          onReload=${() => loadFile(tab.id, { reload: true })}
          onAcceptChanged=${() => acceptChangedFile(tab.id)}
          onKeepOpenCopy=${() => keepOpenCopy(tab.id)}
          onClose=${() => closeTabFromGroup(group.id, tabKey(tab))}
          onRenderMarkdown=${renderMarkdown}
          onOpenProjectFile=${(target) => openFile(target, group.id)}
          onSave=${saveFile}
          onDirtyChange=${handleFileDirtyChange}
        />
      `;
    } else if (tab.kind !== "sheet") {
      body = html`<div class="sb-editor-empty"><p>Unknown document: <code>${tab.id}</code>.</p></div>`;
    } else if (!sheet) {
      body = html`
        <div class="sb-editor-empty">
          <p>Sheet <code>${tab.id}</code> is missing.</p>
          <button type="button" onClick=${() => closeTabFromGroup(group.id, tabKey(tab))}>Close tab</button>
        </div>
      `;
    } else {
      body = html`
        <main class=${`sb-canvas-scroll ${sheetDisabled ? "sheet-disabled" : ""}`}
          data-group=${group.id}
          onFocusIn=${(event) => setFocusedCell(event.target.closest(".sb-cell")?.dataset.cellId ?? null)}
          onFocusOut=${(event) => {
            if (!event.currentTarget.contains(event.relatedTarget)) setFocusedCell(null);
          }}
          onDragOver=${(event) => {
            if (!dragCellId || sheetDisabled) return;
            event.preventDefault();
            if (event.dataTransfer) event.dataTransfer.dropEffect = "move";
            setDropSlot(cellDropSlot(event));
          }}
          onDragLeave=${(event) => {
            if (dragCellId && !event.currentTarget.contains(event.relatedTarget)) setDropSlot(null);
          }}
          onDrop=${(event) => {
            if (!dragCellId || sheetDisabled) return;
            handleCellDrop(group.id, sheet, cellDropSlot(event), event);
          }}>
          <div class="sb-canvas">
            ${sheetDisabled
              ? html`
                  <div class="sb-disabled-sheet-banner" role="note">
                    This sheet is disabled. Enable it from the sheet menu to edit or run cells.
                  </div>
                `
              : null}
            ${activeCells.length === 0
              ? html`
                  <div class="sb-empty-sheet">
                    <p>No cells in <code>${sheet.name}</code> yet.</p>
                    ${sheetDisabled
                      ? null
                      : html`
                          <button
                            type="button"
                            class="sb-add-cell inline"
                            title="Add cell"
                            aria-label="Add cell"
                            onClick=${() => handleAddCell(sheet.name, undefined, group.id)}
                          >
                            <span aria-hidden="true">+</span>
                          </button>
                        `}
                  </div>
                `
              : html`
                  <div class="sb-cell-list">
                    ${activeCells.map(
                      (cell, index) => html`
                        <div key=${cell.id} class="sb-cell-slot">
                          <div
                            class="sb-drop-zone ${dragCellId ? "dragging" : ""} ${dropSlot === index ? "active" : ""}"
                          ></div>

                          <${Cell}
                            group=${group.id}
                            cell=${cell}
                            cells=${session.cells}
                            compatibleSheets=${compatibleSheets}
                            localCode=${cellSource(cell, localCodes)}
                            running=${runningIds.has(cell.id)}
                            sheetDisabled=${sheetDisabled}
                            focusAfterCreation=${focusCell?.groupId === group.id && focusCell?.cellId === cell.id}
                            isFirst=${index === 0}
                            dependency=${marks.get(cell.id)}
                            editEntry=${editEntryByCell.get(cell.id) ?? null}
                            onEditValue=${handleEditValue}
                            onChangeCode=${handleChangeCode}
                            onRunCell=${handleRunCell}
                            onRunAndAdd=${(id) => handleRunAndAdd(group.id, id)}
                            onComplete=${requestCompletion}
                            onCompleteSymbols=${requestCompletionSymbols}
                            onDiagnose=${requestDiagnostics}
                            onFormat=${handleFormatCell}
                            formatEdit=${formatEdits[cell.id] ?? null}
                            onCursorQuery=${handleCursorQuery}
                            onDocsKey=${handleDocsKey}
                            onFocusCode=${() => pinActiveTab(group.id)}
                            onAddBefore=${(id) => handleAddRelative(group.id, sheet, id, -1)}
                            onAddAfter=${(id) => handleAddRelative(group.id, sheet, id, +1)}
                            onDelete=${handleDeleteCell}
                            onToggleFold=${handleToggleFold}
                            onToggleDisabled=${handleToggleDisabled}
                            onMoveSheet=${handleMoveCellToSheet}
                            onMoveDelta=${(id, delta) => handleMoveCellDelta(sheet, id, delta)}
                            onFocusNeighbor=${(id, delta, atEnd) => handleFocusNeighbor(group.id, sheet, id, delta, atEnd)}
                            onJump=${handleJumpToCell}
                            onOutputPage=${handleOutputPage}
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
                      class=${`sb-drop-zone tail ${dragCellId ? "dragging" : ""} ${dropSlot === activeCells.length ? "active" : ""}`}
                    ></div>
                  </div>
                `}
          </div>
        </main>
      `;
    }

    return html`
      <section
        class="sb-editor-group ${editors.activeGroup === group.id ? "active" : ""}"
        id=${`sb-editor-group-${group.id}`}
        data-group=${group.id}
        tabIndex=${-1}
        onFocusIn=${() => focusEditorGroup(group.id)}
        onMouseDown=${() => focusEditorGroup(group.id)}
        onDragOver=${(event) => {
          if (!draggedTab) return;
          event.preventDefault();
          if (event.dataTransfer) event.dataTransfer.dropEffect = "move";
          const tabElement = closestGroupTab(event);
          if (draggedTab.groupId === group.id && tabElement &&
              event.currentTarget.contains(tabElement)) {
            const targetKey = tabElement.getAttribute("data-tab-key");
            if (targetKey && targetKey !== draggedTab.key) {
              const rect = tabElement.getBoundingClientRect();
              const position = dropSide(event.clientX, rect.left, rect.width);
              setTabDropTarget(null);
              setTabReorderTarget((current) =>
                current?.groupId === group.id && current.key === targetKey &&
                  current.position === position
                  ? current
                  : { groupId: group.id, key: targetKey, position });
              return;
            }
            setTabReorderTarget(null);
          }
          const zone = tabDropZone(event);
          if (zone === "center" && draggedTab.groupId === group.id) {
            setTabDropTarget(null);
            setTabReorderTarget(null);
          } else {
            setTabDropTarget({ groupId: group.id, zone });
            setTabReorderTarget(null);
          }
        }}
        onDragLeave=${(event) => {
          if (event.currentTarget.contains(event.relatedTarget)) return;
          if (tabDropTarget?.groupId === group.id) setTabDropTarget(null);
          if (tabReorderTarget?.groupId === group.id) setTabReorderTarget(null);
        }}
        onDrop=${(event) => {
          const tabElement = closestGroupTab(event);
          const targetKey = tabElement?.getAttribute("data-tab-key");
          if (draggedTab && draggedTab.groupId === group.id && targetKey &&
              targetKey !== draggedTab.key) {
            event.preventDefault();
            const rect = tabElement.getBoundingClientRect();
            const position = tabReorderTarget?.groupId === group.id &&
                tabReorderTarget.key === targetKey
              ? tabReorderTarget.position
              : dropSide(event.clientX, rect.left, rect.width);
            const sourceKey = draggedTab.key;
            setDraggedTab(null);
            setTabDropTarget(null);
            setTabReorderTarget(null);
            updateEditors((current) =>
              reorderTab(current, group.id, sourceKey, targetKey, position));
            return;
          }
          handleTabDrop(group.id, tabDropZone(event), event);
        }}
      >
        ${tabDropTarget?.groupId === group.id
          ? html`<div class=${`sb-tab-drop-overlay ${tabDropTarget.zone}`} aria-hidden="true"></div>`
          : null}
        <div class="sb-group-header">
          <div class="sb-group-tabs" role="tablist">
            ${group.tabs.map((groupTab) => {
              const key = tabKey(groupTab);
              const active = group.active === key;
              const groupSheet = groupTab.kind === "sheet"
                ? (session.sheets || []).find((candidate) => candidate.name === groupTab.id)
                : null;
              const summaryTab = groupSheet?.kind === "summary";
              const sheetTabDisabled = Boolean(groupSheet?.disabled);
              const fileDirty = groupTab.kind === "file" && dirtyFiles.has(groupTab.id);
              const reorderPosition = tabReorderTarget?.groupId === group.id &&
                tabReorderTarget.key === key
                ? tabReorderTarget.position
                : null;
              const tabClasses = [
                "sb-group-tab",
                active ? "active" : "",
                groupTab.preview ? "preview" : "",
                sheetTabDisabled ? "disabled" : "",
                fileDirty ? "dirty" : "",
                draggedTab?.groupId === group.id && draggedTab.key === key ? "dragging" : "",
                reorderPosition ? `drop-${reorderPosition}` : "",
              ].filter(Boolean).join(" ");
              return html`
                <div
                  key=${key}
                  class=${tabClasses}
                  data-tab-key=${key}
                  draggable="true"
                  onDragStart=${(event) => {
                    setDraggedTab({ groupId: group.id, key });
                    setTabDropTarget(null);
                    setTabReorderTarget(null);
                    event.dataTransfer?.setData("text/x-sb-tab", JSON.stringify({ groupId: group.id, key }));
                    if (event.dataTransfer) event.dataTransfer.effectAllowed = "move";
                    setTransparentDragImage(event.dataTransfer, event.currentTarget, event);
                  }}
                  onDragEnd=${() => {
                    setDraggedTab(null);
                    setTabDropTarget(null);
                    setTabReorderTarget(null);
                  }}
                >
                  <button
                    type="button"
                    role="tab"
                    class="sb-group-tab-label"
                    aria-selected=${active}
                    onClick=${() => openTabFromGroup(group.id, key)}
                    onDblClick=${() => pinTabInGroup(group.id, key)}
                    title=${groupTab.kind === "sheet"
                      ? `${groupTab.id} (${sheetTabDisabled ? "disabled sheet" : "sheet"})`
                      : groupTab.id}
                  >
                    ${groupTab.kind === "sheet"
                      ? html`
                          <span
                            class=${`sb-tab-kind-icon ${summaryTab ? "" : "calc"}`}
                            aria-label=${summaryTab ? "Summary sheet" : "Calculation sheet"}
                          >${summaryTab ? "¶" : "ƒ"}</span>
                        `
                      : html`<span class="sb-group-tab-kind" aria-hidden="true">▥</span>`}
                    <span class="sb-group-tab-name">${tabLabel(groupTab)}</span>
                    ${sheetTabDisabled
                      ? html`<span class="sb-sheet-disabled-tag" title="Sheet is disabled">disabled</span>`
                      : null}
                    ${fileDirty
                      ? html`<span class="sb-tab-dirty-dot" aria-label="Unsaved changes" title="Unsaved changes"></span>`
                      : null}
                  </button>
                  <button
                    type="button"
                    class="sb-group-tab-close"
                    aria-label=${`Close ${tabLabel(groupTab)}`}
                    title="Close tab"
                    onClick=${(event) => {
                      event.stopPropagation();
                      closeTabFromGroup(group.id, key);
                    }}
                  >×</button>
                </div>
              `;
            })}
          </div>
          <div class="sb-group-actions">
            ${sheet?.kind === "summary"
              ? html`
                  <button
                    type="button"
                    class="secondary sb-group-action sb-print-btn"
                    title="Print summary sheet"
                    onClick=${() => handlePrintSheet(sheet)}
                  >Print</button>
                `
              : null}
            <button
              type="button"
              class="secondary sb-group-action"
              title="Close group"
              aria-label="Close group"
              onClick=${() => closeEditorGroup(group.id)}
            >✕</button>
          </div>
        </div>
        ${body}
      </section>
    `;
  };

  const renderEditorNode = (node) => {
    if (!node) return null;
    if (node.type === "group") return renderEditorGroup(node);
    const children = node.children || [];
    return html`
      <div class="sb-editor-split ${node.direction}">
        ${children.map((child, index) => html`
          <div
            key=${child.id ?? index}
            class="sb-editor-pane"
            style=${children.length === 2 && index === 0
              ? `flex: 0 0 ${Math.round((node.ratio ?? 0.5) * 100)}%;`
              : "flex: 1 1 0;"}
          >${renderEditorNode(child)}</div>
        `)}
      </div>
    `;
  };

  const leftSize = edgeSize(layout, "left");
  const rightSize = edgeSize(layout, "right");
  const bottomSize = edgeSize(layout, "bottom");

  const dropTargets = html`
    <div class="sb-tool-drop-overlay" ref=${dropOverlayRef}>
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

  const stripDropPosition = (edge, toolId) =>
    toolIconTarget?.edge === edge && toolIconTarget.toolId === toolId
      ? toolIconTarget.position
      : null;

  return html`
    <div class="sb-editor-shell ${narrow ? "sb-narrow" : ""}">
      <div class="sb-chrome">
        <header class="sb-topbar">
          <div class="sb-topbar-left">
            <a class="sb-home-btn" href="/" title="Back to Home">← Home</a>
            <span class="sb-divider" aria-hidden="true"></span>
            <h1 class="sb-project-title" title=${session.root}>${session.name}</h1>
            <span class="sb-status-pill ${runnerStatus}">
              <span class="status-dot ${runnerStatus}"></span>
              ${runnerLabel}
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
              class="secondary sb-topbar-btn sb-restart-btn"
              disabled=${paused ? startingProject : restarting}
              title=${paused ? "Run the project workspace" : "Rerun every cell in a fresh workspace"}
              onClick=${paused ? handleStartProject : handleRestartProject}
            >
              ${paused
                ? (startingProject ? "Starting…" : "Run code")
                : (restarting ? "Restarting…" : "Restart project")}
            </button>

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
                        role="menuitemcheckbox"
                        aria-checked=${layout.formatOnSave === true}
                        onClick=${() => updateLayout((current) =>
                          setFormatOnSave(current, current.formatOnSave !== true))}
                      >
                        <span class="sb-menu-checkmark" aria-hidden="true">
                          ${layout.formatOnSave === true ? "✓" : ""}
                        </span>
                        Format on save
                      </button>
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

            <span class="sb-save-indicator ${importsSaving ? "saving" : saveState}" title=${`Last saved ${session.last_saved || ""}`}>
              ${importsSaving || saveState === "saving" ? "Saving…" : saveState === "error" ? "Save failed" : "Saved"}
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

      ${runnerActive
        ? html`
            <div class="sb-banner stale ${runnerStatus}" role="status">
              <div>
                <strong>${staleNotice.title}</strong> ${staleNotice.message}
              </div>
              ${canStartProject
                ? html`
                    <button
                      type="button"
                      class="secondary"
                      disabled=${startingProject}
                      onClick=${handleStartProject}
                    >${startingProject ? "Starting…" : staleNotice.action}</button>
                  `
                : null}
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

      <div class="sb-workspace" ref=${workspaceRef}>
        ${narrow
          ? null
          : html`
              <div class="sb-side sb-side-left">
                ${renderStrip("left")}
                ${leftSize > 0
                  ? html`
                      <div class="sb-edge-pane" style=${`width: ${leftSize}px;`}>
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
          <div class="sb-editor-area">
            ${renderEditorNode(editors.root)}
            ${undoNotice
              ? html`
                  <div class="sb-undo-toast" role="status">
                    <div>
                      ${undoNotice.error
                        ? html`<div><strong>Undo failed:</strong> ${undoNotice.error}</div>`
                        : html`<div><strong>Cell deleted.</strong></div>`}
                    </div>
                    <div class="sb-banner-actions">
                      <button
                        type="button"
                        class="secondary"
                        disabled=${undoNotice.restoring}
                        onClick=${handleUndoDelete}
                      >
                        ${undoNotice.restoring ? "Restoring…" : "Undo delete"}
                      </button>
                      <button
                        type="button"
                        class="secondary sb-dismiss-btn"
                        onClick=${undoDelete.dismiss}
                        aria-label="Dismiss"
                      >
                        ✕
                      </button>
                    </div>
                  </div>
                `
              : null}
          </div>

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
                      <div class="sb-edge-pane" style=${`width: ${rightSize}px;`}>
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
            ${toolIconTarget ? null : dropTargets}
            <div
              class="sb-tool-drag-ghost"
              style=${`left: ${toolDrag.x}px; top: ${toolDrag.y}px;`}
            >${toolTitle(toolDrag.toolId)}</div>
          `
        : null}

      ${projectTomlOpen
        ? html`
            <${ProjectTomlEditor}
              request=${request}
              runEnvironmentAction=${runEnvironmentAction}
              onClose=${() => setProjectTomlOpen(false)}
            />
          `
        : null}

      ${valueEditTarget
        ? html`
            <${VisualValueEditor}
              key=${`${valueEditTarget.name}:${valueEditTarget.kind}`}
              target=${valueEditTarget}
              request=${request}
              requestSymbols=${requestCompletionSymbols}
              sendAction=${sendAction}
              onClose=${closeValueEditor}
            />
          `
        : null}

      ${pkgExpanded
        ? html`
            <div class="sb-pkg-overlay" onClick=${() => setPkgExpanded(false)}>
              <section class="sb-pkg-dialog" role="dialog" aria-modal="true"
                aria-label="Package output" onClick=${(event) => event.stopPropagation()}>
                <header class="sb-pkg-dialog-header">
                  <h2>Package output</h2>
                  <button type="button" class="secondary" aria-label="Close package output"
                    onClick=${() => setPkgExpanded(false)}>✕</button>
                </header>
                <${ProcessPanel} pkg=${pkg} onCancel=${cancelPackage} />
              </section>
            </div>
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

setupMathJax();
initTheme().finally(() => {
  const app = document.getElementById("app");
  app.replaceChildren();
  render(html`<${EditorApp} />`, app);
});
