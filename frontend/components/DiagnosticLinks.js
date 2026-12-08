import { h } from "preact";
import htm from "htm";

const html = htm.bind(h);

/**
 * @param {{
 *   cellIds?: string[],
 *   cells: Record<string, { id: string, sheet: string, definitions: string[] }>,
 *   onJump: (cellId: string) => void,
 * }} props
 */
export function DiagnosticLinks({ cellIds, cells, onJump }) {
  const targets = (cellIds ?? []).map((id) => cells[id]).filter(Boolean);
  if (targets.length === 0) return null;

  return html`
    <ul class="sb-diagnostic-links">
      ${targets.map((cell) => html`
        <li key=${cell.id}>
          <button type="button" class="secondary" onClick=${() => onJump(cell.id)}>
            ${cell.sheet}: ${cell.definitions?.join(", ") || `Cell ${cell.id.slice(0, 8)}`}
          </button>
        </li>
      `)}
    </ul>
  `;
}
