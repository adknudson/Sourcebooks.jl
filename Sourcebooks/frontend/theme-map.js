const parsedTokenThemeCache = new WeakMap();

// VS Code themes only list the keys they change, because VS Code fills the
// rest from its own defaults. These presets cover what Sourcebooks needs when
// an imported theme omits a key.
const PRESETS = {
  dark: {
    background: "#1e1e1e",
    foreground: "#d4d4d4",
    accent: "#8ab4f8",
    error: "#f44747",
    notice: "#89d185",
    warning: "#cca700",
  },
  light: {
    background: "#ffffff",
    foreground: "#000000",
    accent: "#1d4ed8",
    error: "#cd3131",
    notice: "#388a34",
    warning: "#bf8803",
  },
};

/**
 * Parse a CSS hex color with three, four, six, or eight digits. Alpha is kept
 * so a theme can express translucent selections and borders.
 *
 * @param {unknown} value
 * @returns {{ red: number, green: number, blue: number, alpha: number } | null}
 */
export function parseColor(value) {
  if (typeof value !== "string") return null;
  const match = /^#([0-9a-f]{3,8})$/i.exec(value.trim());
  if (!match) return null;
  let digits = match[1];
  if (digits.length === 3 || digits.length === 4) {
    digits = [...digits].map((digit) => digit + digit).join("");
  }
  if (digits.length !== 6 && digits.length !== 8) return null;
  return {
    red: parseInt(digits.slice(0, 2), 16),
    green: parseInt(digits.slice(2, 4), 16),
    blue: parseInt(digits.slice(4, 6), 16),
    alpha: digits.length === 8 ? parseInt(digits.slice(6, 8), 16) / 255 : 1,
  };
}

function channel(value) {
  return value.toString(16).padStart(2, "0");
}

function toCss(color) {
  if (color.alpha >= 0.999) {
    return `#${channel(color.red)}${channel(color.green)}${channel(color.blue)}`;
  }
  const alpha = Math.round(color.alpha * 1000) / 1000;
  return `rgba(${color.red}, ${color.green}, ${color.blue}, ${alpha})`;
}

// Composite the top color over the bottom color. Both colors keep their alpha
// so translucent theme values stay translucent in the result.
function blend(top, bottom) {
  const alpha = top.alpha + bottom.alpha * (1 - top.alpha);
  if (alpha <= 0) return { red: 0, green: 0, blue: 0, alpha: 0 };
  const mix = (topValue, bottomValue) =>
    Math.round(
      (topValue * top.alpha + bottomValue * bottom.alpha * (1 - top.alpha)) / alpha,
    );
  return {
    red: mix(top.red, bottom.red),
    green: mix(top.green, bottom.green),
    blue: mix(top.blue, bottom.blue),
    alpha,
  };
}

function mix(color, base, amount) {
  return blend({ ...color, alpha: amount }, base);
}

function opaque(color, base) {
  return color.alpha >= 1 ? color : blend(color, base);
}

function withAlpha(color, alpha) {
  return { ...color, alpha };
}

function firstColor(colors, keys) {
  for (const key of keys) {
    const color = parseColor(colors[key]);
    if (color) return color;
  }
  return null;
}

function relativeLuminance(color) {
  const linear = (value) => {
    const scaled = value / 255;
    return scaled <= 0.04045 ? scaled / 12.92 : ((scaled + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue);
}

function contrastInk(color) {
  return relativeLuminance(color) > 0.18 ? "#111111" : "#ffffff";
}

/** Font style flags match the bit mask that VS Code uses for token rules. */
const FONT_ITALIC = 1;
const FONT_BOLD = 2;
const FONT_UNDERLINE = 4;
const FONT_STRIKETHROUGH = 8;
const FONT_STYLE_FLAGS = {
  italic: FONT_ITALIC,
  bold: FONT_BOLD,
  underline: FONT_UNDERLINE,
  strikethrough: FONT_STRIKETHROUGH,
};

/**
 * Parse a VS Code `fontStyle` string into a bit mask. Returns `null` when the
 * rule does not set a font style, and `0` when it explicitly clears one.
 *
 * @param {unknown} value
 * @returns {number | null}
 */
export function parseFontStyle(value) {
  if (typeof value !== "string") return null;
  let bits = 0;
  for (const part of value.trim().split(/\s+/)) {
    if (!part) continue;
    bits |= FONT_STYLE_FLAGS[part] ?? 0;
  }
  return bits;
}

/**
 * Convert a resolved font style bit mask to CSS declarations. A missing style
 * resolves to the normal, non-decorated form.
 *
 * @param {number | null | undefined} fontStyle
 * @returns {{ fontStyle: string, fontWeight: string, textDecoration: string }}
 */
export function fontStyleCss(fontStyle) {
  const bits = fontStyle ?? 0;
  const decorations = [];
  if (bits & FONT_UNDERLINE) decorations.push("underline");
  if (bits & FONT_STRIKETHROUGH) decorations.push("line-through");
  return {
    fontStyle: bits & FONT_ITALIC ? "italic" : "normal",
    fontWeight: bits & FONT_BOLD ? "700" : "400",
    textDecoration: decorations.length ? decorations.join(" ") : "none",
  };
}

function splitScopeAlternatives(value) {
  const result = [];
  let depth = 0;
  let start = 0;
  for (let index = 0; index < value.length; index++) {
    const char = value[index];
    if (char === "(") depth++;
    else if (char === ")" && depth > 0) depth--;
    else if (char === "," && depth === 0) {
      result.push(value.slice(start, index));
      start = index + 1;
    }
  }
  result.push(value.slice(start));
  return result.map((part) => part.trim()).filter(Boolean);
}

function parseSelectorAlternative(text, index, foreground, fontStyle) {
  const normalized = text.trim().replace(/\s*>\s*/g, " > ");
  if (!normalized) return null;
  const tokens = normalized.split(/\s+/).filter(Boolean);
  if (!tokens.length) return null;

  const parts = [];
  let current = [];
  for (const token of tokens) {
    if (token === "-") {
      parts.push(current);
      current = [];
    } else {
      current.push(token);
    }
  }
  parts.push(current);

  const positive = parts[0] ?? [];
  if (!positive.length || positive[positive.length - 1] === ">") return null;
  const exclusions = parts
    .slice(1)
    .filter((part) => part.length && part[part.length - 1] !== ">");

  const target = positive[positive.length - 1];
  const parentPatterns = positive.slice(0, -1).reverse();

  return {
    index,
    foreground,
    fontStyle,
    positive,
    exclusions,
    targetDepth: target.split(".").length,
    parentPatterns,
  };
}

function parseTokenTheme(theme) {
  if (!theme || typeof theme !== "object") return { defaults: [], rules: [] };
  const cached = parsedTokenThemeCache.get(theme);
  if (cached) return cached;

  const defaults = [];
  const rules = [];
  const entries = Array.isArray(theme.tokenColors)
    ? theme.tokenColors
    : Array.isArray(theme.settings)
      ? theme.settings
      : [];
  entries.forEach((entry, index) => {
    if (!entry || typeof entry !== "object") return;
    const settings = entry.settings && typeof entry.settings === "object" ? entry.settings : {};
    const foreground = parseColor(settings.foreground);
    const fontStyle = parseFontStyle(settings.fontStyle);
    if (foreground === null && fontStyle === null) return;

    const selectors = [];
    if (typeof entry.scope === "string") {
      selectors.push(...splitScopeAlternatives(entry.scope));
    } else if (Array.isArray(entry.scope)) {
      for (const scope of entry.scope) {
        if (typeof scope === "string") selectors.push(...splitScopeAlternatives(scope));
      }
    }

    if (!selectors.length) {
      if (Array.isArray(entry.scope) && entry.scope.length === 0) return;
      defaults.push({ index, foreground, fontStyle });
      return;
    }
    for (const selector of selectors) {
      const parsed = parseSelectorAlternative(selector, index, foreground, fontStyle);
      if (parsed) rules.push(parsed);
    }
  });

  rules.sort(compareSpecificity);
  const parsed = { defaults, rules };
  parsedTokenThemeCache.set(theme, parsed);
  return parsed;
}

function matchesScope(scopeName, scopePattern) {
  return (
    scopePattern === scopeName ||
    (scopeName.startsWith(scopePattern) && scopeName[scopePattern.length] === ".")
  );
}

function matchesParentPatterns(stack, leafIndex, parentPatterns) {
  let position = leafIndex - 1;
  for (let index = 0; index < parentPatterns.length; index++) {
    let pattern = parentPatterns[index];
    let mustMatch = false;
    if (pattern === ">") {
      if (index === parentPatterns.length - 1) return false;
      pattern = parentPatterns[++index];
      mustMatch = true;
    }
    while (position >= 0) {
      if (matchesScope(stack[position], pattern)) break;
      if (mustMatch) return false;
      position--;
    }
    if (position < 0) return false;
    position--;
  }
  return true;
}

function ruleMatchesAt(rule, stack, frameIndex) {
  const target = rule.positive[rule.positive.length - 1];
  if (!matchesScope(stack[frameIndex], target)) return false;
  if (!matchesParentPatterns(stack, frameIndex, rule.parentPatterns)) return false;
  for (const exclusion of rule.exclusions) {
    const excludedTarget = exclusion[exclusion.length - 1];
    if (!excludedTarget || excludedTarget === ">") continue;
    const excludedParents = exclusion.slice(0, -1).reverse();
    for (let index = stack.length - 1; index >= 0; index--) {
      if (
        matchesScope(stack[index], excludedTarget) &&
        matchesParentPatterns(stack, index, excludedParents)
      ) {
        return false;
      }
    }
  }
  return true;
}

function compareSpecificity(a, b) {
  if (a.targetDepth !== b.targetDepth) return a.targetDepth - b.targetDepth;
  let aIndex = 0;
  let bIndex = 0;
  while (true) {
    // Child combinators add no specificity of their own.
    while (a.parentPatterns[aIndex] === ">") aIndex++;
    while (b.parentPatterns[bIndex] === ">") bIndex++;
    if (aIndex >= a.parentPatterns.length || bIndex >= b.parentPatterns.length) break;
    const diff = a.parentPatterns[aIndex].length - b.parentPatterns[bIndex].length;
    if (diff !== 0) return diff;
    aIndex++;
    bIndex++;
  }
  if (a.parentPatterns.length !== b.parentPatterns.length) {
    return a.parentPatterns.length - b.parentPatterns.length;
  }
  return a.index - b.index;
}

function normalizeScopeStack(scopes) {
  if (typeof scopes === "string") {
    const trimmed = scopes.trim();
    return trimmed ? [trimmed] : [];
  }
  if (Array.isArray(scopes)) {
    return scopes
      .filter((scope) => typeof scope === "string" && scope.trim())
      .map((scope) => scope.trim());
  }
  return [];
}

function resolveRawTokenStyle(theme, stack) {
  const { defaults, rules } = parseTokenTheme(theme);
  let foreground = null;
  let fontStyle = null;
  for (const rule of defaults) {
    if (rule.foreground) foreground = rule.foreground;
    if (rule.fontStyle !== null) fontStyle = rule.fontStyle;
  }
  for (let frameIndex = 0; frameIndex < stack.length; frameIndex++) {
    for (const rule of rules) {
      if (!ruleMatchesAt(rule, stack, frameIndex)) continue;
      if (rule.foreground) foreground = rule.foreground;
      if (rule.fontStyle !== null) fontStyle = rule.fontStyle;
    }
  }
  return { foreground, fontStyle };
}

/**
 * Resolve the style of a token scope stack (outermost scope first). Theme
 * selectors support comma alternatives, descendant paths, child combinators,
 * `-` exclusions, and VS Code specificity ordering. The result is merged in
 * scope-frame order, so a deeper scope overrides an earlier property only
 * when it sets that property.
 *
 * @param {any} theme
 * @param {string | string[]} scopes
 * @param {any} [fallbackTheme]
 * @returns {{
 *   foreground: { red: number, green: number, blue: number, alpha: number } | null,
 *   fontStyle: number | null,
 * }}
 */
export function resolveTokenStyle(theme, scopes, fallbackTheme = null) {
  const stack = normalizeScopeStack(scopes);
  const primary = stack.length
    ? resolveRawTokenStyle(theme, stack)
    : { foreground: null, fontStyle: null };
  if (!fallbackTheme || (primary.foreground !== null && primary.fontStyle !== null)) {
    return primary;
  }
  const fallback = stack.length
    ? resolveRawTokenStyle(fallbackTheme, stack)
    : { foreground: null, fontStyle: null };
  return {
    foreground: primary.foreground ?? fallback.foreground,
    fontStyle: primary.fontStyle !== null ? primary.fontStyle : fallback.fontStyle,
  };
}

/**
 * Find the token color for a TextMate scope stack (outermost scope first).
 *
 * @param {any} theme
 * @param {string | string[]} scopes
 * @param {any} [fallbackTheme]
 * @returns {{ red: number, green: number, blue: number, alpha: number } | null}
 */
export function findTokenColor(theme, scopes, fallbackTheme = null) {
  return resolveTokenStyle(theme, scopes, fallbackTheme).foreground;
}

/**
 * Convert a parsed color back to a CSS color string.
 *
 * @param {{ red: number, green: number, blue: number, alpha: number }} color
 * @returns {string}
 */
export function colorToCss(color) {
  return toCss(color);
}

/**
 * Map one normalized VS Code theme to the CSS custom properties that the
 * launcher and editor use. When a theme leaves out token colors,
 * `fallbackTheme` supplies them, usually the built-in theme of the same type.
 *
 * @param {any} theme
 * @param {any} [fallbackTheme]
 * @returns {Record<string, string>}
 */
export function themeVariables(theme, fallbackTheme = null) {
  const colors = theme?.colors ?? {};
  const dark = theme?.type === "dark";
  const preset = dark ? PRESETS.dark : PRESETS.light;
  const presetBackground = parseColor(preset.background);
  const background = opaque(
    firstColor(colors, ["editor.background"]) ?? presetBackground,
    presetBackground,
  );
  const foreground = opaque(
    firstColor(colors, ["editor.foreground"]) ?? parseColor(preset.foreground),
    background,
  );
  const panel = opaque(
    firstColor(colors, ["sideBar.background", "editorWidget.background", "menu.background"]) ??
      mix(foreground, background, dark ? 0.06 : 0.035),
    background,
  );
  const muted = opaque(
    firstColor(colors, [
      "descriptionForeground",
      "sideBar.foreground",
      "tab.inactiveForeground",
      "input.placeholderForeground",
    ]) ?? mix(foreground, background, 0.55),
    background,
  );
  const line = opaque(
    firstColor(colors, [
      "panel.border",
      "editorGroup.border",
      "widget.border",
      "menu.border",
      "editorGroupHeader.tabsBorder",
    ]) ?? mix(foreground, panel, dark ? 0.16 : 0.12),
    panel,
  );
  const accent = opaque(
    firstColor(colors, [
      "button.background",
      "focusBorder",
      "activityBarBadge.background",
      "list.focusAndSelectionOutline",
    ]) ?? parseColor(preset.accent),
    background,
  );
  const accentInk = opaque(
    firstColor(colors, ["button.foreground"]) ?? parseColor(contrastInk(accent)),
    accent,
  );
  const error = opaque(
    firstColor(colors, [
      "errorForeground",
      "statusBarItem.errorForeground",
      "statusBarItem.errorBackground",
    ]) ?? parseColor(preset.error),
    background,
  );
  const notice = opaque(
    firstColor(colors, [
      "testing.iconPassed",
      "terminal.ansiGreen",
      "gitDecoration.addedResourceForeground",
    ]) ?? parseColor(preset.notice),
    background,
  );
  const warning = opaque(
    firstColor(colors, ["editorWarning.foreground", "terminal.ansiYellow"]) ??
      parseColor(preset.warning),
    background,
  );
  const codeBackground = opaque(
    firstColor(colors, ["textCodeBlock.background"]) ?? mix(foreground, panel, 0.06),
    panel,
  );
  const inputBackground = opaque(
    firstColor(colors, ["editorWidget.background", "input.background"]) ??
      mix(foreground, background, dark ? 0.04 : 0.02),
    background,
  );
  const runAreaBackground = opaque(
    firstColor(colors, [
      "sideBar.background",
      "editorGroupHeader.tabsBackground",
      "titleBar.activeBackground",
    ]) ?? mix(foreground, background, dark ? 0.06 : 0.03),
    background,
  );

  const token = (scopes, fallback) => {
    const found = resolveTokenStyle(theme, scopes, fallbackTheme).foreground ?? fallback;
    return toCss(opaque(found, background));
  };

  const selection =
    firstColor(colors, [
      "editor.selectionBackground",
      "editor.selectionHighlightBackground",
      "editor.inactiveSelectionBackground",
    ]) ?? withAlpha(accent, 0.3);

  return {
    "--bg": toCss(background),
    "--panel": toCss(panel),
    "--ink": toCss(foreground),
    "--muted": toCss(muted),
    "--line": toCss(line),
    "--accent": toCss(accent),
    "--accent-ink": toCss(accentInk),
    "--error": toCss(error),
    "--error-bg": toCss(mix(error, background, dark ? 0.16 : 0.09)),
    "--notice": toCss(notice),
    "--notice-bg": toCss(mix(notice, background, dark ? 0.16 : 0.09)),
    "--code-bg": toCss(codeBackground),
    "--shadow": dark
      ? "0 1px 2px rgb(0 0 0 / 30%), 0 12px 30px rgb(0 0 0 / 18%)"
      : "0 1px 2px rgb(16 24 40 / 6%), 0 8px 24px rgb(16 24 40 / 5%)",

    "--sb-editor-bg": toCss(background),
    "--sb-cell-bg": toCss(
      opaque(firstColor(colors, ["editor.background"]) ?? background, background),
    ),
    "--sb-input-bg": toCss(inputBackground),
    "--sb-shoulder-hover": dark ? "rgb(255 255 255 / 6%)" : "rgb(0 0 0 / 5%)",
    "--sb-runarea-bg": toCss(runAreaBackground),
    "--sb-runarea-ink": toCss(muted),
    "--sb-dirty-accent": toCss(warning),
    "--sb-dirty-gutter": toCss(withAlpha(warning, 0.18)),
    "--sb-calculation-bg": toCss(mix(accent, background, dark ? 0.18 : 0.1)),
    "--sb-calculation-ink": toCss(accent),
    "--sb-summary-bg": toCss(mix(accent, background, dark ? 0.16 : 0.09)),
    "--sb-summary-ink": toCss(accent),
    "--sb-ok": toCss(notice),
    "--sb-warn": toCss(warning),
    "--sb-err": toCss(error),
    "--sb-disabled-bg": dark ? "rgb(139 139 139 / 18%)" : "rgb(139 139 139 / 12%)",

    "--cm-color-editor-text": toCss(foreground),
    "--cm-color-comment": token(["source.julia", "comment.line.number-sign.julia"], muted),
    "--cm-color-keyword": token(["source.julia", "keyword.other.julia"], accent),
    "--cm-color-definition": token(["source.julia", "keyword.operator.assignment.julia"], foreground),
    "--cm-color-control-operator": token(["source.julia", "keyword.control.julia"], accent),
    "--cm-color-symbol": token(["source.julia", "constant.other.symbol.julia"], accent),
    "--cm-color-command": token(["source.julia", "entity.name.function.julia"], accent),
    "--cm-color-macro": token(["source.julia", "support.function.macro.julia"], accent),
    "--cm-color-string": token(["source.julia", "string.quoted.double.julia"], notice),
    "--cm-color-variable": token(["source.julia", "variable.other.julia"], foreground),
    "--cm-color-typedef-shadow": token(["source.julia", "entity.name.type.julia"], line),
    "--cm-color-literal": token(["source.julia", "constant.numeric.julia"], accent),
    "--cm-filter-type": dark ? "brightness(80%) saturate(80%)" : "brightness(150%) saturate(50%)",
    "--cm-color-bracket": toCss(
      opaque(
        firstColor(colors, ["editorBracketMatch.foreground"]) ??
          resolveTokenStyle(theme, ["source.julia", "meta.bracket.julia"], fallbackTheme)
            .foreground ??
          foreground,
        background,
      ),
    ),
    "--cm-color-line-numbers": toCss(
      opaque(
        firstColor(colors, ["editorLineNumber.foreground"]) ??
          mix(foreground, background, 0.45),
        background,
      ),
    ),
    "--cm-selection-background": toCss(selection),
    "--cm-color-matchingBracket": toCss(
      opaque(firstColor(colors, ["editorBracketMatch.foreground"]) ?? foreground, background),
    ),
    "--cm-color-matchingBracket-bg": toCss(
      firstColor(colors, ["editorBracketMatch.background"]) ?? withAlpha(accent, 0.25),
    ),
  };
}
