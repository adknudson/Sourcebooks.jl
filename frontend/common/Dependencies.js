/** @typedef {"source" | "upstream" | "downstream" | "both"} DependencyRole */

export const dependencyLabels = {
  source: "Selected cell",
  upstream: "Upstream",
  downstream: "Downstream",
  both: "Upstream and downstream",
};

/**
 * @param {Record<string, { id: string, disabled: boolean, definitions: string[], references: string[] }>} cells
 */
export function dependencyGraph(cells) {
  const active = Object.values(cells).filter((cell) => !cell.disabled);
  /** @type {Map<string, string[]>} */
  const definitions = new Map();
  for (const cell of active) {
    for (const name of cell.definitions) {
      if (!definitions.has(name)) definitions.set(name, []);
      definitions.get(name).push(cell.id);
    }
  }

  const upstream = new Map(active.map((cell) => [cell.id, new Set()]));
  const downstream = new Map(active.map((cell) => [cell.id, new Set()]));
  for (const cell of active) {
    for (const name of cell.references) {
      for (const source of definitions.get(name) ?? []) {
        if (source === cell.id) continue;
        upstream.get(cell.id).add(source);
        downstream.get(source).add(cell.id);
      }
    }
  }
  return { upstream, downstream };
}

/** @param {Map<string, Set<string>>} edges @param {string} id @param {boolean} transitive */
function neighbors(edges, id, transitive) {
  if (!transitive) return edges.get(id) ?? new Set();

  const seen = new Set([id]);
  const pending = [id];
  while (pending.length > 0) {
    for (const next of edges.get(pending.pop()) ?? []) {
      if (seen.has(next)) continue;
      seen.add(next);
      pending.push(next);
    }
  }
  seen.delete(id);
  return seen;
}

/** @param {ReturnType<typeof dependencyGraph>} graph @param {string | null} id @param {boolean} transitive */
export function dependencyMarks(graph, id, transitive) {
  /** @type {Map<string, DependencyRole>} */
  const marks = new Map();
  if (!id || !graph.upstream.has(id)) return marks;

  marks.set(id, "source");
  for (const parent of neighbors(graph.upstream, id, transitive)) marks.set(parent, "upstream");
  for (const child of neighbors(graph.downstream, id, transitive)) {
    marks.set(child, marks.has(child) ? "both" : "downstream");
  }
  return marks;
}
