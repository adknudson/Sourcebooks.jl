import { SUB_CHARMAP, SUP_CHARMAP } from "./JuliaSymbols.js";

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

/**
 * Find a backslash symbol query that ends at the cursor.
 *
 * @param {string} text
 * @param {number} cursor
 * @returns {{ from: number, to: number, text: string } | null}
 */
export function unicodeCompletionQuery(text, cursor) {
  const before = String(text ?? "").slice(0, cursor);
  const match = before.match(SYMBOL_QUERY);
  if (!match) return null;
  return { from: cursor - match[0].length, to: cursor, text: match[0] };
}

/**
 * Return the completion options for one backslash query.
 *
 * @param {string} query
 * @param {{ latex?: Record<string, string>, emoji?: Record<string, string> } | null} symbols
 * @returns {{ label: string, apply: string, detail: string }[]}
 */
export function unicodeCompletionOptions(query, symbols) {
  const converted = unicodeScript(query);
  if (converted !== null) {
    return [{ label: query, apply: converted, detail: converted }];
  }
  const options = [];
  for (const table of [symbols?.latex, symbols?.emoji]) {
    if (!table) continue;
    for (const [label, symbol] of Object.entries(table)) {
      if (label === query) {
        options.unshift({ label, apply: symbol, detail: symbol });
      } else if (label.startsWith(query)) {
        options.push({ label, apply: symbol, detail: symbol });
      }
    }
  }
  return options;
}

/**
 * Complete one backslash query at the cursor. Returns the replacement range
 * and the matching options, or null when there is no query or no match.
 *
 * @param {string} text
 * @param {number} cursor
 * @param {{ latex?: Record<string, string>, emoji?: Record<string, string> } | null} symbols
 * @returns {{ from: number, to: number, query: string,
 *   options: { label: string, apply: string, detail: string }[] } | null}
 */
export function unicodeTabCompletion(text, cursor, symbols) {
  const query = unicodeCompletionQuery(text, cursor);
  if (!query) return null;
  const options = unicodeCompletionOptions(query.text, symbols);
  if (options.length === 0) return null;
  return { from: query.from, to: query.to, query: query.text, options };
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

/**
 * Return the completion label for an operator name. The `:` operator needs
 * parentheses, so a replacement does not produce `::`.
 */
export function operatorCompletionText(label) {
  return label === ":" ? `:(${label})` : `:${label}`;
}

function operatorContext(ctx) {
  const match = ctx.matchBefore(OPERATOR_QUERY);
  if (!match) return null;
  // Remove the colon from the query. Julia then completes the module field
  // normally, and the operator names arrive with the other field results.
  const colon = match.from + 1;
  const code = ctx.state.doc.toString();
  return {
    code: code.slice(0, colon) + code.slice(colon + 1),
    pos: ctx.pos - 1,
  };
}

function operatorItems(reply, cursor) {
  if (!reply || !Array.isArray(reply.items)) return null;
  const from = Math.max(0, Math.min(reply.start ?? cursor, cursor));
  const options = reply.items.map((item) => {
    const text = operatorCompletionText(item.label);
    return {
      label: text,
      apply: text,
      type: item.kind || undefined,
      detail: item.detail || undefined,
    };
  });
  if (options.length === 0) return null;
  return {
    from,
    to: cursor,
    options,
    validFor: /^:[^\s"'`()[\]{},.=]*$/u,
  };
}

function isBoringContext(ctx) {
  if (ctx.explicit) return false;
  const before = ctx.state.sliceDoc(Math.max(0, ctx.pos - 1), ctx.pos);
  return /^\s$/.test(before);
}

function isAutomaticQuoteCompletion(ctx) {
  if (ctx.explicit) return false;
  const before = ctx.state.sliceDoc(Math.max(0, ctx.pos - 1), ctx.pos);
  return before === "\"" || before === "'";
}

/**
 * Build a CodeMirror completion source backed by the server. Symbols, names,
 * and operators all come from Julia. A server request that fails or arrives
 * after the context is stale returns no options, so typing never blocks.
 *
 * @param {(payload: { code: string, pos: number, operators?: boolean }) => Promise<any>} requestCompletion
 * @param {() => Promise<{ latex: Record<string, string>, emoji: Record<string, string> } | null>} requestSymbols
 */
export function juliaCompletionSource(requestCompletion, requestSymbols) {
  let sequence = 0;

  return async (ctx) => {
    if (isAutomaticQuoteCompletion(ctx)) return null;
    const symbols = await symbolOptions(ctx, requestSymbols);
    if (symbols) return symbols;
    if (ctx.aborted) return null;

    const operator = operatorContext(ctx);
    if (!operator && isBoringContext(ctx)) return null;

    const current = ++sequence;
    if (!ctx.explicit) {
      await new Promise((resolve) => setTimeout(resolve, DEBOUNCE_MS));
      // A newer keystroke started its own request. Drop this one.
      if (current !== sequence || ctx.aborted) return null;
    }

    let reply;
    try {
      reply = await requestCompletion(operator
        ? { code: operator.code, pos: operator.pos, operators: true }
        : { code: ctx.state.doc.toString(), pos: ctx.pos });
    } catch {
      return null;
    }
    if (current !== sequence || ctx.aborted) return null;
    if (operator) return operatorItems(reply, ctx.pos);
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
