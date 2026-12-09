// VS Code themes only list the keys they change, because VS Code fills the
// rest from its own defaults. These presets cover what Sourcebooks needs when
// an imported theme omits a key.
const PRESETS = {
  dark: {
    background: "#1e1e1e",
    foreground: "#d4d4d4",
    accent: "#007acc",
    error: "#f44747",
    notice: "#89d185",
    warning: "#cca700",
  },
  light: {
    background: "#ffffff",
    foreground: "#000000",
    accent: "#007acc",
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
  return relativeLuminance(color) > 0.45 ? "#111111" : "#ffffff";
}

/**
 * Find the token color for the given scope names. VS Code applies the rule
 * whose scope is the longest matching prefix, and a later rule wins a tie.
 *
 * @param {any} theme
 * @param {string[]} scopes
 * @returns {{ red: number, green: number, blue: number, alpha: number } | null}
 */
export function findTokenColor(theme, scopes) {
  const entries = Array.isArray(theme?.tokenColors) ? theme.tokenColors : [];
  let best = null;
  let bestScore = -1;
  entries.forEach((entry, index) => {
    if (!entry || typeof entry !== "object") return;
    const color = parseColor(entry?.settings?.foreground);
    if (!color) return;
    const declared = Array.isArray(entry.scope)
      ? entry.scope
      : typeof entry.scope === "string"
        ? [entry.scope]
        : [];
    for (const scope of scopes) {
      for (const candidate of declared) {
        if (typeof candidate !== "string") continue;
        const match =
          scope === candidate
            ? candidate.length + 1000
            : scope.startsWith(candidate + ".")
              ? candidate.length
              : -1;
        if (match < 0) continue;
        const score = match * 10000 + index;
        if (score > bestScore) {
          bestScore = score;
          best = color;
        }
      }
    }
  });
  return best;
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
    const found = findTokenColor(theme, scopes) ?? findTokenColor(fallbackTheme, scopes);
    return toCss(opaque(found ?? fallback, background));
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
    "--sb-summary-surface": toCss(mix(accent, background, dark ? 0.07 : 0.04)),
    "--sb-summary-card-bg": toCss(panel),
    "--sb-summary-card-border": toCss(line),
    "--sb-ok": toCss(notice),
    "--sb-warn": toCss(warning),
    "--sb-err": toCss(error),
    "--sb-disabled-bg": dark ? "rgb(139 139 139 / 18%)" : "rgb(139 139 139 / 12%)",

    "--cm-color-editor-text": toCss(foreground),
    "--cm-color-comment": token(["comment"], muted),
    "--cm-color-keyword": token(["keyword", "storage.type", "storage"], accent),
    "--cm-color-definition": token(
      ["keyword.operator.assignment", "keyword.operator"],
      foreground,
    ),
    "--cm-color-control-operator": token(["keyword.control", "keyword.operator"], accent),
    "--cm-color-symbol": token(["constant.other.symbol", "constant.language", "constant"], accent),
    "--cm-color-command": token(["entity.name.function", "support.function"], accent),
    "--cm-color-macro": token(
      ["entity.name.function.macro", "meta.preprocessor", "entity.name.function.preprocessor"],
      accent,
    ),
    "--cm-color-string": token(["string"], notice),
    "--cm-color-variable": token(["variable", "entity.name.function"], foreground),
    "--cm-color-typedef-shadow": token(["entity.name.type", "support.type"], line),
    "--cm-color-literal": token(["constant.numeric", "constant.language"], accent),
    "--cm-filter-type": dark ? "brightness(80%) saturate(80%)" : "brightness(150%) saturate(50%)",
    "--cm-color-bracket": toCss(
      opaque(
        firstColor(colors, ["editorBracketMatch.foreground"]) ??
          findTokenColor(theme, ["punctuation.definition", "punctuation"]) ??
          findTokenColor(fallbackTheme, ["punctuation.definition", "punctuation"]) ??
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
