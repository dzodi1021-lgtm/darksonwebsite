// Build configuration, presets and validation.
//
// Only options that are actually consumed by the pipeline are listed here; an
// unknown key or an unsupported value is a hard error so a typo can never
// silently fall back to a weaker build.

export const DIALECTS = ["lua51", "lua54", "luau"];

export const DEFAULTS = {
  dialect: "auto",
  preset: "balanced",
  seed: undefined,
  source: "chunk",
  optimize: true,
  cff: "map",
  debugLines: true,
  stringSplit: false,
  verifier: "strict",
  decoys: -1, // -1 = randomized 1..3 per build
  guardPeriod: null, // null = randomized per build
  superops: true, // fuse adjacent pairs into per-build superopcodes
  superopCount: null, // null = randomized 2..5 kinds per build; 0 disables
  opaqueBranches: true, // CFF branches use guarded opaque op variants
  maskConstants: true, // emit integer/double constants as masked wire tags
};

export const SUPEROP_LIMIT = 5;

export const PRESETS = {
  fast: {
    optimize: true,
    cff: "none",
    debugLines: true,
    stringSplit: false,
    verifier: "shallow",
    decoys: 0,
    guardPeriod: 1500000,
    superops: true,
    superopCount: 2,
    opaqueBranches: false,
    maskConstants: false,
  },
  balanced: {
    optimize: true,
    cff: "map",
    debugLines: true,
    stringSplit: false,
    verifier: "strict",
    decoys: -1,
    guardPeriod: null,
    superops: true,
    superopCount: null,
    opaqueBranches: true,
    maskConstants: true,
  },
  max: {
    optimize: true,
    cff: "mixed",
    debugLines: true,
    stringSplit: true,
    verifier: "strict",
    decoys: 3,
    guardPeriod: null,
    superops: true,
    superopCount: SUPEROP_LIMIT,
    opaqueBranches: true,
    maskConstants: true,
  },
};

export const CFF_MODES = ["none", "map", "encoded", "mixed"];
export const VERIFIER_MODES = ["shallow", "strict"];

const KNOBS = [
  "optimize", "cff", "debugLines", "stringSplit", "verifier", "decoys",
  "guardPeriod", "superops", "superopCount", "opaqueBranches", "maskConstants",
];
const META_KEYS = ["seed", "source", "dialect", "preset"];

function reject(msg) {
  throw new Error(`config: ${msg}`);
}

/**
 * Resolve and validate user options. Returns a fresh object; `seed` stays
 * undefined when the caller did not supply one so seal() picks a random seed.
 * Passing an already-resolved config back in is idempotent.
 */
export function resolveConfig(opts = {}) {
  if (opts === null || typeof opts !== "object" || Array.isArray(opts)) {
    reject("options must be an object");
  }
  for (const key of Object.keys(opts)) {
    if (META_KEYS.includes(key)) continue;
    if (!KNOBS.includes(key)) reject(`unknown option '${key}'`);
  }

  const dialect = opts.dialect ?? DEFAULTS.dialect;
  if (dialect !== "auto" && !DIALECTS.includes(dialect)) {
    reject(`unknown dialect '${dialect}' (expected auto, ${DIALECTS.join(", ")})`);
  }

  const presetName = opts.preset ?? DEFAULTS.preset;
  const preset = PRESETS[presetName];
  if (!preset) {
    reject(`unknown preset '${presetName}' (expected ${Object.keys(PRESETS).join(", ")})`);
  }

  const explicitDecoys = opts.decoys !== undefined && opts.decoys !== null;
  const out = {
    dialect,
    preset: presetName,
    seed: opts.seed,
    source: opts.source ?? DEFAULTS.source,
  };
  for (const key of KNOBS) {
    out[key] = opts[key] !== undefined && opts[key] !== null
      ? opts[key]
      : preset[key];
  }

  if (!CFF_MODES.includes(out.cff)) {
    reject(`cff must be one of ${CFF_MODES.join(", ")}`);
  }
  if (!VERIFIER_MODES.includes(out.verifier)) {
    reject(`verifier must be one of ${VERIFIER_MODES.join(", ")}`);
  }
  for (const key of [
    "optimize", "debugLines", "stringSplit", "superops", "opaqueBranches",
    "maskConstants",
  ]) {
    if (typeof out[key] !== "boolean") reject(`${key} must be a boolean`);
  }
  if (out.superopCount === undefined) out.superopCount = null;
  if (out.superopCount !== null) {
    if (!Number.isInteger(out.superopCount) || out.superopCount < 0 ||
        out.superopCount > SUPEROP_LIMIT) {
      reject(`superopCount must be an integer in 0..${SUPEROP_LIMIT} or null`);
    }
  }
  if (!out.superops) {
    if (out.superopCount !== null && out.superopCount > 0) {
      reject("superops=false conflicts with positive superopCount");
    }
    out.superopCount = 0;
  } else if (out.superopCount === 0) {
    out.superops = false;
  }
  if (!Number.isInteger(out.decoys) || out.decoys < -1 || out.decoys > 16) {
    reject("decoys must be an integer in -1..16 (-1 = randomized 1..3)");
  }
  if (out.cff === "none") {
    if (explicitDecoys && out.decoys > 0) {
      reject("decoys require control-flow flattening");
    }
    if (out.decoys < 0) out.decoys = 0;
  }
  if (out.guardPeriod === undefined) out.guardPeriod = null;
  if (out.guardPeriod !== null) {
    if (!Number.isInteger(out.guardPeriod) || out.guardPeriod < 50000 || out.guardPeriod > 2000000) {
      reject("guardPeriod must be an integer in 50000..2000000 or null");
    }
  }
  if (out.seed !== undefined && !Number.isFinite(Number(out.seed))) {
    reject("seed must be a finite number");
  }
  if (typeof out.source !== "string" || out.source.length === 0) {
    reject("source must be a non-empty string");
  }
  return out;
}
