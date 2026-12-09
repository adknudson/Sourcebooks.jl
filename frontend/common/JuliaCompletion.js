import { OPERATOR_SYMBOLS, SUB_CHARMAP, SUP_CHARMAP } from "./JuliaSymbols.js";

const DEBOUNCE_MS = 75;
const SYMBOL_QUERY = /\\[\p{L}\p{N}!()+\-/:=\^_<>]*$/u;
const OPERATOR_QUERY = /\.:[^\s"'`()[\]{},.=]*$/u;

/**
 * Convert a `\^` or `\_` run to superscript or subscript characters. Return
 * `null` when the text is not a script run or no character maps. Unknown
 * characters are dropped, matching Pluto.jl.
 *
 * @param {string} text
 */
export function unicodeScript(text) {
  const charmap = text.startsWith("\\^")
    ? SUP_CHARMAP
    : text.startsWith("\\_")
      ? SUB_CHARMAP
      : null;
  if (!charmap) return null;
  const converted = [...text.slice(2)].map((char) => charmap[char] ?? "").join("");
  return converted || null;
}

async function symbolOptions(ctx, requestSymbols) {
  const match = ctx.matchBefore(SYMBOL_QUERY);
  if (!match) return null;
  const text = match.text;

  // Pluto.jl turns any run after `\^` or `\_` into superscript or subscript
  // characters. That covers sequences the LaTeX table does not list, such as
  // `\^23` or `\_12`.
  const converted = unicodeScript(text);
  if (converted !== null) {
    return {
      from: match.from,
      to: ctx.pos,
      // The label is the source text, so a filter would compare it with the
      // superscript result and hide the option.
      filter: false,
      options: [{ label: text, apply: converted, detail: converted, type: "text" }],
    };
  }

  let symbols;
  try {
    symbols = await requestSymbols();
  } catch {
    return null;
  }
  if (!symbols || ctx.aborted) return null;

  const options = [];
  for (const [label, symbol] of Object.entries(symbols.latex || {})) {
    if (label.startsWith(text)) {
      options.push({ label, apply: symbol, detail: symbol, type: "text" });
    }
  }
  for (const [label, symbol] of Object.entries(symbols.emoji || {})) {
    if (label.startsWith(text)) {
      options.push({ label, apply: symbol, detail: symbol, type: "text" });
    }
  }
  if (options.length === 0) return null;
  return { from: match.from, to: ctx.pos, options };
}

function operatorResult(ctx) {
  const match = ctx.matchBefore(OPERATOR_QUERY);
  if (!match) return null;
  const query = match.text.slice(1);
  const options = OPERATOR_SYMBOLS
    .map((operator) => `:${operator}`)
    .filter((label) => label.startsWith(query))
    .map((label) => ({ label, apply: label, type: "text" }));
  if (options.length === 0) return null;
  // Replace the colon and the partial operator, so `Base.:` becomes `Base.:+`.
  return { from: match.from + 1, to: ctx.pos, options };
}

function isBoringContext(ctx) {
  if (ctx.explicit) return false;
  const before = ctx.state.sliceDoc(Math.max(0, ctx.pos - 1), ctx.pos);
  return /^\s$/.test(before);
}

/**
 * Build a CodeMirror completion source backed by the server. Julia symbols and
 * operator names resolve locally. A server request that fails or arrives after
 * the context is stale returns no options, so typing never blocks.
 *
 * @param {(payload: { code: string, pos: number }) => Promise<any>} requestCompletion
 * @param {() => Promise<{ latex: Record<string, string>, emoji: Record<string, string> } | null>} requestSymbols
 */
export function juliaCompletionSource(requestCompletion, requestSymbols) {
  let sequence = 0;

  return async (ctx) => {
    const symbols = await symbolOptions(ctx, requestSymbols);
    if (symbols) return symbols;
    if (ctx.aborted) return null;
    const operators = operatorResult(ctx);
    if (operators) return operators;
    if (isBoringContext(ctx)) return null;

    const current = ++sequence;
    if (!ctx.explicit) {
      await new Promise((resolve) => setTimeout(resolve, DEBOUNCE_MS));
      // A newer keystroke started its own request. Drop this one.
      if (current !== sequence || ctx.aborted) return null;
    }

    let reply;
    try {
      reply = await requestCompletion({
        code: ctx.state.doc.toString(),
        pos: ctx.pos,
      });
    } catch {
      return null;
    }
    if (current !== sequence || ctx.aborted) return null;
    if (!reply || !Array.isArray(reply.items) || reply.items.length === 0) return null;

    const from = Math.max(0, Math.min(reply.start ?? ctx.pos, ctx.pos));
    const to = Math.max(from, Math.min(reply.stop ?? ctx.pos, ctx.pos));
    const paths = reply.items[0].kind === "path";
    return {
      from,
      to,
      options: reply.items.map((item) => ({
        label: item.label,
        apply: item.insert || item.label,
        type: item.kind || undefined,
        detail: item.detail || undefined,
        boost: item.from_notebook ? 1 : 0,
      })),
      validFor: paths || reply.too_long ? undefined : /^[\p{L}\p{Nl}\p{Sc}\d_!]*$/u,
    };
  };
}
