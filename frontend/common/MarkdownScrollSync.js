/**
 * Line-based scroll mapping for the split Markdown preview.
 *
 * Source elements carry `data-line` and optional `data-line-end` attributes.
 * The map turns those elements into piecewise linear anchors between preview
 * pixel offsets and source lines in both directions.
 */

const SAME_OFFSET_EPSILON = 0.01;
const SAME_LINE_EPSILON = 1e-6;

/**
 * Create a guard that ignores programmatic scroll events for a short time.
 *
 * @param {number} durationMs
 */
export function createScrollFeedbackGuard(durationMs = 150) {
  /** @type {Map<string, number>} */
  const deadlines = new Map();
  return {
    suppress(target, now = Date.now()) {
      deadlines.set(target, now + durationMs);
    },
    isSuppressed(target, now = Date.now()) {
      const deadline = deadlines.get(target);
      if (deadline === undefined) return false;
      if (now < deadline) return true;
      deadlines.delete(target);
      return false;
    },
    clear(target) {
      if (target === undefined) {
        deadlines.clear();
      } else {
        deadlines.delete(target);
      }
    },
  };
}

/**
 * Build offset and line sorted anchor lists from measured block entries.
 *
 * Entries with a non-positive height are hidden or collapsed and are ignored.
 * A multi-line block adds a second anchor at its bottom edge so intermediate
 * source lines map across the block height.
 *
 * @param {Array<{
 *   line: number,
 *   endLine?: number,
 *   top: number,
 *   height: number,
 *   hidden?: boolean,
 * }>} entries
 */
export function buildLineMap(entries) {
  /** @type {Array<{ top: number, line: number, order: number }>} */
  const candidates = [];
  let order = 0;
  for (const entry of entries || []) {
    if (!entry || entry.hidden) continue;
    const line = Number(entry.line);
    const top = Number(entry.top);
    const height = Number(entry.height);
    const endLine = entry.endLine == null ? line : Number(entry.endLine);
    if (!Number.isFinite(line) || !Number.isFinite(top) || !Number.isFinite(height)) continue;
    if (line < 1 || height <= 0) continue;
    candidates.push({ top, line, order: order++ });
    if (Number.isFinite(endLine) && endLine > line) {
      candidates.push({ top: top + height, line: endLine, order: order++ });
    }
  }
  candidates.sort((a, b) => a.top - b.top || a.order - b.order);
  const byOffset = [];
  for (const point of candidates) {
    const previous = byOffset[byOffset.length - 1];
    if (previous && Math.abs(previous.top - point.top) < SAME_OFFSET_EPSILON) {
      byOffset[byOffset.length - 1] = point;
    } else {
      byOffset.push(point);
    }
  }

  const lineCandidates = candidates
    .map((point, index) => ({ ...point, index }))
    .sort((a, b) => a.line - b.line || a.top - b.top || a.order - b.order);
  const byLine = [];
  for (const point of lineCandidates) {
    const previous = byLine[byLine.length - 1];
    if (previous && Math.abs(previous.line - point.line) < SAME_LINE_EPSILON) continue;
    byLine.push(point);
  }
  return { byOffset, byLine };
}

/**
 * Convert a preview scroll offset to a fractional one-based source line.
 *
 * @param {{ byOffset?: Array<{ top: number, line: number }> } | Array<{ top: number, line: number }>} map
 * @param {number} offset
 * @returns {number | null}
 */
export function lineForPreviewOffset(map, offset) {
  const points = Array.isArray(map) ? map : map?.byOffset;
  if (!points || points.length === 0 || !Number.isFinite(offset)) return null;
  if (offset <= points[0].top) return points[0].line;
  const last = points[points.length - 1];
  if (offset >= last.top) return last.line;
  let low = 0;
  let high = points.length - 1;
  while (low + 1 < high) {
    const middle = (low + high) >> 1;
    if (points[middle].top <= offset) low = middle;
    else high = middle;
  }
  const before = points[low];
  const after = points[high];
  const span = after.top - before.top;
  if (span <= 0) return after.line;
  return before.line + ((offset - before.top) / span) * (after.line - before.line);
}

/**
 * Convert a fractional one-based source line to a preview scroll offset.
 *
 * @param {{ byLine?: Array<{ top: number, line: number }> } | Array<{ top: number, line: number }>} map
 * @param {number} line
 * @returns {number | null}
 */
export function offsetForSourceLine(map, line) {
  const points = Array.isArray(map) ? map : map?.byLine;
  if (!points || points.length === 0 || !Number.isFinite(line)) return null;
  const target = Math.max(1, line);
  if (target <= points[0].line) return points[0].top;
  const last = points[points.length - 1];
  if (target >= last.line) return last.top;
  let low = 0;
  let high = points.length - 1;
  while (low + 1 < high) {
    const middle = (low + high) >> 1;
    if (points[middle].line <= target) low = middle;
    else high = middle;
  }
  const before = points[low];
  const after = points[high];
  const span = after.line - before.line;
  if (span <= 0) return before.top;
  return before.top + ((target - before.line) / span) * (after.top - before.top);
}

/**
 * Measure rendered blocks under `root` relative to the preview scroll node.
 *
 * @param {ParentNode | null | undefined} root
 * @param {HTMLElement | null | undefined} container
 */
export function collectLineMap(root, container) {
  if (!root || !container || typeof root.querySelectorAll !== "function") return buildLineMap([]);
  const containerRect = container.getBoundingClientRect();
  const scrollTop = container.scrollTop || 0;
  const entries = [];
  for (const element of root.querySelectorAll("[data-line]")) {
    if (element.hidden) continue;
    if (typeof element.getClientRects === "function" && element.getClientRects().length === 0) {
      continue;
    }
    const rawLine = element.getAttribute("data-line");
    const line = Number.parseInt(rawLine || "", 10);
    if (!Number.isFinite(line)) continue;
    const rawEnd = element.getAttribute("data-line-end");
    const parsedEnd = Number.parseInt(rawEnd || "", 10);
    const endLine = Number.isFinite(parsedEnd) ? parsedEnd : line;
    const rect = element.getBoundingClientRect();
    if (!rect || !(rect.height > 0)) continue;
    entries.push({
      line,
      endLine,
      top: rect.top - containerRect.top + scrollTop,
      height: rect.height,
    });
  }
  return buildLineMap(entries);
}
