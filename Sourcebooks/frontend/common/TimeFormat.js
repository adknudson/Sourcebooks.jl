/**
 * Format a duration in nanoseconds using Pluto.jl's compact unit scaling.
 * @param {number | null | undefined} timeNs
 * @returns {string}
 */
export function prettytime(timeNs) {
  if (timeNs == null || !Number.isFinite(timeNs)) {
    return "---";
  }

  const units = ["ns", "μs", "ms", "s"];
  let value = Math.max(0, Number(timeNs));
  let idx = 0;
  while (idx < units.length - 1 && value >= 1000) {
    idx += 1;
    value /= 1000;
  }

  const digits = idx === 0 ? 0 : value < 10 ? 2 : value < 100 ? 1 : 0;
  const formatted = digits === 0 ? Math.round(value).toString() : value.toFixed(digits);
  return `${formatted}\u00a0${units[idx]}`;
}
