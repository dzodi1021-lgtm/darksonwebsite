// Unit tests for the independent compiler pipeline modules: dialect checks,
// semantic analysis, build-time verifier, optimizer, config and container v2.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { lex } from "../src/lexer.mjs";
import { parse } from "../src/parser.mjs";
import { compile } from "../src/compiler.mjs";
import { analyze } from "../src/semantics.mjs";
import { checkDialect, collectFeatures } from "../src/dialects.mjs";
import { verifyTree } from "../src/verify.mjs";
import { optimizeTree } from "../src/optimize.mjs";
import { resolveConfig, PRESETS, DIALECTS, CFF_MODES, SUPEROP_LIMIT } from "../src/config.mjs";
import { obfuscate } from "../src/index.mjs";
import { parseCliArgs } from "../src/cli.mjs";
import { OP } from "../src/ops.mjs";
import { fuseProto, SUPER_KINDS } from "../src/encode.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const LUAU = process.env.LUAU_EXE || path.join(HERE, "..", "luau.exe");
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), "astra-unit-"));

let pass = 0;
let fail = 0;
const failed = [];
function check(name, cond, detail = "") {
  if (cond) pass++;
  else { fail++; failed.push(`${name}${detail ? ": " + detail : ""}`); }
}
function throws(fn) {
  try { fn(); return null; } catch (e) { return e; }
}
function runLuau(code, timeout = 5000) {
  const file = path.join(TMP, "case.lua");
  fs.writeFileSync(file, code, "utf8");
  const r = spawnSync(LUAU, [file], { encoding: "utf8", timeout });
  return { out: (r.stdout || "").trimEnd(), err: (r.stderr || "").trim(), status: r.status, timedOut: !!r.error };
}
function wrapCli(src) {
  return `local __f = function(...)\n${src}\nend\nlocal __r = table.pack(__f(...))\nprint("__RET__", table.unpack(__r, 1, __r.n))\n`;
}
function sameOnLuau(src) {
  const a = runLuau(wrapCli(src));
  const b = runLuau(wrapCli(obfuscate(src, { seed: 7, cff: "encoded", stringSplit: true }).code));
  return a.out === b.out && a.err === b.err && a.err === "";
}

/* ── lexer / parser / dialects ────────────────────────────────────────────── */
{
  const toks = lex("local x = 1 + 2\nreturn x");
  check("lexer token count", toks.length >= 8 && toks[0].t === "kw" && toks[0].v === "local");
  check("lexer lines", toks[0].line === 1 && toks[toks.length - 1].line === 2);
  check("features: interp", collectFeatures(parse("return `a{1}`")).some((f) => f.feature === "interp-string"));
  check("features: goto/label", collectFeatures(parse("goto x ::x::")).map((f) => f.feature).sort().join(",") === "goto,label");
  check("auto dialect luau", checkDialect(parse("local x: number = 1 return x"), "auto").dialect === "luau");
  check("auto dialect lua54", checkDialect(parse("goto x ::x::"), "auto").dialect === "lua54");
  check("auto dialect lua51", checkDialect(parse("return 1"), "auto").dialect === "lua51");
  check("luau accepts types", !throws(() => checkDialect(parse("type T = number local x: T = 1 return x"), "luau")));
  check("lua54 rejects luau continue", !!throws(() => checkDialect(parse("continue"), "lua54")));
  check("lua51 rejects goto", !!throws(() => checkDialect(parse("goto x ::x::"), "lua51")));
  check("lua51 accepts core", !throws(() => checkDialect(parse("local function f(a) return a * 2 end return f(3)"), "lua51")));
  check("lua54 accepts attributes", !throws(() => checkDialect(parse("local x <const> = 1 return x"), "lua54")));
}

/* ── semantic analysis ────────────────────────────────────────────────────── */
{
  const ast = parse("local function f(a) local x = 1 return function(b) return a + x + b end end return f(1)");
  const sem = analyze(ast);
  check("sem functions count", sem.functions === 3, String(sem.functions));
  check("sem root locals", sem.rootLocals.some((l) => l.name === "f"));
  const inner = ast.body[0].func.body[1].exprs[0];
  check("sem inner upvals", inner._sem.upvals.map((u) => u.name).sort().join(",") === "a,x", JSON.stringify(inner._sem.upvals));
  check("sem root upvals", Array.isArray(sem.rootUpvals) && sem.rootUpvals.length === 0);
  check("sem break outside loop", !!throws(() => analyze(parse("break"))));
  check("sem continue outside loop", !!throws(() => analyze(parse("continue"))));
  check("sem vararg outside", !!throws(() => analyze(parse("local function g() local x = ... end"))));
  check("sem undefined goto", !!throws(() => analyze(parse("goto nowhere"))));
  check("sem duplicate label", !!throws(() => analyze(parse("::a:: ::a::"))));
  check("sem goto in loop ok", !throws(() => analyze(parse("for i = 1, 3 do if i == 2 then goto cont end ::cont:: end"))));
  const semLoop = analyze(parse("local s = 0 for i = 1, 3 do s = s + i end return s"));
  check("sem loop local", semLoop.rootLocals.some((l) => l.name === "s"));
}

/* ── verifier ─────────────────────────────────────────────────────────────── */
{
  const proto = compile(parse("local t = {1,2} local function f(a) return a + t[1] end return f(10)"));
  check("verify valid tree", !throws(() => verifyTree(proto)));
  const badOp = compile(parse("return 1"));
  badOp.code[0][0] = 999;
  check("verify rejects opcode", !!throws(() => verifyTree(badOp)));
  const badReg = compile(parse("local x = 1 return x"));
  const mv = badReg.code.find((ins) => ins[0] === OP.LOADK);
  mv[1] = 250;
  check("verify rejects register", !!throws(() => verifyTree(badReg)));
  const badK = compile(parse("return 1"));
  badK.code[0][2] = 10;
  check("verify rejects constant", !!throws(() => verifyTree(badK)));
  const badJump = compile(parse("if true then return 1 end return 2"));
  badJump.code.find((ins) => ins[0] === OP.JMPF)[1] = 9999;
  check("verify rejects jump", !!throws(() => verifyTree(badJump)));
  const badUp = compile(parse("local x = 1 local function f() return x end return f"));
  badUp.protos[0].upvals[0][1] = 99;
  check("verify rejects upvalue", !!throws(() => verifyTree(badUp)));
}

/* ── optimizer ────────────────────────────────────────────────────────────── */
{
  const proto = compile(parse("local a = 1 + 2 + 3 local b = not true local c = (4 * 5) - 2 return a, b, c"));
  const before = proto.code.length;
  const res = optimizeTree(proto);
  verifyTree(proto);
  check("opt folds instructions", res.instructionsAfter < res.instructionsBefore && res.instructionsAfter < before,
    `${res.instructionsBefore} -> ${res.instructionsAfter}`);
  check("opt preserves output", (() => {
    const src = "local a = 1 + 2 + 3 local b = not true local c = (4 * 5) - 2 return a, b, c";
    const a = runLuau(wrapCli(src));
    const b = runLuau(wrapCli(obfuscate(src, { seed: 3 }).code));
    return a.out === b.out && a.err === "";
  })());
  const jumpSrc = "local x = 0 if 1 == 1 then x = 1 else x = 2 end return x";
  check("opt folds constant branch", sameOnLuau(jumpSrc));
  // An upvalue mutated in a closure must never be folded away.
  const closureSrc = `local n = 0 local function inc() n = n + 1 end inc() inc() return n`;
  check("opt keeps captured mutation", sameOnLuau(closureSrc));
  const deadSrc = `local x = 1 if false then x = 2 end return x`;
  check("opt removes unreachable", sameOnLuau(deadSrc));
  const inlineSrc = `local function add(a, b) return a + b end local x = add(2, 3) local y = add(x, 4) return x + y`;
  const ip = compile(parse(inlineSrc));
  verifyTree(ip);
  const ist = optimizeTree(ip);
  verifyTree(ip);
  check("opt inlines leaf calls", ist.inlinedCalls >= 2, JSON.stringify(ist));
  check("opt inlined output", sameOnLuau(inlineSrc));
  const dceSrc = `local unused = 1 + 2 local dead = "x" local x = 7 if x > 3 then local y = x * 2 return y end return 0`;
  const dp = compile(parse(dceSrc));
  verifyTree(dp);
  const dst = optimizeTree(dp);
  verifyTree(dp);
  check("opt DCE pure writes", dst.deadRemoved >= 3 && dst.folded >= 2, JSON.stringify(dst));
  check("opt DCE output", sameOnLuau(dceSrc));
  const interSrc = `local a = 10 if a > 3 then return a * 2 else return 0 end`;
  const ap = compile(parse(interSrc));
  verifyTree(ap);
  const ast = optimizeTree(ap);
  verifyTree(ap);
  check("opt inter-block folding", ast.folded >= 2 && ast.instructionsAfter <= 3, JSON.stringify(ast));
  check("opt inter-block output", sameOnLuau(interSrc));
  const capSrc = `local x = 1 local function get() return x end x = 2 return get()`;
  const cp = compile(parse(capSrc));
  const cst = optimizeTree(cp);
  verifyTree(cp);
  check("opt skips captured closure", cst.inlinedCalls === 0, JSON.stringify(cst));
  check("opt captured output", sameOnLuau(capSrc));
  const vaSrc = `local function f(...) return ... end return f(1, 2, 3)`;
  const vp = compile(parse(vaSrc));
  const vst = optimizeTree(vp);
  verifyTree(vp);
  check("opt skips vararg closure", vst.inlinedCalls === 0, JSON.stringify(vst));
  check("opt vararg output", sameOnLuau(vaSrc));
}

/* ── config ───────────────────────────────────────────────────────────────── */
{
  check("config defaults", resolveConfig({}).preset === "balanced");
  check("config presets keys", Object.keys(PRESETS).join(",") === "fast,balanced,max");
  check("config dialects list", DIALECTS.includes("luau") && DIALECTS.includes("lua51") && DIALECTS.includes("lua54"));
  check("config cff modes", CFF_MODES.includes("mixed") && CFF_MODES.includes("encoded"));
  check("config rejects unknown key", !!throws(() => resolveConfig({ bogus: 1 })));
  check("config rejects unknown preset", !!throws(() => resolveConfig({ preset: "ultra" })));
  check("config rejects bad dialect", !!throws(() => resolveConfig({ dialect: "lua52" })));
  check("config rejects bad cff", !!throws(() => resolveConfig({ cff: "aes" })));
  check("config rejects decoys without cff", !!throws(() => resolveConfig({ cff: "none", decoys: 2 })));
  check("config rejects bad guard", !!throws(() => resolveConfig({ guardPeriod: 10 })));
  check("config rejects bad seed", !!throws(() => resolveConfig({ seed: NaN })));
  check("config fast decoys", resolveConfig({ preset: "fast" }).decoys === 0);
  check("config max strings", resolveConfig({ preset: "max" }).stringSplit === true);
  check("config max mixed", resolveConfig({ preset: "max" }).cff === "mixed");
  check("config auto decoys", resolveConfig({}).decoys === -1);
  check("config resolves override", resolveConfig({ preset: "fast", cff: "encoded", decoys: 2 }).decoys === 2);
  const def = resolveConfig({});
  check("config parity defaults", def.superops === true && def.superopCount === null &&
    def.opaqueBranches === true && def.maskConstants === true);
  check("config fast parity", resolveConfig({ preset: "fast" }).superopCount === 2 &&
    resolveConfig({ preset: "fast" }).opaqueBranches === false &&
    resolveConfig({ preset: "fast" }).maskConstants === false);
  check("config max parity", resolveConfig({ preset: "max" }).superopCount === SUPEROP_LIMIT);
  check("config rejects superopCount low", !!throws(() => resolveConfig({ superopCount: -1 })));
  check("config rejects superopCount high", !!throws(() => resolveConfig({ superopCount: SUPEROP_LIMIT + 1 })));
  check("config rejects superopCount float", !!throws(() => resolveConfig({ superopCount: 1.5 })));
  check("config rejects superops conflict", !!throws(() => resolveConfig({ superops: false, superopCount: 2 })));
  const zero = resolveConfig({ superopCount: 0 });
  check("config superopCount 0 disables", zero.superops === false && zero.superopCount === 0);
  check("config parity idempotent", JSON.stringify(resolveConfig(def)) === JSON.stringify(def));
  check("config rejects bad bool", !!throws(() => resolveConfig({ opaqueBranches: "yes" })));
  const parsed = parseCliArgs(["--superop-count", "3", "--no-opaque-branches", "--no-mask-constants", "in.lua"]);
  check("cli parity flags", parsed.opts.superopCount === 3 && parsed.opts.opaqueBranches === false &&
    parsed.opts.maskConstants === false && parsed.input === "in.lua");
  const parsedOff = parseCliArgs(["--no-superops", "in.lua"]);
  check("cli no-superops", resolveConfig(parsedOff.opts).superops === false);
}

/* ── container v2 and profiles ────────────────────────────────────────────── */
{
  const src = `local s = "this is a long constant string used to test encrypted chunk splitting" local t = {1,2,3} local sum = 0 for i = 1, #t do sum += t[i] end return sum, #s, s:sub(1, 4)`;
  for (const preset of ["fast", "balanced", "max"]) {
    const { code, stats } = obfuscate(src, { preset, seed: 21 });
    check(`profile ${preset} v2`, stats.containerVersion === 2 && /^[0-9a-f]{32}$/.test(stats.buildId));
    check(`profile ${preset} runs`, runLuau(wrapCli(code)).out === runLuau(wrapCli(src)).out);
  }
  for (const cff of ["none", "map", "encoded", "mixed"]) {
    const { code, stats } = obfuscate(src, { cff, seed: 31, decoys: cff === "none" ? 0 : 1, stringSplit: cff !== "none" });
    check(`cff ${cff} stats`, stats.cff === cff && stats.containerVersion === 2);
    check(`cff ${cff} runs`, runLuau(wrapCli(code)).out === runLuau(wrapCli(src)).out);
  }
  const a = obfuscate(src, { preset: "max", seed: 5 });
  const b = obfuscate(src, { preset: "max", seed: 5 });
  const c = obfuscate(src, { preset: "max", seed: 6 });
  check("determinism same seed", a.code === b.code && a.stats.buildId === b.stats.buildId);
  check("diversity diff seed", a.code !== c.code && a.stats.buildId !== c.stats.buildId);
  check("stats pipeline fields", a.stats.instructionsBefore >= a.stats.instructionsAfter && a.stats.functions >= 1 &&
    Number.isInteger(a.stats.verifiedProtos) && a.stats.preset === "max" && a.stats.dialect === "luau");
  const d = obfuscate("local x: number = 1 return `v={x}`", { seed: 1 });
  check("stats luau dominant", d.stats.dialect === "luau" && d.stats.features.includes("interp-string"));
  const guard = obfuscate(src, { cff: "map", seed: 2, guardPeriod: 60000 }).code;
  check("guardPeriod override runs", runLuau(wrapCli(guard)).err === "");
}

/* ── parity round: superops, opaque branches, masked constants ────────────── */
{
  const RICH = `
local up = { base = 5 }
local function mk(n)
  local t = {10, 20, n, [7] = n}
  local s = string.format("%d", n)
  local obj = { val = n }
  function obj:get(k) return self.val + k end
  function obj:base() return self.val end
  local g = math.floor(n)
  local q = up.base + g
  return #t, s, obj:get(3), obj:base(), q, t[7]
end
return mk(4)
`;
  const native = runLuau(wrapCli(RICH));
  check("parity rich baseline", native.err === "" && native.out.includes("__RET__"), native.err);
  const countIns = (p) => (p.code ? p.code.length : 0) + (p.protos || []).reduce((n, c) => n + countIns(c), 0);
  for (let k = 0; k < SUPER_KINDS.length; k++) {
    const p = compile(parse(RICH));
    const before = countIns(p);
    const fused = fuseProto(p, [k]);
    const after = countIns(p);
    check(`superop fuse ${SUPER_KINDS[k].name}`, fused > 0 && after === before - fused,
      `fused=${fused} ${before}->${after}`);
  }
  for (const cff of ["none", "map", "encoded", "mixed"]) {
    const o = obfuscate(RICH, {
      seed: 3, cff, decoys: cff === "none" ? 0 : 2, superopCount: SUPEROP_LIMIT,
    });
    const r = runLuau(wrapCli(o.code));
    check(`superop ${cff} stats`, o.stats.superops === SUPEROP_LIMIT &&
      o.stats.superopKinds.length === SUPEROP_LIMIT && o.stats.fused > 0,
      `${o.stats.superops}/${o.stats.fused}`);
    check(`superop ${cff} parity`, r.out === native.out && r.err === "", r.err || r.out.slice(0, 80));
  }
  const off = obfuscate(RICH, { seed: 3, superops: false });
  check("superops disabled", off.stats.superops === 0 && off.stats.fused === 0 &&
    off.stats.superopKinds.length === 0);
  const offRun = runLuau(wrapCli(off.code));
  check("superops disabled parity", offRun.out === native.out && offRun.err === "", offRun.err);

  const branchSrc = `local function f(x) if x > 2 then return "hi" else return "lo" end end return f(tonumber("3")), f(tonumber("1"))`;
  const branchNative = runLuau(wrapCli(branchSrc));
  const opqOn = obfuscate(branchSrc, { seed: 8, opaqueBranches: true });
  const opqOff = obfuscate(branchSrc, { seed: 8, opaqueBranches: false });
  check("opaque branches toggle", opqOn.stats.opaqueBranches === true &&
    opqOff.stats.opaqueBranches === false && opqOn.code !== opqOff.code);
  const onRun = runLuau(wrapCli(opqOn.code));
  const offBranchRun = runLuau(wrapCli(opqOff.code));
  check("opaque branches parity", onRun.out === branchNative.out && onRun.err === "" &&
    offBranchRun.out === branchNative.out && offBranchRun.err === "",
    `${onRun.err}|${offBranchRun.err}`);

  const maskSrc = `local function f(x) return x + 1000003, x * 3.141592653589793, x - 2.718281828459045, 4503599627370495, -7 end return f(tonumber("4"))`;
  const maskNative = runLuau(wrapCli(maskSrc));
  const maskOn = obfuscate(maskSrc, { seed: 9, maskConstants: true });
  const maskOff = obfuscate(maskSrc, { seed: 9, maskConstants: false });
  check("masked constants toggle", maskOn.stats.maskConstants === true &&
    maskOff.stats.maskConstants === false && maskOn.code !== maskOff.code);
  const maskOnRun = runLuau(wrapCli(maskOn.code));
  const maskOffRun = runLuau(wrapCli(maskOff.code));
  check("masked constants parity", maskOnRun.out === maskNative.out && maskOnRun.err === "" &&
    maskOffRun.out === maskNative.out && maskOffRun.err === "",
    `${maskOnRun.err}|${maskOffRun.err}`);

  const kindSets = new Set();
  let boundsOk = true;
  for (let s = 1; s <= 16; s++) {
    const o = obfuscate(RICH, { seed: s });
    kindSets.add(o.stats.superopKinds.join(","));
    if (o.stats.superops < 2 || o.stats.superops > SUPEROP_LIMIT || o.stats.fused <= 0) {
      boundsOk = false;
    }
  }
  check("superop per-seed diversity", kindSets.size >= 4, String(kindSets.size));
  check("superop per-seed bounds", boundsOk);
}

/* ── verifier: zero-result RETURN at the register top ─────────────────────── */
{
  const emptyReturnCases = [
    "function f() end return f ~= nil",
    "function f() return end return f ~= nil",
    "local function f() return end f() return 'ok'",
    "local x = 1 return",
    "return",
    "local function f() return 1, 2 end return f()",
  ];
  for (const s of emptyReturnCases) {
    check(`verify empty return ${s.slice(0, 24)}`, !throws(() => verifyTree(compile(parse(s)))));
    check(`obf empty return ${s.slice(0, 24)}`, sameOnLuau(s));
  }
  const ep = compile(parse("local function f() return end return f"));
  verifyTree(ep);
  check("empty child proto maxReg 0", ep.protos[0].maxReg === 0);
  const zeroRet = ep.protos[0].code.find((ins) => ins[0] === OP.RETURN);
  check("empty child emits RETURN 0,0", !!zeroRet && zeroRet[1] === 0 && zeroRet[2] === 0);
  for (const preset of ["fast", "balanced", "max"]) {
    const o = obfuscate("local function f() return end return f()", { preset, seed: 31 });
    const r = runLuau(wrapCli(o.code));
    check(`empty return preset ${preset}`, r.err === "" && r.out === "__RET__", r.err || r.out);
  }
}

check("all unit checks ran", pass + fail > 40, `${pass} passed, ${fail} failed`);
fs.rmSync(TMP, { recursive: true, force: true, maxRetries: 3 });
console.log(`\n  unit: ${pass} passed, ${fail} failed`);
if (fail) {
  for (const f of failed) console.error(`  FAIL ${f}`);
  process.exit(1);
}
