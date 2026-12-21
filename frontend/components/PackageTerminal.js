import { h } from "preact";
import { useLayoutEffect, useMemo, useRef } from "preact/hooks";
import htm from "htm";
import { ansiToHtml } from "../common/Ansi.js";

const html = htm.bind(h);

const SPIN_CHARS = "◐◓◑◒⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏";
const SPIN_PATTERN = new RegExp(`[${SPIN_CHARS}]`, "g");
const STICK_THRESHOLD = 24;

function lineMarkup(line) {
  return ansiToHtml(line).replace(SPIN_PATTERN, (char) => `<span class="sb-spin">${char}</span>`);
}

/**
 * Scrolling terminal for package output. It follows the newest line unless the
 * user scrolled up, and it keeps its scroll position between renders.
 *
 * @param {{ lines: string[], status: string }} props
 */
export function PackageTerminal({ lines, status }) {
  const scrollerRef = useRef(/** @type {HTMLDivElement | null} */ (null));
  const followRef = useRef(true);

  const markup = useMemo(() => lines.map(lineMarkup).join("\n"), [lines]);

  useLayoutEffect(() => {
    const node = scrollerRef.current;
    if (!node) return;
    if (followRef.current) node.scrollTop = node.scrollHeight;
  }, [markup]);

  const onScroll = (event) => {
    const node = event.currentTarget;
    followRef.current =
      node.scrollHeight - node.scrollTop - node.clientHeight < STICK_THRESHOLD;
  };

  return html`
    <div class="sb-pkg-terminal ${status}" ref=${scrollerRef} onScroll=${onScroll}
      role="log" aria-live="polite" aria-label="Package output">
      ${lines.length === 0
        ? html`<p class="muted sb-pkg-empty">No package output yet.</p>`
        : html`<pre class="sb-pkg-pre" dangerouslySetInnerHTML=${{ __html: markup }}></pre>`}
    </div>
  `;
}
