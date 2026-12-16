import test from "node:test";
import assert from "node:assert/strict";
import {
  compatIsCustom,
  compatMode,
  importPackageNames,
  importNameRanges,
  importStatusMap,
  markFor,
  pickerCompat,
  registryVersionList,
} from "../common/Imports.js";

test("a plain using line names one package", () => {
  assert.deepEqual(importPackageNames("using TOML"), ["TOML"]);
  assert.deepEqual(importPackageNames("using ΔWorkbook"), ["ΔWorkbook"]);
});

test("a comma list names every package", () => {
  assert.deepEqual(importPackageNames("using TOML, Dates"), ["TOML", "Dates"]);
  assert.deepEqual(importPackageNames("import TOML, Dates"), ["TOML", "Dates"]);
});

test("comments and semicolons preserve package names and ranges", () => {
  const text = "using TOML; import Dates # using Ignored";
  assert.deepEqual(importNameRanges(text), [
    { name: "TOML", from: 6, to: 10 },
    { name: "Dates", from: 19, to: 24 },
  ]);
  assert.deepEqual(importPackageNames("using TOML, Dates # helpers"), ["TOML", "Dates"]);
});

test("a using list keeps only the module name", () => {
  assert.deepEqual(importPackageNames("using TOML: parse, print"), ["TOML"]);
});

test("a dotted import names the root module", () => {
  assert.deepEqual(importPackageNames("import TOML.parse"), ["TOML"]);
  assert.deepEqual(importPackageNames("using TOML.parse: parse"), ["TOML"]);
});

test("an alias keeps the package name", () => {
  assert.deepEqual(importPackageNames("import TOML as T"), ["TOML"]);
  assert.deepEqual(importPackageNames("import TOML.parse as p"), ["TOML"]);
});

test("a repeated name appears once", () => {
  assert.deepEqual(importPackageNames("using TOML\nusing TOML"), ["TOML"]);
});

test("relative imports and comments name no package", () => {
  assert.deepEqual(importPackageNames("using .Relative\nusing ..Parent"), []);
  assert.deepEqual(importPackageNames("# using Comment\nx = 1"), []);
});

test("extra spacing still parses", () => {
  assert.deepEqual(importPackageNames("  using   TOML  "), ["TOML"]);
});

test("name ranges point at the package token", () => {
  const text = "using TOML, Dates";
  assert.deepEqual(importNameRanges(text), [
    { name: "TOML", from: 6, to: 10 },
    { name: "Dates", from: 12, to: 17 },
  ]);
});

test("a range on a later line uses the document offset", () => {
  const text = "using TOML\nimport Dates as D";
  assert.deepEqual(importNameRanges(text), [
    { name: "TOML", from: 6, to: 10 },
    { name: "Dates", from: 18, to: 23 },
  ]);
});

test("a status map is keyed by package name", () => {
  const map = importStatusMap([
    { name: "TOML", status: "installed" },
    { name: "DataFrames", status: "missing" },
  ]);
  assert.equal(map.get("TOML").status, "installed");
  assert.equal(map.get("DataFrames").status, "missing");
  assert.equal(map.get("Missing"), undefined);
});

test("each status maps to one mark", () => {
  assert.equal(markFor("installed").icon, "check");
  assert.equal(markFor("stdlib").icon, "check");
  assert.equal(markFor("missing").icon, "cloud");
  assert.equal(markFor("unknown").icon, "error");
  assert.equal(markFor("nonsense").icon, "error");
});

test("picker compat entries are exact versions", () => {
  assert.equal(pickerCompat("1.6.1"), "=1.6.1");
  assert.equal(compatIsCustom("=1.6.1"), false);
  assert.equal(compatIsCustom("= 1.6.1"), false);
  assert.equal(compatIsCustom("~1.6.1"), true);
  assert.equal(compatIsCustom(">=1.6, <2"), true);
  assert.equal(compatIsCustom(""), false);
  assert.equal(compatMode(""), "latest");
  assert.equal(compatMode("=1.6.1"), "exact");
  assert.equal(compatMode(">=1.6, <2"), "custom");
});

test("registry version list removes duplicates and keeps newest first", () => {
  assert.deepEqual(registryVersionList([
    { versions: ["2.0.0", "1.0.0"] },
    { versions: ["2.0.0", "1.5.0"] },
  ]), ["2.0.0", "1.0.0", "1.5.0"]);
  assert.deepEqual(registryVersionList(null), []);
});
