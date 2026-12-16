export const DIAGNOSTICS_DEBOUNCE_MS = 250;

/**
 * Normalize server diagnostics for CodeMirror. Malformed entries are dropped,
 * and offsets are clamped to the document length when it is known.
 *
 * @param {any} items
 * @param {number} [docLength]
 */
export function normalizeDiagnostics(items, docLength = Infinity) {
  if (!Array.isArray(items)) return [];
  const limit = Number.isFinite(docLength) ? Math.max(0, docLength) : Infinity;
  const normalized = [];
  for (const item of items) {
    if (!item || typeof item !== "object") continue;
    const rawFrom = Number(item.from);
    const rawTo = Number(item.to);
    if (!Number.isFinite(rawFrom) || !Number.isFinite(rawTo)) continue;
    const from = Math.min(Math.max(0, Math.trunc(rawFrom)), limit);
    const to = Math.min(Math.max(from, Math.trunc(rawTo)), limit);
    const severity = ["error", "warning", "info", "hint"].includes(item.severity)
      ? item.severity
      : "error";
    normalized.push({
      from,
      to,
      severity,
      message: typeof item.message === "string" ? item.message : String(item.message ?? ""),
    });
  }
  return normalized;
}

/**
 * Debounce syntax checks for one cell. Rapid edits replace the pending timer,
 * and a response that arrives after a newer edit is dropped.
 *
 * @param {{
 *   request: (payload: { code: string }) => Promise<any>,
 *   onDiagnostics: (diagnostics: any[]) => void,
 *   delay?: number,
 *   setTimer?: (callback: () => any, ms: number) => any,
 *   clearTimer?: (id: any) => void,
 * }} options
 */
export function createDiagnosticsScheduler({
  request,
  onDiagnostics,
  delay = DIAGNOSTICS_DEBOUNCE_MS,
  setTimer = (callback, ms) => setTimeout(callback, ms),
  clearTimer = (id) => clearTimeout(id),
}) {
  let timer = null;
  let sequence = 0;
  let stopped = false;

  return {
    schedule(code) {
      if (stopped) return;
      if (timer !== null) {
        clearTimer(timer);
        timer = null;
      }
      const current = ++sequence;
      timer = setTimer(async () => {
        timer = null;
        let diagnostics = [];
        try {
          const reply = await request({ code });
          diagnostics = normalizeDiagnostics(reply?.diagnostics);
        } catch {
          diagnostics = [];
        }
        if (stopped || current !== sequence) return;
        onDiagnostics(diagnostics);
      }, delay);
    },
    cancel() {
      stopped = true;
      sequence += 1;
      if (timer !== null) {
        clearTimer(timer);
        timer = null;
      }
    },
  };
}
