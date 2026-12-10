/**
 * Convert ANSI SGR text into HTML for the package terminal.
 *
 * Pkg writes colors, progress redraws, and cursor-control sequences. Only the
 * style codes matter here: colors and emphasis become a styled span, and every
 * other escape sequence is dropped. Text is escaped before markup is added, so
 * output from a package cannot inject HTML.
 */

const XTERM_BASE = [
  "#000000", "#cd0000", "#00cd00", "#cdcd00",
  "#0000ee", "#cd00cd", "#00cdcd", "#e5e5e5",
  "#7f7f7f", "#ff0000", "#00ff00", "#ffff00",
  "#5c5cff", "#ff00ff", "#00ffff", "#ffffff",
];

const CUBE_LEVELS = [0, 95, 135, 175, 215, 255];

const ESCAPE_SEQUENCE = /\x1b\[([0-9;]*)m|\x1b\[[0-9;?]*[a-zA-Z]|\x1b\][^\u0007]*\u0007/g;

function escapeHtml(text) {
  return text
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;");
}

/**
 * Map an xterm 256-color index to a hex color.
 * @param {number} index
 * @returns {string | null}
 */
export function colorHex(index) {
  if (!Number.isInteger(index) || index < 0 || index > 255) return null;
  if (index < 16) return XTERM_BASE[index];
  if (index < 232) {
    const offset = index - 16;
    const r = CUBE_LEVELS[Math.floor(offset / 36)];
    const g = CUBE_LEVELS[Math.floor((offset % 36) / 6)];
    const b = CUBE_LEVELS[offset % 6];
    return `#${[r, g, b].map((value) => value.toString(16).padStart(2, "0")).join("")}`;
  }
  const level = 8 + (index - 232) * 10;
  const hex = level.toString(16).padStart(2, "0");
  return `#${hex}${hex}${hex}`;
}

function emptyStyle() {
  return { bold: false, dim: false, italic: false, underline: false, fg: null, bg: null };
}

function applySgr(style, params) {
  const codes = params.length ? params.split(";").map((part) => Number(part || 0)) : [0];
  for (let index = 0; index < codes.length; index += 1) {
    const code = codes[index];
    if (code === 0) {
      Object.assign(style, emptyStyle());
    } else if (code === 1) {
      style.bold = true;
    } else if (code === 2) {
      style.dim = true;
    } else if (code === 3) {
      style.italic = true;
    } else if (code === 4) {
      style.underline = true;
    } else if (code === 22) {
      style.bold = false;
      style.dim = false;
    } else if (code === 23) {
      style.italic = false;
    } else if (code === 24) {
      style.underline = false;
    } else if (code >= 30 && code <= 37) {
      style.fg = XTERM_BASE[code - 30];
    } else if (code === 39) {
      style.fg = null;
    } else if (code >= 90 && code <= 97) {
      style.fg = XTERM_BASE[code - 90 + 8];
    } else if (code >= 40 && code <= 47) {
      style.bg = XTERM_BASE[code - 40];
    } else if (code === 49) {
      style.bg = null;
    } else if (code >= 100 && code <= 107) {
      style.bg = XTERM_BASE[code - 100 + 8];
    } else if (code === 38 || code === 48) {
      const target = code === 38 ? "fg" : "bg";
      const mode = codes[index + 1];
      if (mode === 5) {
        style[target] = colorHex(codes[index + 2]);
        index += 2;
      } else if (mode === 2) {
        const [r, g, b] = [codes[index + 2], codes[index + 3], codes[index + 4]];
        if ([r, g, b].every((value) => Number.isInteger(value))) {
          style[target] = `#${[r, g, b]
            .map((value) => Math.max(0, Math.min(255, value)).toString(16).padStart(2, "0"))
            .join("")}`;
        }
        index += 4;
      }
    }
  }
  return style;
}

function styleAttribute(style) {
  const rules = [];
  if (style.fg) rules.push(`color:${style.fg}`);
  if (style.bg) rules.push(`background-color:${style.bg}`);
  if (style.bold) rules.push("font-weight:700");
  if (style.italic) rules.push("font-style:italic");
  if (style.underline) rules.push("text-decoration:underline");
  if (style.dim) rules.push("opacity:0.65");
  return rules.join(";");
}

/**
 * Render one line of ANSI terminal output as HTML.
 * @param {string} text
 * @returns {string}
 */
export function ansiToHtml(text) {
  const source = String(text ?? "").replaceAll("\r", "");
  const style = emptyStyle();
  let html = "";
  let cursor = 0;
  let match;
  ESCAPE_SEQUENCE.lastIndex = 0;

  const emit = (chunk) => {
    if (!chunk) return;
    const attribute = styleAttribute(style);
    html += attribute ? `<span style="${attribute}">${escapeHtml(chunk)}</span>` : escapeHtml(chunk);
  };

  while ((match = ESCAPE_SEQUENCE.exec(source))) {
    emit(source.slice(cursor, match.index));
    cursor = match.index + match[0].length;
    if (match[1] !== undefined) applySgr(style, match[1]);
  }
  emit(source.slice(cursor));
  return html;
}
