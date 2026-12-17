import { HighlightStyle, tags } from "./imports/CodemirrorPlutoSetup.js";
import { colorToCss, fontStyleCss, resolveTokenStyle } from "./theme-map.js";
import { SCOPE_MAPS } from "./theme-scopes.js";

function tagFromKey(key) {
  const open = key.indexOf("(");
  if (open === -1) return tags[key];
  if (!key.endsWith(")")) return undefined;
  const modifier = tags[key.slice(0, open)];
  if (typeof modifier !== "function") return undefined;
  const base = tagFromKey(key.slice(open + 1, -1));
  return base ? modifier(base) : undefined;
}

function specForStyle(style) {
  const spec = { ...fontStyleCss(style.fontStyle) };
  if (style.foreground) spec.color = colorToCss(style.foreground);
  return spec;
}

const cacheWithoutTheme = new Map();
const cacheWithFallbackOnly = new WeakMap();
const cacheWithoutFallback = new WeakMap();
const cacheWithFallback = new WeakMap();

function languageCache() {
  return new Map();
}

function isObject(value) {
  return Boolean(value) && typeof value === "object";
}

function readCache(language, theme, fallback) {
  const key = language ?? "";
  if (!isObject(theme)) {
    if (!isObject(fallback)) return cacheWithoutTheme.get(key);
    return cacheWithFallbackOnly.get(fallback)?.get(key);
  }
  if (!isObject(fallback)) {
    return cacheWithoutFallback.get(theme)?.get(key);
  }
  return cacheWithFallback.get(theme)?.get(fallback)?.get(key);
}

function writeCache(language, theme, fallback, style) {
  const key = language ?? "";
  if (!isObject(theme)) {
    if (!isObject(fallback)) {
      cacheWithoutTheme.set(key, style);
      return;
    }
    let byLanguage = cacheWithFallbackOnly.get(fallback);
    if (!byLanguage) {
      byLanguage = languageCache();
      cacheWithFallbackOnly.set(fallback, byLanguage);
    }
    byLanguage.set(key, style);
    return;
  }
  if (!isObject(fallback)) {
    let byLanguage = cacheWithoutFallback.get(theme);
    if (!byLanguage) {
      byLanguage = languageCache();
      cacheWithoutFallback.set(theme, byLanguage);
    }
    byLanguage.set(key, style);
    return;
  }
  let byFallback = cacheWithFallback.get(theme);
  if (!byFallback) {
    byFallback = new WeakMap();
    cacheWithFallback.set(theme, byFallback);
  }
  let byLanguage = byFallback.get(fallback);
  if (!byLanguage) {
    byLanguage = languageCache();
    byFallback.set(fallback, byLanguage);
  }
  byLanguage.set(key, style);
}

/**
 * Build one CodeMirror highlight style for a language from the active VS Code
 * theme. The same TextMate resolver that powers `themeVariables` picks every
 * token color and font style.
 *
 * @param {string | null | undefined} language
 * @param {any} theme
 * @param {any} [fallbackTheme]
 * @returns {HighlightStyle}
 */
export function buildThemeHighlightStyle(language, theme, fallbackTheme = null) {
  const cached = readCache(language, theme, fallbackTheme);
  if (cached) return cached;

  const map = language ? SCOPE_MAPS[language] : null;
  const specs = [];
  if (map) {
    for (const [tagPath, scopes] of Object.entries(map)) {
      const tag = tagFromKey(tagPath);
      if (!tag) continue;
      const style = resolveTokenStyle(theme, scopes, fallbackTheme);
      specs.push({ tag, ...specForStyle(style) });
    }
  }
  const highlightStyle = HighlightStyle.define(specs, {
    all: { color: "var(--cm-color-editor-text)" },
  });
  writeCache(language, theme, fallbackTheme, highlightStyle);
  return highlightStyle;
}
