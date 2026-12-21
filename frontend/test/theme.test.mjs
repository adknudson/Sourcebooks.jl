import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  colorToCss,
  findTokenColor,
  fontStyleCss,
  parseFontStyle,
  resolveTokenStyle,
  themeVariables,
} from "../theme-map.js";
import { SCOPE_MAPS, languageIdForPath, scopeStackForTag } from "../theme-scopes.js";

function loadTheme(name) {
  return JSON.parse(readFileSync(new URL(`../themes/${name}`, import.meta.url), "utf8"));
}

const solarizedDark = loadTheme("solarized-dark.json");
const darkVs = loadTheme("dark_vs.json");

function hex(style) {
  return style.foreground ? colorToCss(style.foreground) : null;
}

function colorFor(theme, scopes) {
  return hex(resolveTokenStyle(theme, scopes));
}

test("Solarized resolves keyword, storage, numeric, and variable rules by scope", () => {
  assert.equal(colorFor(solarizedDark, ["source.julia", "keyword.control.julia"]), "#859900");
  assert.equal(colorFor(solarizedDark, ["source.julia", "storage.type.julia"]), "#93a1a1");
  assert.equal(colorFor(solarizedDark, ["source.julia", "constant.numeric.julia"]), "#d33682");
  assert.equal(colorFor(solarizedDark, ["source.julia", "constant.language.julia"]), "#b58900");
  assert.equal(colorFor(solarizedDark, ["source.julia", "variable.other.julia"]), "#268bd2");
  assert.equal(
    colorFor(solarizedDark, ["source.julia", "variable.other.member.julia"]),
    "#268bd2",
  );
});

test("token fontStyle merges with colors and can clear earlier style", () => {
  const comment = resolveTokenStyle(solarizedDark, [
    "source.julia",
    "comment.line.number-sign.julia",
  ]);
  assert.equal(hex(comment), "#586e75");
  assert.equal(comment.fontStyle, parseFontStyle("italic"));

  const storage = resolveTokenStyle(solarizedDark, ["source.julia", "storage.type.julia"]);
  assert.equal(hex(storage), "#93a1a1");
  assert.equal(storage.fontStyle, parseFontStyle("bold"));

  const strong = resolveTokenStyle(solarizedDark, [
    "text.html.markdown",
    "markup.bold.markdown",
  ]);
  assert.equal(hex(strong), "#d33682");
  assert.equal(strong.fontStyle, parseFontStyle("bold"));

  const typeName = resolveTokenStyle(solarizedDark, ["source.julia", "entity.name.type.julia"]);
  assert.equal(hex(typeName), "#cb4b16");
  assert.equal(typeName.fontStyle, 0);

  const fontBits = parseFontStyle("italic bold underline strikethrough");
  assert.equal(fontBits & 1, 1);
  assert.equal(fontBits & 2, 2);
  assert.equal(fontBits & 4, 4);
  assert.equal(fontBits & 8, 8);
  assert.equal(parseFontStyle(""), 0);
  assert.equal(parseFontStyle(undefined), null);

  assert.deepEqual(fontStyleCss(parseFontStyle("bold italic")), {
    fontStyle: "italic",
    fontWeight: "700",
    textDecoration: "none",
  });
  assert.deepEqual(fontStyleCss(parseFontStyle("underline strikethrough")), {
    fontStyle: "normal",
    fontWeight: "400",
    textDecoration: "underline line-through",
  });
  assert.deepEqual(fontStyleCss(null), {
    fontStyle: "normal",
    fontWeight: "400",
    textDecoration: "none",
  });
});

test("descendant, child, exclusion, and specificity selectors follow VS Code", () => {
  const combinators = {
    tokenColors: [
      { settings: { foreground: "#100000" } },
      { scope: "b a", settings: { foreground: "#200000" } },
      { scope: "b > a", settings: { foreground: "#300000" } },
      { scope: "c > b > a", settings: { foreground: "#400000" } },
      { scope: "a", settings: { foreground: "#500000" } },
    ],
  };
  assert.equal(colorFor(combinators, ["b", "a"]), "#300000");
  assert.equal(colorFor(combinators, ["b", "c", "a"]), "#200000");
  assert.equal(colorFor(combinators, ["c", "b", "a"]), "#400000");
  assert.equal(colorFor(combinators, ["c", "b", "d", "a"]), "#200000");

  const specificity = {
    tokenColors: [
      { settings: { foreground: "#100000" } },
      { scope: "y.z a.b", settings: { foreground: "#200000" } },
      { scope: "x y a.b", settings: { foreground: "#300000" } },
    ],
  };
  assert.equal(colorFor(specificity, ["x", "y.z", "a.b"]), "#200000");
  assert.equal(colorFor(specificity, ["x", "y", "a.b"]), "#300000");

  const exclusions = {
    tokenColors: [
      { settings: { foreground: "#100000" } },
      { scope: "source.ruby string - string source", settings: { foreground: "#2aa198" } },
    ],
  };
  assert.equal(colorFor(exclusions, ["source.ruby", "string.quoted.ruby"]), "#2aa198");
  assert.equal(
    colorFor(exclusions, ["source.ruby", "string.quoted.ruby", "source.ruby.embedded"]),
    "#100000",
  );
});

test("longer descendant paths beat shorter ones when both match", () => {
  const theme = {
    tokenColors: [
      { settings: { foreground: "#100000" } },
      { scope: "source string", settings: { foreground: "#200000" } },
      { scope: "text source string", settings: { foreground: "#300000" } },
    ],
  };
  assert.equal(colorFor(theme, ["text", "source", "string"]), "#300000");
  assert.equal(colorFor(theme, ["source", "string"]), "#200000");
});

test("partial themes inherit missing token colors from the fallback theme", () => {
  const partial = {
    type: "dark",
    colors: {},
    tokenColors: [{ scope: "keyword", settings: { foreground: "#123456" } }],
  };
  const keyword = resolveTokenStyle(
    partial,
    ["source.julia", "keyword.control.julia"],
    solarizedDark,
  );
  assert.equal(hex(keyword), "#123456");
  const string = resolveTokenStyle(partial, ["source.julia", "string.quoted.double.julia"], solarizedDark);
  assert.equal(hex(string), "#2aa198");
  assert.equal(findTokenColor(partial, ["source.julia", "string.quoted.double.julia"], solarizedDark), string.foreground);
});

test("language tag maps resolve Solarized snippets like VS Code", () => {
  const samples = {
    julia: {
      comment: ["#586e75", 1],
      controlKeyword: ["#859900", null],
      definitionKeyword: ["#859900", null],
      integer: ["#d33682", null],
      bool: ["#b58900", null],
      variableName: ["#268bd2", null],
      "function(definition(variableName))": ["#268bd2", null],
      macroName: ["#268bd2", null],
      "definition(typeName)": ["#cb4b16", 0],
      typeName: ["#859900", null],
      propertyName: ["#268bd2", null],
      string: ["#2aa198", null],
    },
    markdown: {
      heading: ["#268bd2", 2],
      strong: ["#d33682", 2],
      emphasis: ["#d33682", 1],
      quote: ["#859900", null],
      list: ["#b58900", null],
    },
    python: {
      comment: ["#586e75", 1],
      controlKeyword: ["#859900", null],
      definitionKeyword: ["#93a1a1", 2],
      variableName: ["#268bd2", null],
      string: ["#2aa198", null],
      float: ["#d33682", null],
      bool: ["#b58900", null],
    },
    toml: {
      propertyName: ["#859900", null],
      string: ["#2aa198", null],
      number: ["#d33682", null],
      atom: ["#b58900", null],
      comment: ["#586e75", 1],
    },
    html: {
      tagName: ["#268bd2", null],
      attributeName: ["#93a1a1", null],
      attributeValue: ["#2aa198", null],
      comment: ["#586e75", 1],
    },
    css: {
      tagName: ["#268bd2", null],
      className: ["#93a1a1", null],
      propertyName: ["#859900", null],
      number: ["#d33682", null],
    },
    javascript: {
      controlKeyword: ["#859900", null],
      definitionKeyword: ["#93a1a1", 2],
      "definition(variableName)": ["#268bd2", null],
      propertyName: ["#268bd2", null],
      number: ["#d33682", null],
      bool: ["#b58900", null],
    },
    sql: {
      keyword: ["#859900", null],
      typeName: ["#93a1a1", 2],
      name: ["#268bd2", null],
      number: ["#d33682", null],
      bool: ["#b58900", null],
    },
  };

  for (const [language, tokens] of Object.entries(samples)) {
    for (const [tagPath, [expectedColor, expectedStyle]] of Object.entries(tokens)) {
      const scopes = scopeStackForTag(language, tagPath);
      assert.ok(scopes, `${language} maps ${tagPath}`);
      assert.equal(scopes[0], SCOPE_MAPS[language][tagPath][0]);
      const style = resolveTokenStyle(solarizedDark, scopes);
      assert.equal(hex(style), expectedColor, `${language} ${tagPath} color`);
      assert.equal(style.fontStyle, expectedStyle, `${language} ${tagPath} fontStyle`);
    }
  }
});

test("viewer file extensions choose their language scope map", () => {
  assert.equal(languageIdForPath("src/model.jl"), "julia");
  assert.equal(languageIdForPath("Project.toml"), "toml");
  assert.equal(languageIdForPath("README.md"), "markdown");
  assert.equal(languageIdForPath("script.py"), "python");
  assert.equal(languageIdForPath("query.sql"), "sql");
  assert.equal(languageIdForPath("app.mjs"), "javascript");
  assert.equal(languageIdForPath("package.json"), "json");
  assert.equal(languageIdForPath("style.css"), "css");
  assert.equal(languageIdForPath("index.html"), "html");
  assert.equal(languageIdForPath("Makefile"), null);
});

test("themeVariables keeps UI variables and derives variable color from real scopes", () => {
  const variables = themeVariables(solarizedDark);
  assert.equal(variables["--cm-color-variable"], "#268bd2");
  assert.equal(variables["--cm-color-keyword"], "#859900");
  assert.equal(variables["--cm-color-literal"], "#d33682");
  assert.ok(variables["--cm-color-line-numbers"]);
  assert.ok(variables["--cm-selection-background"]);
  assert.ok(variables["--cm-color-matchingBracket"]);
  assert.ok(variables["--cm-color-matchingBracket-bg"]);

  assert.equal(colorFor(darkVs, ["source.css", "entity.other.attribute-name.class.css"]), "#d7ba7d");
});
