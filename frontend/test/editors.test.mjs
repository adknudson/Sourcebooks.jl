import test from "node:test";
import assert from "node:assert/strict";
import {
  MAX_GROUPS,
  activeGroupOf,
  activeTabOf,
  allGroups,
  closeGroup,
  closeSheetTabs,
  closeTab,
  defaultEditors,
  findGroup,
  focusGroup,
  groupCount,
  moveTab,
  moveTabSplit,
  normalizeEditors,
  openDocument,
  pinTab,
  removeMissingSheets,
  renameSheetTabs,
  reorderTab,
  setActiveTab,
  sheetTab,
  splitGroup,
  tabKey,
} from "../common/Editors.js";

function withSheets(names) {
  let editors = defaultEditors();
  names.forEach((name, index) => {
    editors = openDocument(editors, index === 0 ? "g1" : "g1", sheetTab(name));
  });
  return editors;
}

test("the default editor tree has one empty group", () => {
  const editors = defaultEditors();
  assert.equal(groupCount(editors), 1);
  assert.equal(editors.activeGroup, "g1");
  assert.deepEqual(activeGroupOf(editors).tabs, []);
});

test("openDocument adds a tab and activates it", () => {
  const editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  const group = activeGroupOf(editors);
  assert.deepEqual(group.tabs.map(tabKey), ["sheet:sheet1.jl", "sheet:sheet2.jl"]);
  assert.equal(group.active, "sheet:sheet2.jl");
});

test("opening the same sheet twice focuses the existing tab", () => {
  const editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  const refocused = openDocument(editors, "g1", sheetTab("sheet1.jl"));
  assert.equal(activeTabOf(findGroup(refocused.root, "g1")).id, "sheet1.jl");
  assert.equal(findGroup(refocused.root, "g1").tabs.length, 2);
});

test("setActiveTab rejects a tab outside the group", () => {
  const editors = withSheets(["sheet1.jl"]);
  assert.equal(setActiveTab(editors, "g1", "sheet:missing.jl"), editors);
});

test("closeTab picks the neighbor and keeps the sole empty group", () => {
  const editors = withSheets(["sheet1.jl", "sheet2.jl", "sheet3.jl"]);
  const closed = closeTab(editors, "g1", "sheet:sheet2.jl");
  assert.deepEqual(findGroup(closed.root, "g1").tabs.map(tabKey), [
    "sheet:sheet1.jl",
    "sheet:sheet3.jl",
  ]);
  assert.equal(findGroup(closed.root, "g1").active, "sheet:sheet3.jl");

  const emptied = closeTab(closeTab(closeTab(closed, "g1", "sheet:sheet1.jl"), "g1", "sheet:sheet3.jl"), "g1", "sheet:sheet3.jl");
  assert.equal(groupCount(emptied), 1);
  assert.deepEqual(findGroup(emptied.root, "g1").tabs, []);
});

test("closeTab removes an empty group when another group exists", () => {
  let editors = withSheets(["sheet1.jl"]);
  editors = splitGroup(editors, "g1", "row");
  assert.equal(groupCount(editors), 2);
  const closed = closeTab(editors, "g2", "sheet:sheet1.jl");
  assert.equal(groupCount(closed), 1);
  assert.equal(closed.activeGroup, "g1");
});

test("splitGroup copies the active tab into a new group", () => {
  const editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  const split = splitGroup(editors, "g1", "row");
  assert.equal(groupCount(split), 2);
  assert.equal(split.root.type, "split");
  assert.equal(split.root.direction, "row");
  assert.equal(split.activeGroup, "g2");
  assert.deepEqual(findGroup(split.root, "g2").tabs.map(tabKey), ["sheet:sheet2.jl"]);
});

test("splitGroup supports stacked splits and caps the group count", () => {
  let editors = withSheets(["sheet1.jl"]);
  editors = splitGroup(editors, "g1", "column");
  assert.equal(editors.root.direction, "column");
  editors = splitGroup(editors, "g2", "row");
  editors = splitGroup(editors, "g3", "row");
  assert.equal(groupCount(editors), MAX_GROUPS);
  const capped = splitGroup(editors, "g1", "row");
  assert.equal(capped, editors);
});

test("moving a tab closes an empty source group", () => {
  let editors = withSheets(["sheet1.jl"]);
  editors = splitGroup(editors, "g1", "row");
  const moved = moveTab(editors, "g2", "sheet:sheet1.jl", "g1");
  assert.equal(groupCount(moved), 1);
  assert.deepEqual(findGroup(moved.root, "g1").tabs.map(tabKey), ["sheet:sheet1.jl"]);
  assert.equal(moved.activeGroup, "g1");
});

test("moving the same tab within a group only activates it", () => {
  const editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  const moved = moveTab(editors, "g1", "sheet:sheet1.jl", "g1");
  assert.equal(findGroup(moved.root, "g1").active, "sheet:sheet1.jl");
  assert.equal(findGroup(moved.root, "g1").tabs.length, 2);
});

test("reorderTab moves a tab before or after another tab", () => {
  const editors = withSheets(["calculations.jl", "inputs.jl", "summary.jl"]);
  const before = reorderTab(
    editors,
    "g1",
    "sheet:inputs.jl",
    "sheet:calculations.jl",
    "before",
  );
  const group = findGroup(before.root, "g1");
  assert.deepEqual(group.tabs.map(tabKey), [
    "sheet:inputs.jl",
    "sheet:calculations.jl",
    "sheet:summary.jl",
  ]);
  assert.equal(group.active, "sheet:summary.jl");

  const after = reorderTab(before, "g1", "sheet:calculations.jl", "sheet:summary.jl", "after");
  assert.deepEqual(findGroup(after.root, "g1").tabs.map(tabKey), [
    "sheet:inputs.jl",
    "sheet:summary.jl",
    "sheet:calculations.jl",
  ]);
  assert.equal(findGroup(after.root, "g1").active, "sheet:summary.jl");
});

test("reorderTab ignores a drop that keeps the current position", () => {
  const editors = withSheets(["calculations.jl", "inputs.jl"]);
  assert.equal(
    reorderTab(editors, "g1", "sheet:inputs.jl", "sheet:calculations.jl", "after"),
    editors,
  );
  assert.equal(
    reorderTab(editors, "g1", "sheet:calculations.jl", "sheet:calculations.jl", "before"),
    editors,
  );
});

test("preview tabs replace each other and hard opens pin them", () => {
  let editors = defaultEditors();
  editors = openDocument(editors, "g1", sheetTab("first.jl"), { preview: true });
  assert.equal(findGroup(editors.root, "g1").tabs[0].preview, true);
  editors = openDocument(editors, "g1", sheetTab("second.jl"), { preview: true });
  assert.deepEqual(findGroup(editors.root, "g1").tabs.map(tabKey), ["sheet:second.jl"]);
  editors = openDocument(editors, "g1", sheetTab("pinned.jl"));
  editors = openDocument(editors, "g1", sheetTab("preview.jl"), { preview: true });
  assert.deepEqual(findGroup(editors.root, "g1").tabs.map(tabKey), [
    "sheet:preview.jl",
    "sheet:pinned.jl",
  ]);
  assert.equal(findGroup(editors.root, "g1").active, "sheet:preview.jl");
});

test("pinTab promotes a preview tab and hard opening an existing preview pins it", () => {
  let editors = openDocument(defaultEditors(), "g1", sheetTab("first.jl"), { preview: true });
  const pinned = pinTab(editors, "g1", "sheet:first.jl");
  assert.equal(findGroup(pinned.root, "g1").tabs[0].preview, undefined);
  const next = openDocument(pinned, "g1", sheetTab("second.jl"), { preview: true });
  assert.deepEqual(findGroup(next.root, "g1").tabs.map(tabKey), [
    "sheet:first.jl",
    "sheet:second.jl",
  ]);
  const opened = openDocument(next, "g1", sheetTab("second.jl"));
  assert.equal(findGroup(opened.root, "g1").tabs[1].preview, undefined);
});

test("restored preview tabs become pinned", () => {
  const editors = openDocument(defaultEditors(), "g1", sheetTab("first.jl"), { preview: true });
  const restored = normalizeEditors(JSON.parse(JSON.stringify(editors)));
  assert.equal(findGroup(restored.root, "g1").tabs[0].preview, undefined);
});

test("dragging a preview tab to another group pins it", () => {
  let editors = openDocument(defaultEditors(), "g1", sheetTab("first.jl"));
  editors = splitGroup(editors, "g1", "row");
  editors = openDocument(editors, "g2", sheetTab("preview.jl"), { preview: true });
  editors = closeTab(editors, "g2", "sheet:first.jl");
  const moved = moveTab(editors, "g2", "sheet:preview.jl", "g1");
  assert.equal(findGroup(moved.root, "g1").tabs[1].preview, undefined);
  assert.equal(groupCount(moved), 1);
});

test("dragging a tab to a side splits the group and moves the tab", () => {
  const editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  const split = moveTabSplit(editors, "g1", "sheet:sheet2.jl", "g1", "right");
  assert.equal(groupCount(split), 2);
  assert.equal(split.root.direction, "row");
  assert.deepEqual(findGroup(split.root, "g1").tabs.map(tabKey), ["sheet:sheet1.jl"]);
  assert.deepEqual(findGroup(split.root, "g2").tabs.map(tabKey), ["sheet:sheet2.jl"]);
  assert.equal(split.activeGroup, "g2");
  assert.equal(split.root.children[0].id, "g1");
  assert.equal(split.root.children[1].id, "g2");

  const left = moveTabSplit(editors, "g1", "sheet:sheet2.jl", "g1", "left");
  assert.equal(left.root.children[0].id, "g2");
  assert.equal(left.root.children[1].id, "g1");

  const bottom = moveTabSplit(editors, "g1", "sheet:sheet2.jl", "g1", "bottom");
  assert.equal(bottom.root.direction, "column");
  assert.equal(bottom.root.children[1].id, "g2");
});

test("dragging the only tab of a group to another group edge moves it there", () => {
  let editors = withSheets(["sheet1.jl"]);
  editors = splitGroup(editors, "g1", "row");
  const moved = moveTabSplit(editors, "g2", "sheet:sheet1.jl", "g1", "bottom");
  assert.equal(groupCount(moved), 2);
  assert.equal(moved.root.direction, "column");
  assert.equal(findGroup(moved.root, "g1").tabs.length, 1);
  assert.deepEqual(findGroup(moved.root, "g2").tabs.map(tabKey), ["sheet:sheet1.jl"]);
});

test("dragging the only tab of a single group around does not split it", () => {
  const editors = withSheets(["sheet1.jl"]);
  assert.equal(moveTabSplit(editors, "g1", "sheet:sheet1.jl", "g1", "right"), editors);
});

test("closeGroup collapses the parent split", () => {
  let editors = withSheets(["sheet1.jl"]);
  editors = splitGroup(editors, "g1", "row");
  const closed = closeGroup(editors, "g1");
  assert.equal(groupCount(closed), 1);
  assert.deepEqual(findGroup(closed.root, "g2").tabs.map(tabKey), ["sheet:sheet1.jl"]);
});

test("closeGroup clears the tabs of the sole group", () => {
  const editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  const closed = closeGroup(editors, "g1");
  assert.equal(groupCount(closed), 1);
  const group = findGroup(closed.root, "g1");
  assert.deepEqual(group.tabs, []);
  assert.equal(group.active, null);

  const empty = defaultEditors();
  assert.equal(closeGroup(empty, "g1"), empty);
});

test("closeSheetTabs closes every tab for one sheet", () => {
  let editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  editors = splitGroup(editors, "g2", "row");
  const closed = closeSheetTabs(editors, "sheet1.jl");
  for (const group of allGroups(closed.root)) {
    assert.equal(group.tabs.some((tab) => tab.id === "sheet1.jl"), false);
  }
});

test("renameSheetTabs updates each group without activating a background tab", () => {
  let editors = withSheets(["sheet2.jl", "sheet1.jl"]);
  editors = splitGroup(editors, "g1", "row");
  editors = setActiveTab(editors, "g1", "sheet:sheet2.jl");
  const renamed = renameSheetTabs(editors, "sheet1.jl", "inputs.jl");
  for (const group of allGroups(renamed.root)) {
    assert.equal(group.tabs.some((tab) => tab.id === "sheet1.jl"), false);
    assert.equal(group.tabs.some((tab) => tab.id === "inputs.jl"), true);
  }
  assert.equal(findGroup(renamed.root, "g1").active, "sheet:sheet2.jl");
  assert.equal(findGroup(renamed.root, "g2").active, "sheet:inputs.jl");
});

test("renameSheetTabs merges a duplicate target tab", () => {
  const editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  let next = openDocument(editors, "g1", sheetTab("sheet1.jl"));
  const group = findGroup(next.root, "g1");
  next = {
    ...next,
    root: {
      ...next.root,
      tabs: [...group.tabs, sheetTab("renamed.jl")],
      active: "sheet:sheet1.jl",
    },
  };
  const renamed = renameSheetTabs(next, "sheet1.jl", "renamed.jl");
  const result = findGroup(renamed.root, "g1");
  assert.equal(result.tabs.filter((tab) => tab.id === "renamed.jl").length, 1);
  assert.equal(result.active, "sheet:renamed.jl");
});

test("removeMissingSheets closes only missing sheet tabs", () => {
  let editors = withSheets(["sheet1.jl", "sheet2.jl"]);
  editors = openDocument(editors, "g1", { kind: "file", id: "README.md" });
  const pruned = removeMissingSheets(editors, ["sheet2.jl"]);
  const tabs = findGroup(pruned.root, "g1").tabs;
  assert.deepEqual(tabs.map(tabKey), ["sheet:sheet2.jl", "file:README.md"]);
  assert.equal(removeMissingSheets(pruned, ["sheet2.jl"]), pruned);
});

test("file tabs restore and survive missing-sheet pruning", () => {
  let editors = openDocument(defaultEditors(), "g1", { kind: "file", id: "README.md" });
  editors = openDocument(editors, "g1", { kind: "file", id: "src/sheet1.jl" });
  const restored = normalizeEditors(JSON.parse(JSON.stringify(editors)));
  assert.deepEqual(findGroup(restored.root, "g1").tabs.map(tabKey), [
    "file:README.md",
    "file:src/sheet1.jl",
  ]);
  const pruned = removeMissingSheets(restored, []);
  assert.equal(pruned, restored);
});

test("a missing file tab is kept so the UI can show a notice", () => {
  let editors = openDocument(defaultEditors(), "g1", { kind: "file", id: "gone.md" });
  const restored = normalizeEditors(JSON.parse(JSON.stringify(editors)));
  const pruned = removeMissingSheets(restored, ["sheet1.jl"]);
  assert.deepEqual(findGroup(pruned.root, "g1").tabs.map(tabKey), ["file:gone.md"]);
});

test("restore keeps unknown document kinds and unknown fields", () => {
  const raw = {
    activeGroup: "g1",
    future: 3,
    root: {
      type: "group",
      id: "g1",
      futureGroupField: "keep",
      active: "file:README.md",
      tabs: [
        { kind: "file", id: "README.md", futureTabField: true },
        { kind: "image", id: "plot.png" },
      ],
    },
  };
  const editors = normalizeEditors(raw);
  const group = findGroup(editors.root, "g1");
  assert.equal(group.futureGroupField, "keep");
  assert.equal(group.tabs[0].futureTabField, true);
  assert.deepEqual(group.tabs.map(tabKey), ["file:README.md", "image:plot.png"]);
  assert.equal(editors.future, 3);
});

test("a malformed editor tree falls back to one group", () => {
  for (const raw of [null, {}, { root: { type: "split", children: [] } }, { root: 7 }]) {
    const editors = normalizeEditors(raw);
    assert.equal(groupCount(editors), 1);
    assert.equal(activeGroupOf(editors).id, "g1");
  }
});

test("restoring a layout caps both group count and split depth", () => {
  const group = (id) => ({ type: "group", id, tabs: [] });
  const wide = normalizeEditors({
    root: { type: "split", children: Array.from({ length: MAX_GROUPS + 1 }, (_, i) => group(`g${i + 1}`)) },
  });
  assert.equal(groupCount(wide), MAX_GROUPS);

  let root = group("too-deep");
  for (let depth = 0; depth < 3000; depth += 1) {
    root = { type: "split", children: [root] };
  }
  assert.equal(activeGroupOf(normalizeEditors({ root })).id, "g1");
});

test("focusGroup ignores unknown groups", () => {
  const editors = defaultEditors();
  assert.equal(focusGroup(editors, "missing"), editors);
});
