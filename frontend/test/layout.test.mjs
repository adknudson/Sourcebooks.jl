import test from "node:test";
import assert from "node:assert/strict";
import {
  MAX_LAYOUT_BYTES,
  MAX_TOOL_SIZE,
  MIN_TOOL_SIZE,
  cloneLayout,
  defaultLayout,
  edgeSize,
  findTool,
  hideAllTools,
  hideTool,
  mergeLayout,
  MIN_SLOT_FRACTION,
  moveTool,
  moveToolRelative,
  parseLayout,
  resizeSlotBoundary,
  serializeLayout,
  setActiveTool,
  setEdgeSize,
  setFormatOnSave,
  setSlotSize,
  setSlotVisible,
  showTool,
  slotPlacementValue,
  toolsForEdge,
  toggleTool,
  visibleSlotFractions,
  visibleSlots,
} from "../common/Layout.js";

test("the default layout places the built-in tools", () => {
  const layout = defaultLayout();
  assert.deepEqual(layout.toolAreas.left[0].tools, ["solution", "files"]);
  assert.equal(layout.toolAreas.left[0].active, "solution");
  assert.equal(layout.toolAreas.left[0].visible, true);
  assert.deepEqual(layout.toolAreas.left[1].tools, ["imports"]);
  assert.equal(layout.toolAreas.left[1].visible, false);
  assert.deepEqual(layout.toolAreas.right[0].tools, ["variables"]);
  assert.equal(layout.toolAreas.right[0].visible, true);
  assert.deepEqual(layout.toolAreas.right[1].tools, ["docs"]);
  assert.equal(layout.toolAreas.right[1].visible, false);
  assert.deepEqual(layout.toolAreas.bottom, []);
  const ids = ["left", "right", "bottom"].flatMap((edge) =>
    toolsForEdge(layout, edge).map((entry) => entry.toolId));
  for (const id of ids) {
    assert.ok(!["test", "tests", "debug", "debugger", "explorer", "process"].includes(id.toLowerCase()));
  }
});

test("parse falls back with a warning on malformed JSON", () => {
  const { layout, warning } = parseLayout("{not json");
  assert.match(warning, /not valid JSON/);
  assert.deepEqual(layout, defaultLayout());
});

test("parse falls back on the wrong shape", () => {
  const parsed = parseLayout("[1, 2, 3]");
  assert.match(parsed.warning, /wrong shape/);
  assert.deepEqual(parsed.layout, defaultLayout());
});

test("parse falls back on an oversized layout", () => {
  const parsed = parseLayout("x".repeat(MAX_LAYOUT_BYTES + 1));
  assert.match(parsed.warning, /too large/);
});

test("parse restores a stored layout", () => {
  const stored = defaultLayout();
  stored.toolAreas.left[0].size = 340;
  stored.toolAreas.left[1].visible = true;
  const parsed = parseLayout(serializeLayout(stored));
  assert.equal(parsed.warning, "");
  assert.equal(parsed.layout.toolAreas.left[0].size, 340);
  assert.equal(parsed.layout.toolAreas.left[1].visible, true);
});

test("retired pane and debugging tool ids are dropped from stored layouts", () => {
  const stored = defaultLayout();
  stored.toolAreas.right[0].tools.push("test", "Tests", "debug");
  stored.toolAreas.right[0].active = "debug";
  const { layout } = parseLayout(serializeLayout(stored));
  assert.deepEqual(layout.toolAreas.right[0].tools, ["variables"]);
  assert.equal(layout.toolAreas.right[0].active, "variables");

  const withProcess = defaultLayout();
  withProcess.toolAreas.right[1].tools.push("process");
  withProcess.toolAreas.right[1].active = "process";
  const retiredProcess = parseLayout(serializeLayout(withProcess));
  assert.deepEqual(retiredProcess.layout.toolAreas.right[1].tools, ["docs"]);
  assert.equal(retiredProcess.layout.toolAreas.right[1].active, "docs");

  const onlyTest = defaultLayout();
  onlyTest.toolAreas.bottom = [
    { tools: ["test"], active: "test", visible: true, size: 220 },
  ];
  const parsed = parseLayout(serializeLayout(onlyTest));
  assert.deepEqual(parsed.layout.toolAreas.bottom[0].tools, []);
  assert.equal(parsed.layout.toolAreas.bottom[0].active, null);
  assert.equal(parsed.layout.toolAreas.bottom[0].visible, false);
  assert.deepEqual(toolsForEdge(parsed.layout, "bottom"), []);

  const legacyExplorer = defaultLayout();
  legacyExplorer.toolAreas.left[0] = {
    tools: ["explorer"],
    active: "explorer",
    visible: true,
    size: 280,
  };
  const migrated = parseLayout(serializeLayout(legacyExplorer));
  assert.deepEqual(migrated.layout.toolAreas.left[0].tools, ["solution", "files"]);
  assert.equal(migrated.layout.toolAreas.left[0].active, "solution");
});

test("unknown tool ids and fields survive a round trip", () => {
  const stored = defaultLayout();
  stored.toolAreas.left[0].tools.push("third-party.tool");
  stored.toolAreas.left[0].futureField = "keep me";
  stored.futureLayoutField = 7;
  const { layout } = parseLayout(serializeLayout(stored));
  assert.ok(layout.toolAreas.left[0].tools.includes("third-party.tool"));
  assert.equal(layout.toolAreas.left[0].futureField, "keep me");
  assert.equal(layout.futureLayoutField, 7);
  const again = parseLayout(serializeLayout(layout));
  assert.ok(again.layout.toolAreas.left[0].tools.includes("third-party.tool"));
});

test("a missing edge uses the default layout", () => {
  const parsed = parseLayout(JSON.stringify({ version: 1, toolAreas: { left: [] } }));
  assert.deepEqual(parsed.layout.toolAreas.right, defaultLayout().toolAreas.right);
  assert.equal(parsed.layout.toolAreas.left[0].tools[0], "solution");
});

test("a missing known tool returns to its default position", () => {
  const parsed = parseLayout(JSON.stringify({ version: 1, toolAreas: {} }));
  assert.deepEqual(parsed.layout.toolAreas.left[0].tools, ["solution", "files"]);
  assert.deepEqual(parsed.layout.toolAreas.right[0].tools, ["variables"]);
});

test("moveTool moves between slots and clears the source", () => {
  const moved = moveTool(defaultLayout(), "solution", "right", 1);
  const found = findTool(moved, "solution");
  assert.equal(found.edge, "right");
  assert.equal(found.index, 1);
  assert.equal(found.slot.active, "solution");
  assert.equal(found.slot.visible, true);
  assert.deepEqual(moved.toolAreas.left[0].tools, ["files"]);
  assert.equal(moved.toolAreas.left[0].visible, true);
  assert.deepEqual(moved.toolAreas.left[1].tools, ["imports"]);
});


test("moveToolRelative reorders tools within a slot", () => {
  const layout = defaultLayout();
  const moved = moveToolRelative(layout, "files", "left", "solution", "before");
  const slot = moved.toolAreas.left[0];
  assert.deepEqual(slot.tools, ["files", "solution"]);
  assert.equal(slot.visible, true);
  assert.equal(slot.active, "solution");
});

test("moveToolRelative moves a tool to another slot or edge", () => {
  const layout = defaultLayout();
  const moved = moveToolRelative(layout, "solution", "left", "imports", "after");
  assert.deepEqual(moved.toolAreas.left[0].tools, ["files"]);
  assert.equal(moved.toolAreas.left[0].visible, true);
  assert.deepEqual(moved.toolAreas.left[1].tools, ["imports", "solution"]);
  assert.equal(moved.toolAreas.left[1].active, "solution");
  assert.equal(moved.toolAreas.left[1].visible, true);

  const crossEdge = moveToolRelative(layout, "imports", "right", "variables", "before");
  assert.deepEqual(crossEdge.toolAreas.right[0].tools, ["imports", "variables"]);
  assert.equal(crossEdge.toolAreas.right[0].active, "imports");
});

test("moveToolRelative ignores invalid targets", () => {
  const layout = defaultLayout();
  assert.equal(moveToolRelative(layout, "solution", "left", "solution", "before"), layout);
  assert.equal(moveToolRelative(layout, "solution", "right", "missing", "before"), layout);
  assert.equal(moveToolRelative(layout, "solution", "left", "imports", "inside"), layout);
});

test("drops onto a new slot create that slot", () => {
  const moved = moveTool(defaultLayout(), "imports", "bottom", 0);
  assert.deepEqual(moved.toolAreas.bottom[0].tools, ["imports"]);
  assert.equal(moved.toolAreas.bottom[0].visible, true);
});

test("hide and show a tool through its slot", () => {
  const hidden = hideTool(defaultLayout(), "variables");
  const found = findTool(hidden, "variables");
  assert.equal(found.slot.visible, false);
  const shown = showTool(hidden, "variables");
  assert.equal(findTool(shown, "variables").slot.visible, true);
});

test("toggle collapses an active tool and opens an inactive one", () => {
  const closed = toggleTool(defaultLayout(), "solution");
  assert.equal(findTool(closed, "solution").slot.visible, false);
  const opened = toggleTool(closed, "solution");
  assert.equal(findTool(opened, "solution").slot.visible, true);
});

test("hiding every tool closes every slot", () => {
  const hidden = hideAllTools(defaultLayout());
  for (const edge of ["left", "right", "bottom"]) {
    assert.equal(visibleSlots(hidden, edge).length, 0);
  }
});

test("slot sizes clamp to the model range", () => {
  const tooSmall = setSlotSize(defaultLayout(), "left", 0, 10);
  assert.equal(tooSmall.toolAreas.left[0].size, MIN_TOOL_SIZE);
  const tooBig = setSlotSize(defaultLayout(), "left", 0, 10_000);
  assert.equal(tooBig.toolAreas.left[0].size, MAX_TOOL_SIZE);
  const bad = setSlotSize(defaultLayout(), "left", 0, "wide");
  assert.equal(bad.toolAreas.left[0].size, 280);
});

test("setEdgeSize resizes every slot on the edge", () => {
  const layout = setSlotVisible(defaultLayout(), "left", 1, true);
  const sized = setEdgeSize(layout, "left", 300);
  assert.equal(sized.toolAreas.left[0].size, 300);
  assert.equal(sized.toolAreas.left[1].size, 300);
  assert.equal(edgeSize(sized, "left"), 300);
});

test("active tool falls back when the active tool leaves a slot", () => {
  const layout = defaultLayout();
  layout.toolAreas.left[0].tools.push("imports");
  layout.toolAreas.left[0].active = "imports";
  const moved = moveTool(layout, "imports", "right", 0);
  assert.equal(moved.toolAreas.left[0].active, "solution");
});

test("setActiveTool rejects a tool outside the slot", () => {
  const layout = defaultLayout();
  assert.equal(setActiveTool(layout, "left", 0, "variables"), layout);
});

test("toolsForEdge keeps slot order and slotPlacementValue reports placement", () => {
  const layout = setSlotVisible(defaultLayout(), "left", 1, true);
  assert.deepEqual(toolsForEdge(layout, "left").map((entry) => entry.toolId), [
    "solution",
    "files",
    "imports",
  ]);
  assert.equal(slotPlacementValue(layout, "variables"), "right:0");
  assert.equal(slotPlacementValue(layout, "missing"), "hidden");
});

test("cloneLayout does not share nested arrays", () => {
  const layout = defaultLayout();
  const copy = cloneLayout(layout);
  copy.toolAreas.left[0].tools.push("temporary");
  assert.deepEqual(layout.toolAreas.left[0].tools, ["solution", "files"]);
});

test("mergeLayout replaces toolAreas from the stored value but keeps extras", () => {
  const merged = mergeLayout({ version: 99, toolAreas: { bottom: [{ tools: ["imports"], size: 250 }] }, extra: true });
  assert.equal(merged.extra, true);
  assert.deepEqual(merged.toolAreas.bottom[0].tools, ["imports"]);
  assert.equal(merged.toolAreas.bottom[0].size, 250);
  assert.deepEqual(merged.toolAreas.left[0].tools, ["solution", "files"]);
});

test("version 2 restores the editor tree beside the tool areas", () => {
  const stored = defaultLayout();
  stored.editors = {
    activeGroup: "g1",
    root: {
      type: "group",
      id: "g1",
      tabs: [{ kind: "sheet", id: "inputs.jl" }],
      active: "sheet:inputs.jl",
    },
  };
  const parsed = parseLayout(serializeLayout(stored));
  assert.equal(parsed.layout.version, 2);
  assert.equal(parsed.layout.editors.root.tabs[0].id, "inputs.jl");
  assert.equal(parsed.layout.editors.activeGroup, "g1");
  assert.deepEqual(parsed.layout.toolAreas.left[0].tools, ["solution", "files"]);
});

test("a version 1 layout upgrades to one editor group with the first sheet open", () => {
  const parsed = parseLayout(JSON.stringify({ version: 1, toolAreas: {} }), "inputs.jl");
  assert.equal(parsed.layout.version, 2);
  assert.equal(parsed.layout.editors.root.type, "group");
  assert.deepEqual(parsed.layout.editors.root.tabs, [{ kind: "sheet", id: "inputs.jl" }]);
});

test("format on save is opt-in and survives a round trip", () => {
  const layout = defaultLayout();
  assert.equal(layout.formatOnSave, false);

  const enabled = setFormatOnSave(layout, true);
  assert.equal(enabled.formatOnSave, true);
  assert.equal(layout.formatOnSave, false);
  assert.equal(setFormatOnSave(enabled, true), enabled);

  const parsed = parseLayout(serializeLayout(enabled));
  assert.equal(parsed.layout.formatOnSave, true);

  const fallback = parseLayout(JSON.stringify({
    ...JSON.parse(serializeLayout(enabled)),
    formatOnSave: "yes",
  }));
  assert.equal(fallback.layout.formatOnSave, false);
});

test("a new layout opens the first sheet but a saved empty group stays empty", () => {
  const initial = parseLayout(null, "inputs.jl");
  assert.equal(initial.layout.editors.root.active, "sheet:inputs.jl");
  const stored = parseLayout(serializeLayout(defaultLayout()), "inputs.jl");
  assert.deepEqual(stored.layout.editors.root.tabs, []);
});

test("visible slot fractions split missing spans evenly", () => {
  const single = visibleSlotFractions(defaultLayout(), "left");
  assert.deepEqual(single.map((entry) => entry.fraction), [1]);
  const open = setSlotVisible(defaultLayout(), "left", 1, true);
  assert.deepEqual(
    visibleSlotFractions(open, "left").map((entry) => entry.fraction),
    [0.5, 0.5],
  );
});

test("resizeSlotBoundary moves space between adjacent slots and clamps it", () => {
  const open = setSlotVisible(defaultLayout(), "left", 1, true);
  const resized = resizeSlotBoundary(open, "left", 0, 0.2);
  const fractions = visibleSlotFractions(resized, "left").map((entry) => entry.fraction);
  assert.ok(Math.abs(fractions[0] - 0.7) < 1e-9);
  assert.ok(Math.abs(fractions[1] - 0.3) < 1e-9);
  assert.equal(resized.toolAreas.left[0].span, 0.7);
  assert.equal(resized.toolAreas.right[0].span, undefined);

  const clamped = resizeSlotBoundary(open, "left", 0, 10);
  const clampedFractions = visibleSlotFractions(clamped, "left").map((entry) => entry.fraction);
  assert.ok(Math.abs(clampedFractions[0] - (1 - MIN_SLOT_FRACTION)) < 1e-9);
  assert.ok(Math.abs(clampedFractions[1] - MIN_SLOT_FRACTION) < 1e-9);

  const lowered = resizeSlotBoundary(open, "left", 0, -10);
  assert.ok(Math.abs(
    visibleSlotFractions(lowered, "left")[0].fraction - MIN_SLOT_FRACTION,
  ) < 1e-9);
});

test("resizeSlotBoundary keeps other slots and ignores missing neighbors", () => {
  const layout = setSlotVisible(defaultLayout(), "left", 1, true);
  layout.toolAreas.left.push({
    size: 220, tools: ["docs"], active: "docs", visible: true,
  });
  const resized = resizeSlotBoundary(layout, "left", 0, 0.1);
  const fractions = visibleSlotFractions(resized, "left").map((entry) => entry.fraction);
  assert.ok(Math.abs(fractions[0] - (1 / 3 + 0.1)) < 1e-9);
  assert.ok(Math.abs(fractions[1] - (1 / 3 - 0.1)) < 1e-9);
  assert.ok(Math.abs(fractions[2] - 1 / 3) < 1e-9);

  const single = defaultLayout();
  assert.equal(resizeSlotBoundary(single, "left", 0, 0.1), single);
  assert.equal(resizeSlotBoundary(layout, "left", 2, 0.1), layout);
});

test("resized tool spans survive a layout round trip", () => {
  const open = setSlotVisible(defaultLayout(), "left", 1, true);
  const resized = resizeSlotBoundary(open, "left", 0, 0.15);
  const parsed = parseLayout(serializeLayout(resized));
  const fractions = visibleSlotFractions(parsed.layout, "left").map((entry) => entry.fraction);
  assert.ok(Math.abs(fractions[0] - 0.65) < 1e-9);
  assert.ok(Math.abs(fractions[1] - 0.35) < 1e-9);
});
