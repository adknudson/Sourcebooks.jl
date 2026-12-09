import { unpack } from "./msgpack.js";
import { themeVariables } from "./theme-map.js";

const MEDIA_QUERY = "(prefers-color-scheme: dark)";

let payload = null;
let activeTheme = null;
let media = null;
let appliedNames = new Set();
const listeners = new Set();

function prefersDark() {
  if (media) return media.matches;
  return typeof window !== "undefined" && window.matchMedia(MEDIA_QUERY).matches;
}

function selectTheme(current, darkOS) {
  if (!current) return null;
  if (current.mode === "system") {
    return darkOS ? (current.dark ?? current.light) : (current.light ?? current.dark);
  }
  // A broken imported theme falls back to the built-in theme for the OS.
  return current.theme ?? (darkOS ? current.dark : current.light) ?? null;
}

function applyVariables(variables, dark) {
  const root = document.documentElement;
  for (const [name, value] of Object.entries(variables)) {
    root.style.setProperty(name, value);
  }
  appliedNames = new Set(Object.keys(variables));
  // Tell the browser how to draw scrollbars and native form controls.
  root.style.colorScheme = dark ? "dark" : "light";
}

function clearTheme() {
  const root = document.documentElement;
  for (const name of appliedNames) {
    root.style.removeProperty(name);
  }
  appliedNames = new Set();
  root.style.removeProperty("color-scheme");
}

function update() {
  const next = selectTheme(payload, prefersDark());
  activeTheme = next ?? null;
  if (next) {
    applyVariables(themeVariables(next), next.type === "dark");
  } else {
    // A broken theme file must not hide the built-in light or dark styling.
    clearTheme();
  }
  const dark = isDarkTheme();
  for (const listener of listeners) {
    try {
      listener(dark);
    } catch {
      // One listener must not stop the others from updating.
    }
  }
}

async function requestTheme() {
  const controller = typeof AbortController === "function" ? new AbortController() : null;
  const timer = controller ? setTimeout(() => controller.abort(), 5000) : null;
  try {
    const response = await fetch("/api/theme", {
      credentials: "same-origin",
      signal: controller?.signal,
    });
    if (!response.ok) return null;
    const buffer = await response.arrayBuffer();
    if (buffer.byteLength === 0) return null;
    return unpack(new Uint8Array(buffer));
  } catch {
    return null;
  } finally {
    if (timer) clearTimeout(timer);
  }
}

/**
 * Load the saved theme and apply it before the app renders. The promise always
 * resolves, so a missing theme API does not block the page.
 */
export async function initTheme() {
  if (!media && typeof window !== "undefined") {
    media = window.matchMedia(MEDIA_QUERY);
    const onChange = () => {
      if (payload?.mode === "system") update();
    };
    if (media.addEventListener) {
      media.addEventListener("change", onChange);
    } else if (media.addListener) {
      media.addListener(onChange);
    }
  }
  payload = await requestTheme();
  update();
  return payload;
}

/**
 * Apply a payload returned by `POST /api/theme` or similar. Part 3 uses this
 * for live preview without a page reload.
 */
export function applyThemePayload(nextPayload) {
  payload = nextPayload;
  update();
}

/** True when the active theme, or the OS when in system mode, is dark. */
export function isDarkTheme() {
  if (activeTheme) return activeTheme.type === "dark";
  return prefersDark();
}

/** Run `listener` after every theme change and return an unsubscribe function. */
export function subscribeTheme(listener) {
  listeners.add(listener);
  return () => listeners.delete(listener);
}
