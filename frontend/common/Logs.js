export const LOG_SUMMARY_MAX = 120;
const ALERT_LEVELS = new Set(["warn", "error"]);

/** Format seconds since the run started for the log row. */
export function formatLogTime(time) {
  if (!Number.isFinite(time)) return "";
  return time < 1 ? `${time.toFixed(3)}s` : `${time.toFixed(2)}s`;
}

/** Report whether a warning or error keeps the strip highlighted. */
export function hasLogAlert(logs) {
  return Array.isArray(logs) && logs.some((log) => ALERT_LEVELS.has(log.level));
}

/** Use the last warning or error as the summary, or the last record. */
export function logSummary(logs) {
  if (!Array.isArray(logs) || logs.length === 0) return "";
  const alerts = logs.filter((log) => ALERT_LEVELS.has(log.level));
  const record = alerts.length > 0 ? alerts[alerts.length - 1] : logs[logs.length - 1];
  const text = record?.message ?? "";
  return text.length > LOG_SUMMARY_MAX
    ? `${text.slice(0, LOG_SUMMARY_MAX)}…`
    : text;
}
