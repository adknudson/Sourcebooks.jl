import { LATEX_SYMBOLS, OPERATOR_SYMBOLS } from "./JuliaSymbols.js";

const DEBOUNCE_MS = 75;
const LATEX_QUERY = /\\[\p{L}\p{N}]*$/u;
const OPERATOR_QUERY = /\.:[^\s"'`()[\]{},.=]*$/u;

function latexResult(ctx) {
  const match = ctx.matchBefore(LATEX_QUERY);
  if (!match) return null;
  const options = Object.entries(LATEX_SYMBOLS)
    .filter(([label]) => label.startsWith(match.text))
    .map(([label, symbol]) => ({
      label,
      apply: symbol,
      detail: symbol,
      type: "text",
    }));
  if (options.length === 0) return null;
  return { from: match.from, to: ctx.pos, options, filter: true };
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
 * Build a CodeMirror completion source backed by the server. Latex and
 * operator symbols resolve locally. A server request that fails or arrives
 * after the context is stale returns no options, so typing never blocks.
 *
 * @param {(payload: { code: string, pos: number }) => Promise<any>} requestCompletion
 */
export function juliaCompletionSource(requestCompletion) {
  let sequence = 0;

  return async (ctx) => {
    const latex = latexResult(ctx);
    if (latex) return latex;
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
