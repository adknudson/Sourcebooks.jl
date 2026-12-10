import { sourceHash } from "./SourceHash.js";

/**
 * Apply one session revision to the client state.
 *
 * Structural frames carry the full session and replace it. Value and status
 * frames carry only the fields that changed; merging keeps the stable cell
 * objects and keys so the editor does not repaint unchanged outputs.
 *
 * @param {any} current
 * @param {any} patch
 * @param {{ drafts?: Record<string, string> }} [options]
 * @returns {any}
 */
export function mergeSession(current, patch, { drafts = {} } = {}) {
  if (!patch) return current;
  if (!current) return patch;

  const merged = { ...current, ...patch };
  const cells = { ...(current.cells ?? {}) };
  for (const [id, delta] of Object.entries(patch.cells ?? {})) {
    const base = cells[id];
    if (!base) {
      cells[id] = { ...delta };
      continue;
    }

    const next = { ...base, ...delta };
    const local = drafts[id];
    // The user may have typed again while the server ran the older text. Drop
    // that output so the editor never shows a value from stale source.
    if (delta.source_hash && local !== undefined && sourceHash(local) !== delta.source_hash) {
      next.output = base.output;
      next.error = base.error;
      next.runtime_ns = base.runtime_ns;
    }
    cells[id] = next;
  }
  merged.cells = cells;
  return merged;
}
