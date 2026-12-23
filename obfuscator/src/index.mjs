// Public entry: parse → dialect check → semantic analysis → compile →
// verify → optimize → verify → seal. No filesystem access.
import { parse } from "./parser.mjs";
import { compile } from "./compiler.mjs";
import { seal } from "./encode.mjs";
import { checkDialect } from "./dialects.mjs";
import { analyze } from "./semantics.mjs";
import { verifyTree } from "./verify.mjs";
import { optimizeTree } from "./optimize.mjs";
import { resolveConfig } from "./config.mjs";

export { parse } from "./parser.mjs";
export { compile } from "./compiler.mjs";
export { seal } from "./encode.mjs";
export { OPNAMES } from "./ops.mjs";
export { checkDialect, collectFeatures } from "./dialects.mjs";
export { analyze } from "./semantics.mjs";
export { verifyTree } from "./verify.mjs";
export { optimizeTree } from "./optimize.mjs";
export { resolveConfig, PRESETS, DIALECTS } from "./config.mjs";

/**
 * @param {string} source Lua/Luau source
 * @param {object} [opts] see config.mjs (preset, seed, source, dialect,
 *   optimize, cff, debugLines, stringSplit, verifier, decoys, guardPeriod,
 *   superops, superopCount, opaqueBranches, maskConstants)
 */
export function obfuscate(source, opts = {}) {
  const cfg = resolveConfig(opts);

  const ast = parse(source);
  const dialectInfo = checkDialect(ast, cfg.dialect);
  const sem = analyze(ast);
  const proto = compile(ast);
  verifyTree(proto);

  let optInfo = { instructionsBefore: 0, instructionsAfter: 0 };
  if (cfg.optimize) {
    optInfo = optimizeTree(proto);
    if (cfg.verifier === "strict") verifyTree(proto);
  }
  const verified = verifyTree(proto);

  const sealed = seal(proto, {
    seed: cfg.seed,
    source: cfg.source,
    cff: cfg.cff === "mixed" ? "mixed" : cfg.cff,
    decoys: cfg.decoys,
    debugLines: cfg.debugLines,
    stringSplit: cfg.stringSplit,
    guardPeriod: cfg.guardPeriod,
    superops: cfg.superops,
    superopCount: cfg.superopCount,
    opaqueBranches: cfg.opaqueBranches,
    maskConstants: cfg.maskConstants,
  });

  return {
    code: sealed.code,
    stats: {
      ...sealed.stats,
      preset: cfg.preset,
      dialect: dialectInfo.dialect,
      features: dialectInfo.features.map((f) => f.feature),
      functions: sem.functions,
      globals: sem.globals.length,
      instructionsBefore: optInfo.instructionsBefore,
      instructionsAfter: optInfo.instructionsAfter,
      verifiedProtos: verified.protos,
    },
  };
}

export default obfuscate;
