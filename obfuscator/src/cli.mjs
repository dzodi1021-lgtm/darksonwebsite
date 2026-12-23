#!/usr/bin/env node
// Usage: node src/cli.mjs <input.lua> [options]
import fs from "node:fs";
import path from "node:path";
import { obfuscate } from "./index.mjs";
import { CFF_MODES, DIALECTS, PRESETS, SUPEROP_LIMIT, VERIFIER_MODES } from "./config.mjs";

const USAGE = [
  "usage: node src/cli.mjs <input.lua> [-o output.lua] [options]",
  "  --seed N              deterministic build seed",
  "  --source NAME         source name embedded for error messages",
  "  --preset NAME         fast | balanced | max (default balanced)",
  "  --dialect NAME        auto | lua51 | lua54 | luau (default auto)",
  "  --cff MODE            none | map | encoded | mixed",
  "  --decoys N            decoy blocks per prototype (-1 randomized, 0 none)",
  "  --guard-period N      periodic integrity re-check interval (50000..2000000)",
  "  --verifier MODE       shallow | strict",
  "  --no-optimize         disable bytecode optimizer passes",
  "  --no-debug-lines      drop line-number mapping",
  "  --split-strings       split long string constants into encrypted chunks",
  `  --superop-count N     superopcode kinds to fuse (0..${SUPEROP_LIMIT}, default randomized 2..5)`,
  "  --no-superops         disable superopcode fusion",
  "  --no-opaque-branches  use plain collapsed branches instead of guarded opaque ones",
  "  --no-mask-constants   emit plain integer/double constant tags",
  "  --config FILE.json    JSON object of the same option names",
  "  -h, --help            this text",
].join("\n");

function parseIntArg(flag, raw) {
  const n = Number(raw);
  if (!Number.isFinite(n) || (flag !== "--guard-period" && flag !== "--decoys" && !Number.isInteger(n))) {
    throw new Error(`${flag} expects a number, got '${raw}'`);
  }
  return n;
}

export function parseCliArgs(argv) {
  const opts = {};
  let input = null;
  let output = null;
  let configFile = null;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "-h" || a === "--help") return { help: true };
    else if (a === "-o" || a === "--out") output = argv[++i];
    else if (a === "--seed") opts.seed = parseIntArg(a, argv[++i]);
    else if (a === "--source") opts.source = argv[++i];
    else if (a === "--preset") opts.preset = argv[++i];
    else if (a === "--dialect") opts.dialect = argv[++i];
    else if (a === "--cff") opts.cff = argv[++i];
    else if (a === "--decoys") opts.decoys = parseIntArg(a, argv[++i]);
    else if (a === "--guard-period") opts.guardPeriod = parseIntArg(a, argv[++i]);
    else if (a === "--verifier") opts.verifier = argv[++i];
    else if (a === "--no-optimize") opts.optimize = false;
    else if (a === "--optimize") opts.optimize = true;
    else if (a === "--no-debug-lines") opts.debugLines = false;
    else if (a === "--split-strings") opts.stringSplit = true;
    else if (a === "--superop-count") opts.superopCount = parseIntArg(a, argv[++i]);
    else if (a === "--no-superops") opts.superops = false;
    else if (a === "--superops") opts.superops = true;
    else if (a === "--no-opaque-branches") opts.opaqueBranches = false;
    else if (a === "--opaque-branches") opts.opaqueBranches = true;
    else if (a === "--no-mask-constants") opts.maskConstants = false;
    else if (a === "--mask-constants") opts.maskConstants = true;
    else if (a === "--config") configFile = argv[++i];
    else if (a.startsWith("-")) throw new Error(`unknown option '${a}'`);
    else if (!input) input = a;
    else throw new Error(`unexpected argument '${a}'`);
  }
  if (configFile) {
    const fileOpts = JSON.parse(fs.readFileSync(configFile, "utf8"));
    if (!fileOpts || typeof fileOpts !== "object" || Array.isArray(fileOpts)) {
      throw new Error("--config must contain a JSON object");
    }
    Object.assign(opts, { ...fileOpts, ...opts });
  }
  return { input, output, opts };
}

function main(argv) {
  const parsed = parseCliArgs(argv);
  if (parsed.help) {
    console.log(USAGE);
    return 0;
  }
  const { input, output } = parsed;
  if (!input) {
    console.log(USAGE);
    return 2;
  }
  const src = fs.readFileSync(input, "utf8");
  const t0 = Date.now();
  const opts = {
    source: path.basename(input),
    ...parsed.opts,
  };
  const { code, stats } = obfuscate(src, opts);
  const out = output || input.replace(/\.(lua|luau)$/i, "") + ".obf.lua";
  fs.mkdirSync(path.dirname(path.resolve(out)), { recursive: true });
  fs.writeFileSync(out, code, "utf8");
  console.log(
    `${path.relative(process.cwd(), path.resolve(out))}  ` +
    `${stats.payloadBytes} B payload → ${stats.blobChars} b64 → ${stats.codeChars} chars  ` +
    `[${stats.preset}/${stats.dialect}, cff=${stats.cff}, protos=${stats.protos}, ` +
    `superops=${stats.superops}${stats.fused ? "/" + stats.fused + " fused" : ""}, ` +
    `insns ${stats.instructionsBefore}→${stats.instructionsAfter}, ${Date.now() - t0} ms]`,
  );
  return 0;
}

export { USAGE, CFF_MODES, DIALECTS, PRESETS, SUPEROP_LIMIT, VERIFIER_MODES };

if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, "$1"))) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (err) {
    console.error(`obfuscate: ${err instanceof Error ? err.message : err}`);
    process.exitCode = 1;
  }
}
