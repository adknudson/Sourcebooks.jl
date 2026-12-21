import hljs from "../imports/HighlightJs.js";

const SUPPORTED_LANGUAGES = new Set(["julia", "julia-repl"]);

/**
 * Highlight fenced code blocks with supported language classes in place.
 * Call this after inserting sanitized Markdown HTML into the document.
 *
 * @param {Element | null | undefined} root
 */
export function highlightCodeBlocks(root) {
  if (!root) return;
  for (const block of root.querySelectorAll("pre > code")) {
    const languageClass = Array.from(block.classList)
      .find((name) => name.startsWith("language-"));
    const language = languageClass?.slice("language-".length);
    if (!language || !SUPPORTED_LANGUAGES.has(language)) continue;
    if (block.dataset.highlighted === "yes") continue;
    try {
      block.innerHTML = hljs.highlight(block.textContent ?? "", {
        language,
        ignoreIllegals: true,
      }).value;
      block.classList.add("hljs");
      block.dataset.highlighted = "yes";
    } catch {
      // Keep the original code text if highlighting fails.
    }
  }
}
