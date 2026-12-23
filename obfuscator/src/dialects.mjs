// Target-language dialects.
//
// Each dialect lists the syntax extensions it permits on top of the Lua 5.1
// common core. Anything outside the requested dialect is rejected with a
// located error before compilation — never silently transformed.

export const DIALECT_FEATURES = {
  lua51: new Set([]),
  lua54: new Set(["goto", "label", "attribute"]),
  luau: new Set([
    "type-alias", "type-annotation", "type-assertion", "generics",
    "if-expr", "continue", "compound-assign", "interp-string",
  ]),
};

export const ALL_FEATURES = new Set([
  ...DIALECT_FEATURES.lua51,
  ...DIALECT_FEATURES.lua54,
  ...DIALECT_FEATURES.luau,
]);

/** Collect Luau-only AST node kinds that the parser does not annotate. */
function walk(node, out) {
  if (Array.isArray(node)) {
    for (const item of node) walk(item, out);
    return;
  }
  if (!node || typeof node !== "object") return;
  const line = typeof node.line === "number" ? node.line : 1;
  switch (node.k) {
    case "Continue": out.push({ feature: "continue", line }); break;
    case "Compound": out.push({ feature: "compound-assign", line }); break;
    case "IfExpr": out.push({ feature: "if-expr", line }); break;
    case "Interp": out.push({ feature: "interp-string", line }); break;
    default: break;
  }
  for (const key of Object.keys(node)) {
    if (key === "line" || key === "_features") continue;
    walk(node[key], out);
  }
}

export function collectFeatures(ast) {
  const out = Array.isArray(ast._features) ? ast._features.slice() : [];
  walk(ast, out);
  return out;
}

/**
 * Validate an AST against a dialect. "auto" accepts every supported feature
 * and reports the dominant dialect (luau if any Luau feature is present,
 * lua54 if any 5.2+ feature is present, lua51 otherwise).
 */
export function checkDialect(ast, dialect = "auto") {
  const features = collectFeatures(ast);
  if (dialect === "auto") {
    let dominant = "lua51";
    for (const f of features) {
      if (DIALECT_FEATURES.luau.has(f.feature)) { dominant = "luau"; break; }
      if (DIALECT_FEATURES.lua54.has(f.feature)) dominant = "lua54";
    }
    return { dialect: dominant, features };
  }
  const allowed = DIALECT_FEATURES[dialect];
  if (!allowed) throw new Error(`dialect: unknown dialect '${dialect}'`);
  for (const f of features) {
    if (!ALL_FEATURES.has(f.feature)) continue; // future feature unknown to checker
    if (!allowed.has(f.feature)) {
      throw new Error(`dialect ${dialect}: '${f.feature}' at line ${f.line} is not supported`);
    }
  }
  return { dialect, features };
}
