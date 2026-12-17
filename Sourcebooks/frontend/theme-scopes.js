// CodeMirror tags describe syntax with a language-neutral vocabulary, while
// VS Code themes match TextMate scopes. Each language map turns one CodeMirror
// tag path into the scope stack that its VS Code grammar would produce for the
// same token.

function scoped(root, entries) {
  /** @type {Record<string, string[]>} */
  const result = {};
  for (const [tag, scopes] of Object.entries(entries)) {
    result[tag] = [root, ...scopes];
  }
  return result;
}

const julia = scoped("source.julia", {
  comment: ["comment.line.number-sign.julia"],
  lineComment: ["comment.line.number-sign.julia"],
  blockComment: ["comment.block.number-sign-equals.julia"],
  docComment: ["comment.block.number-sign-equals.julia"],
  invalid: ["invalid.illegal.julia"],

  keyword: ["keyword.other.julia"],
  definitionKeyword: ["keyword.other.julia"],
  controlKeyword: ["keyword.control.julia"],
  moduleKeyword: ["keyword.control.import.julia"],
  operatorKeyword: ["keyword.operator.julia"],
  "constant(definitionKeyword)": ["keyword.storage.modifier.julia"],
  modifier: ["keyword.storage.modifier.julia"],

  operator: ["keyword.operator.julia"],
  controlOperator: ["keyword.operator.julia"],
  definitionOperator: ["keyword.operator.assignment.julia"],
  arithmeticOperator: ["keyword.operator.arithmetic.julia"],
  logicOperator: ["keyword.operator.boolean.julia"],
  compareOperator: ["keyword.operator.relation.julia"],
  bitwiseOperator: ["keyword.operator.bitwise.julia"],
  updateOperator: ["keyword.operator.update.julia"],
  typeOperator: ["keyword.operator.isa.julia"],
  derefOperator: ["keyword.operator.julia"],

  bracket: ["meta.bracket.julia"],
  paren: ["meta.bracket.julia"],
  brace: ["meta.bracket.julia"],
  squareBracket: ["meta.bracket.julia"],
  angleBracket: ["meta.bracket.julia"],
  punctuation: ["punctuation.separator.comma.julia"],
  separator: ["punctuation.separator.comma.julia"],
  meta: ["meta.julia"],

  variableName: ["variable.other.julia"],
  "definition(variableName)": ["variable.other.julia"],
  propertyName: ["variable.other.member.julia"],
  "definition(propertyName)": ["variable.other.member.julia"],
  "function(variableName)": ["support.function.julia"],
  "function(definition(variableName))": ["entity.name.function.julia"],
  macroName: ["support.function.macro.julia"],
  "special(macroName)": ["support.function.macro.julia"],
  "function(definition(macroName))": ["entity.name.function.macro.julia"],

  typeName: ["support.type.julia"],
  "definition(typeName)": ["entity.name.type.julia"],
  className: ["entity.name.type.julia"],
  "definition(className)": ["entity.name.type.julia"],
  namespace: ["entity.name.namespace.julia"],
  "standard(constant(variableName))": ["support.constant.julia"],

  string: ["string.quoted.double.julia"],
  docString: ["string.docstring.julia"],
  character: ["string.quoted.single.julia"],
  regexp: ["string.regexp.julia"],
  "special(string)": ["string.interpolated.backtick.julia"],
  "special(bracket)": ["variable.interpolation.julia"],
  escape: ["constant.character.escape.julia"],

  number: ["constant.numeric.julia"],
  integer: ["constant.numeric.julia"],
  float: ["constant.numeric.julia"],
  bool: ["constant.language.julia"],
  null: ["constant.language.julia"],
  atom: ["constant.other.symbol.julia"],
  self: ["variable.language.julia"],
});

const toml = scoped("source.toml", {
  comment: ["comment.line.number-sign.toml"],
  lineComment: ["comment.line.number-sign.toml"],
  invalid: ["invalid.illegal.toml"],
  propertyName: ["support.type.property-name.toml"],
  string: ["string.quoted.double.toml"],
  number: ["constant.numeric.toml"],
  integer: ["constant.numeric.toml"],
  float: ["constant.numeric.toml"],
  atom: ["constant.language.toml"],
  bool: ["constant.language.toml"],
  bracket: ["punctuation.bracket.toml"],
  squareBracket: ["punctuation.bracket.toml"],
  punctuation: ["punctuation.separator.toml"],
  separator: ["punctuation.separator.toml"],
});

const markdown = scoped("text.html.markdown", {
  processingInstruction: ["punctuation.definition.markdown"],
  content: [],
  meta: ["meta.markdown"],
  heading: ["markup.heading.markdown"],
  heading1: ["markup.heading.markdown"],
  heading2: ["markup.heading.markdown"],
  heading3: ["markup.heading.markdown"],
  heading4: ["markup.heading.markdown"],
  heading5: ["markup.heading.markdown"],
  heading6: ["markup.heading.markdown"],
  contentSeparator: ["meta.separator.markdown"],
  quote: ["markup.quote.markdown"],
  list: ["markup.list.unnumbered.markdown"],
  link: ["markup.underline.link.markdown"],
  url: ["markup.underline.link.markdown"],
  monospace: ["markup.inline.raw.string.markdown"],
  labelName: ["markup.fenced_code.block.language.markdown"],
  strong: ["markup.bold.markdown"],
  emphasis: ["markup.italic.markdown"],
  strikethrough: ["markup.strikethrough.markdown"],
  inserted: ["markup.inserted.markdown"],
  deleted: ["markup.deleted.markdown"],
  changed: ["markup.changed.markdown"],
  string: ["string.quoted.markdown"],
  character: ["constant.character.entity.markdown"],
  escape: ["constant.character.escape.markdown"],
  invalid: ["invalid.illegal.markdown"],
});

const python = scoped("source.python", {
  comment: ["comment.line.number-sign.python"],
  lineComment: ["comment.line.number-sign.python"],
  blockComment: ["comment.block.number-sign.python"],
  invalid: ["invalid.illegal.python"],

  keyword: ["keyword.other.python"],
  definitionKeyword: ["storage.type.python"],
  moduleKeyword: ["keyword.control.import.python"],
  controlKeyword: ["keyword.control.python"],
  operatorKeyword: ["keyword.operator.logical.python"],

  operator: ["keyword.operator.python"],
  controlOperator: ["keyword.operator.python"],
  definitionOperator: ["keyword.operator.assignment.python"],
  arithmeticOperator: ["keyword.operator.arithmetic.python"],
  logicOperator: ["keyword.operator.logical.python"],
  compareOperator: ["keyword.operator.relation.python"],
  bitwiseOperator: ["keyword.operator.bitwise.python"],
  updateOperator: ["keyword.operator.update.python"],

  variableName: ["variable.other.python"],
  "definition(variableName)": ["variable.other.python"],
  propertyName: ["variable.other.attribute.python"],
  "definition(propertyName)": ["variable.other.attribute.python"],
  self: ["variable.language.python"],
  "function(variableName)": ["support.function.python"],
  "function(definition(variableName))": ["entity.name.function.python"],
  "function(propertyName)": ["entity.name.function.python"],
  meta: ["meta.function.decorator.python"],

  typeName: ["support.type.python"],
  className: ["entity.name.class.python"],
  "definition(className)": ["entity.name.class.python"],
  namespace: ["entity.name.namespace.python"],

  string: ["string.quoted.double.python"],
  docString: ["string.quoted.docstring.python"],
  "special(string)": ["string.interpolated.python"],
  regexp: ["string.regexp.python"],
  escape: ["constant.character.escape.python"],

  number: ["constant.numeric.python"],
  integer: ["constant.numeric.python"],
  float: ["constant.numeric.python"],
  bool: ["constant.language.python"],
  null: ["constant.language.python"],
  atom: ["constant.language.python"],

  bracket: ["punctuation.paren.python"],
  paren: ["punctuation.paren.python"],
  brace: ["punctuation.brace.python"],
  squareBracket: ["punctuation.bracket.python"],
  punctuation: ["punctuation.separator.python"],
  separator: ["punctuation.separator.python"],
});

const sql = scoped("source.sql", {
  comment: ["comment.line.double-dash.sql"],
  lineComment: ["comment.line.double-dash.sql"],
  blockComment: ["comment.block.sql"],
  invalid: ["invalid.illegal.sql"],

  keyword: ["keyword.other.sql"],
  controlKeyword: ["keyword.control.sql"],
  operatorKeyword: ["keyword.operator.sql"],
  definitionKeyword: ["keyword.other.sql"],

  operator: ["keyword.operator.sql"],
  arithmeticOperator: ["keyword.operator.arithmetic.sql"],
  logicOperator: ["keyword.operator.logical.sql"],
  compareOperator: ["keyword.operator.comparison.sql"],
  definitionOperator: ["keyword.operator.assignment.sql"],

  name: ["variable.other.sql"],
  variableName: ["variable.other.sql"],
  "definition(variableName)": ["variable.other.sql"],
  propertyName: ["variable.other.property.sql"],

  typeName: ["storage.type.sql"],
  "definition(typeName)": ["entity.name.type.sql"],
  className: ["entity.name.class.sql"],

  string: ["string.quoted.single.sql"],
  escape: ["constant.character.escape.sql"],
  regexp: ["string.regexp.sql"],

  number: ["constant.numeric.sql"],
  integer: ["constant.numeric.sql"],
  float: ["constant.numeric.sql"],
  bool: ["constant.language.sql"],
  null: ["constant.language.sql"],
  atom: ["constant.language.sql"],

  bracket: ["punctuation.paren.sql"],
  paren: ["punctuation.paren.sql"],
  squareBracket: ["punctuation.bracket.sql"],
  punctuation: ["punctuation.separator.sql"],
  separator: ["punctuation.separator.sql"],
});

const javascript = scoped("source.js", {
  comment: ["comment.line.double-slash.js"],
  lineComment: ["comment.line.double-slash.js"],
  blockComment: ["comment.block.js"],
  docComment: ["comment.block.documentation.js"],
  invalid: ["invalid.illegal.js"],

  keyword: ["keyword.other.js"],
  definitionKeyword: ["storage.type.js"],
  moduleKeyword: ["keyword.control.import.js"],
  controlKeyword: ["keyword.control.js"],
  operatorKeyword: ["keyword.operator.js"],

  operator: ["keyword.operator.js"],
  controlOperator: ["keyword.operator.js"],
  definitionOperator: ["keyword.operator.assignment.js"],
  arithmeticOperator: ["keyword.operator.arithmetic.js"],
  logicOperator: ["keyword.operator.logical.js"],
  compareOperator: ["keyword.operator.relational.js"],
  bitwiseOperator: ["keyword.operator.bitwise.js"],
  updateOperator: ["keyword.operator.increment.js"],
  derefOperator: ["keyword.operator.dereference.js"],

  variableName: ["variable.other.js"],
  "definition(variableName)": ["variable.other.js"],
  propertyName: ["variable.other.property.js"],
  "definition(propertyName)": ["variable.other.property.js"],
  self: ["variable.language.this.js"],
  "function(variableName)": ["entity.name.function.js"],
  "function(definition(variableName))": ["entity.name.function.js"],
  "function(propertyName)": ["entity.name.function.js"],

  typeName: ["support.type.js"],
  className: ["entity.name.class.js"],
  "definition(className)": ["entity.name.class.js"],
  namespace: ["entity.name.namespace.js"],
  labelName: ["entity.name.label.js"],
  tagName: ["entity.name.tag.js"],
  attributeName: ["entity.other.attribute-name.js"],
  attributeValue: ["string.quoted.double.js"],

  string: ["string.quoted.double.js"],
  "special(string)": ["string.quoted.template.js"],
  regexp: ["string.regexp.js"],
  escape: ["constant.character.escape.js"],

  number: ["constant.numeric.decimal.js"],
  integer: ["constant.numeric.decimal.js"],
  float: ["constant.numeric.decimal.js"],
  bool: ["constant.language.boolean.js"],
  null: ["constant.language.null.js"],
  atom: ["constant.language.js"],

  bracket: ["punctuation.bracket.js"],
  paren: ["punctuation.paren.js"],
  brace: ["punctuation.brace.js"],
  squareBracket: ["punctuation.squarebracket.js"],
  angleBracket: ["punctuation.anglebracket.js"],
  "special(brace)": ["punctuation.section.embedded.js"],
  punctuation: ["punctuation.separator.js"],
  separator: ["punctuation.terminator.js"],
  meta: ["meta.js"],
});

const json = scoped("source.json", {
  propertyName: ["support.type.property-name.json"],
  string: ["string.quoted.double.json"],
  number: ["constant.numeric.json"],
  integer: ["constant.numeric.json"],
  float: ["constant.numeric.json"],
  bool: ["constant.language.boolean.json"],
  null: ["constant.language.null.json"],
  bracket: ["punctuation.bracket.json"],
  brace: ["punctuation.brace.json"],
  squareBracket: ["punctuation.bracket.json"],
  punctuation: ["punctuation.separator.json"],
  separator: ["punctuation.separator.json"],
  invalid: ["invalid.illegal.json"],
});

const css = scoped("source.css", {
  comment: ["comment.block.css"],
  blockComment: ["comment.block.css"],
  invalid: ["invalid.illegal.css"],

  keyword: ["keyword.other.css"],
  definitionKeyword: ["keyword.control.at-rule.css"],
  controlKeyword: ["keyword.control.at-rule.css"],
  unit: ["keyword.other.unit.css"],

  tagName: ["entity.name.tag.css"],
  className: ["entity.other.attribute-name.class.css"],
  labelName: ["entity.other.attribute-name.id.css"],
  attributeName: ["entity.other.attribute-name.css"],
  propertyName: ["support.type.property-name.css"],
  variableName: ["variable.other.css"],
  namespace: ["entity.name.namespace.css"],

  string: ["string.quoted.double.css"],
  escape: ["constant.character.escape.css"],
  color: ["constant.other.color.rgb-value.css"],
  atom: ["support.constant.property-value.css"],
  number: ["constant.numeric.css"],
  integer: ["constant.numeric.css"],
  float: ["constant.numeric.css"],

  operator: ["keyword.operator.css"],
  punctuation: ["punctuation.separator.css"],
  separator: ["punctuation.separator.css"],
  bracket: ["punctuation.bracket.css"],
  brace: ["punctuation.section.block.css"],
  paren: ["punctuation.section.function.css"],
  squareBracket: ["punctuation.section.attribute.css"],
});

const html = scoped("text.html.basic", {
  comment: ["comment.block.html"],
  blockComment: ["comment.block.html"],
  invalid: ["invalid.illegal.html"],

  documentMeta: ["meta.tag.metadata.doctype.html"],
  processingInstruction: ["punctuation.definition.html"],
  tagName: ["entity.name.tag.html"],
  attributeName: ["entity.other.attribute-name.html"],
  attributeValue: ["string.quoted.double.html"],
  definitionOperator: ["punctuation.separator.key-value.html"],
  angleBracket: ["punctuation.definition.tag.html"],
  character: ["constant.character.entity.html"],
  string: ["string.quoted.double.html"],
  content: [],

  // Tags produced by embedded CSS and JavaScript share the HTML style.
  keyword: ["source.css", "keyword.other.css"],
  definitionKeyword: ["source.js", "storage.type.js"],
  moduleKeyword: ["source.js", "keyword.control.import.js"],
  controlKeyword: ["source.js", "keyword.control.js"],
  operatorKeyword: ["source.js", "keyword.operator.js"],
  operator: ["source.js", "keyword.operator.js"],
  arithmeticOperator: ["source.js", "keyword.operator.arithmetic.js"],
  logicOperator: ["source.js", "keyword.operator.logical.js"],
  compareOperator: ["source.js", "keyword.operator.relational.js"],
  variableName: ["source.js", "variable.other.js"],
  "definition(variableName)": ["source.js", "variable.other.js"],
  propertyName: ["source.css", "support.type.property-name.css"],
  "definition(propertyName)": ["source.js", "variable.other.property.js"],
  "function(variableName)": ["source.js", "entity.name.function.js"],
  "function(definition(variableName))": ["source.js", "entity.name.function.js"],
  className: ["source.css", "entity.other.attribute-name.class.css"],
  labelName: ["source.css", "entity.other.attribute-name.id.css"],
  number: ["source.js", "constant.numeric.decimal.js"],
  integer: ["source.js", "constant.numeric.decimal.js"],
  float: ["source.js", "constant.numeric.decimal.js"],
  bool: ["source.js", "constant.language.boolean.js"],
  null: ["source.js", "constant.language.null.js"],
  atom: ["source.css", "support.constant.property-value.css"],
  color: ["source.css", "constant.other.color.rgb-value.css"],
  unit: ["source.css", "keyword.other.unit.css"],
  bracket: ["source.css", "punctuation.bracket.css"],
  brace: ["source.css", "punctuation.section.block.css"],
  paren: ["source.css", "punctuation.section.function.css"],
  "special(brace)": ["source.js", "punctuation.section.embedded.js"],
  punctuation: ["source.css", "punctuation.separator.css"],
  separator: ["source.css", "punctuation.separator.css"],
});

/** @type {Record<string, Record<string, string[]>>} */
export const SCOPE_MAPS = {
  julia,
  toml,
  markdown,
  python,
  sql,
  javascript,
  json,
  css,
  html,
};

/**
 * Return the VS Code TextMate scope stack for one CodeMirror tag in a
 * language. The result includes the language root scope as its first entry.
 *
 * @param {string | null | undefined} language
 * @param {string} tagPath
 * @returns {string[] | null}
 */
export function scopeStackForTag(language, tagPath) {
  const map = language ? SCOPE_MAPS[language] : null;
  const scopes = map?.[tagPath];
  return scopes ? scopes.slice() : null;
}

/**
 * Pick the viewer language ID and CodeMirror scope map for a file path.
 *
 * @param {string} path
 * @returns {string | null}
 */
export function languageIdForPath(path) {
  const extension = (path.split(".").pop() || "").toLowerCase();
  if (extension === "jl") return "julia";
  if (extension === "toml") return "toml";
  if (extension === "md" || extension === "markdown") return "markdown";
  if (extension === "py") return "python";
  if (extension === "sql") return "sql";
  if (
    extension === "js" ||
    extension === "mjs" ||
    extension === "cjs" ||
    extension === "ts"
  ) {
    return "javascript";
  }
  if (extension === "json") return "json";
  if (extension === "css") return "css";
  if (extension === "html" || extension === "htm") return "html";
  return null;
}
