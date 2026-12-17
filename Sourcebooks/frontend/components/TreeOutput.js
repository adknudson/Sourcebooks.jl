import { h } from "preact";
import { useState } from "preact/hooks";
import htm from "htm";

const html = htm.bind(h);

const TREE_MIME = "application/vnd.sourcebooks.tree";

/**
 * Render one value inside a tree node. Child values arrive as the same output
 * shape used for cell outputs, so nested collections can be tree nodes.
 *
 * @param {{ output: any }} props
 */
function TreeValue({ output }) {
  if (!output) return null;
  if (output.mime === TREE_MIME) return html`<${TreeNode} node=${output.body} />`;
  return html`<span class="sb-tree-text">${output.body}</span>`;
}

function treePair(node) {
  const [key, value] = node.key_value ?? [];
  return html`
    <span class="sb-tree-pair">
      <span class="sb-tree-entry">
        <span class="sb-tree-key"><${TreeValue} output=${key} /></span>
        <span class="sb-tree-value"><${TreeValue} output=${value} /></span>
      </span>
    </span>
  `;
}

function treeElement(node, entry, index) {
  if (entry === "more") {
    return html`<span key=${`more-${index}`} class="sb-tree-more" title="More items omitted">…</span>`;
  }
  const [key, value] = entry;
  const keyText = node.type === "Dict" ? null : String(key);
  const keyContent = node.type === "Dict"
    ? html`<${TreeValue} output=${key} />`
    : keyText;
  return html`
    <span class="sb-tree-entry" key=${String(index)}>
      <span class="sb-tree-key">${keyContent}</span>
      <span class="sb-tree-value"><${TreeValue} output=${value} /></span>
    </span>
  `;
}

/**
 * One collapsible node in a Pluto-style tree viewer. Clicking a collapsed node
 * expands it; clicking a nested node toggles that child instead of its parent.
 *
 * @param {{ node: any }} props
 */
function TreeNode({ node }) {
  const [collapsed, setCollapsed] = useState(true);
  if (!node) return null;
  if (node.type === "circular") return html`<em class="sb-tree-circular">circular reference</em>`;
  if (node.type === "Pair") return treePair(node);

  const elements = node.elements ?? [];
  const className = `sb-tree ${node.type} ${collapsed ? "collapsed" : ""}`.trim();

  const onClick = (event) => {
    const current = event.currentTarget;
    const ancestorCollapsed = current.parentElement?.closest(".sb-tree.collapsed");
    if (ancestorCollapsed && ancestorCollapsed !== current) return;

    const nested = event.target.closest(".sb-tree");
    if (nested && nested !== current) {
      if (collapsed) {
        event.stopPropagation();
        setCollapsed(false);
      }
      return;
    }
    if (collapsed) {
      setCollapsed(false);
      return;
    }
    const prefix = event.target.closest(".sb-tree-prefix");
    if (prefix && prefix.parentElement === current) setCollapsed(true);
  };

  return html`
    <span class=${className} onClick=${onClick}>
      <span class="sb-tree-prefix">
        <span class="sb-tree-caret" aria-hidden="true"></span>
        <span class="sb-tree-long">${node.prefix ?? ""}</span>
        <span class="sb-tree-short">${node.prefix_short ?? ""}</span>
      </span>
      <span class="sb-tree-items ${node.type}">
        ${elements.map((entry, index) => treeElement(node, entry, index))}
      </span>
    </span>
  `;
}

/** @param {{ output: any }} props */
export function TreeOutput({ output }) {
  return html`<${TreeValue} output=${output} />`;
}
