// Fuzz suite: generated Luau programs compared original vs obfuscated across
// profiles, and mutated container bytes that must fail closed (no hang, no
// wrong answer).
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { obfuscate } from "../src/index.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const LUAU = process.env.LUAU_EXE || path.join(HERE, "..", "luau.exe");
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), "astra-fuzz-"));

function runLuau(code, timeout = 5000) {
  const file = path.join(TMP, "case.lua");
  fs.writeFileSync(file, code, "utf8");
  const r = spawnSync(LUAU, [file], { encoding: "utf8", timeout });
  return {
    out: (r.stdout || "").trim(),
    err: (r.stderr || "").trim(),
    status: r.status,
    timedOut: !!r.error,
  };
}
function wrap(src) {
  return `local __f = function(...)\n${src}\nend\nlocal __r = table.pack(__f(...))\nprint("__RET__", table.unpack(__r, 1, __r.n))\n`;
}

let seed = 0x1234567;
function rnd() {
  seed = (Math.imul(seed, 1103515245) + 12345) >>> 0;
  return seed / 4294967296;
}
function ri(lo, hi) { return lo + Math.floor(rnd() * (hi - lo + 1)); }
function pick(arr) { return arr[ri(0, arr.length - 1)]; }

/** Build a random deterministic Luau program with predictable output. */
function genProgram() {
  const n = ri(4, 9);
  const lines = [];
  lines.push(`local acc = 0`);
  lines.push(`local tbl = {}`);
  lines.push(`local function add(a, b) return a + b end`);
  for (let i = 0; i < n; i++) {
    const kind = ri(0, 5);
    const a = ri(-20, 40), b = ri(1, 12);
    if (kind === 0) lines.push(`acc = acc + ${a} * ${b}`);
    else if (kind === 1) lines.push(`for i = 1, ${ri(2, 12)} do acc += i * ${b} end`);
    else if (kind === 2) {
      lines.push(`if acc % 2 == 0 then acc = acc + ${a} else acc = acc - ${b} end`);
    } else if (kind === 3) {
      lines.push(`tbl[#tbl + 1] = (${a} + ${b})`);
      lines.push(`acc = acc + tbl[#tbl]`);
    } else if (kind === 4) {
      lines.push(`do local t = {${a}, ${b}, ${ri(1, 9)}} for k = 1, #t do acc = acc + t[k] end end`);
    } else {
      lines.push(`local function f${i}(x) return x * 2 + ${a} end acc = acc + f${i}(${b})`);
    }
  }
  lines.push(`local str = "fuzz" .. tostring(acc) .. "-" .. tostring(#tbl)`);
  lines.push(`return acc, #tbl, str, add(acc % 7, ${ri(1, 5)})`);
  return lines.join("\n");
}

let pass = 0, fail = 0;
const failed = [];
function check(name, cond, detail = "") {
  if (cond) pass++;
  else { fail++; failed.push(`${name}${detail ? ": " + detail : ""}`); }
}

const profiles = ["fast", "balanced", "max"];
const cffs = ["none", "map", "encoded", "mixed"];

// 1. Differential fuzzing across generated programs and configurations.
const programs = 14;
for (let p = 0; p < programs; p++) {
  const src = genProgram();
  const want = runLuau(wrap(src));
  check(`fuzz program ${p} baseline clean`, want.err === "" && !want.timedOut && want.out.startsWith("__RET__"), want.err);
  for (let r = 0; r < 2; r++) {
    const preset = profiles[p % profiles.length];
    const opts = {
      preset,
      seed: 1000 + p * 17 + r,
      cff: r === 1 ? cffs[p % cffs.length] : undefined,
      stringSplit: r === 1 && p % 3 === 0,
    };
    if (opts.cff === "none") opts.decoys = 0;
    else if (opts.cff !== undefined) opts.decoys = ri(0, 3);
    const obf = obfuscate(src, opts);
    const got = runLuau(wrap(obf.code));
    if (!(got.err === "" && !got.timedOut && got.out === want.out)) {
      fs.writeFileSync(path.join(TMP, "fail-src.lua"), src, "utf8");
      fs.writeFileSync(path.join(TMP, "fail-obf.lua"), obf.code, "utf8");
    }
    check(`fuzz program ${p} run ${r} (${preset}/${obf.stats.cff})`, got.err === "" && !got.timedOut && got.out === want.out,
      `want=${want.out} got=${got.out} status=${got.status} timeout=${got.timedOut} err=${got.err.slice(0, 120)}`);
  }
}

// 1b. Parity options: every superopcode kind forced on, mixed CFF, opaque
// branches and masked constants together, across seeds and dispatch modes.
{
  const src = `
local up = { base = 5 }
local function mk(n)
  local t = {10, 20, n, [7] = n}
  local s = string.format("%d", n)
  local obj = { val = n }
  function obj:get(k) return self.val + k end
  function obj:base() return self.val end
  local g = math.floor(n)
  local q = up.base + g
  return #t, s, obj:get(3), obj:base(), q, t[7], n * 0.125 + 2.5
end
return mk(tonumber("4")), mk(tonumber("7"))
`;
  const want = runLuau(wrap(src));
  check("parity fuzz baseline", want.err === "" && want.out.startsWith("__RET__"), want.err);
  const cffs = ["none", "map", "encoded", "mixed"];
  for (let i = 0; i < 8; i++) {
    const cff = cffs[i % cffs.length];
    const obf = obfuscate(src, {
      seed: 3000 + i,
      cff,
      decoys: cff === "none" ? 0 : i % 3,
      superopCount: 5,
      opaqueBranches: true,
      maskConstants: true,
    });
    const got = runLuau(wrap(obf.code));
    check(`parity fuzz ${i} (${cff}, ${obf.stats.superopKinds.join("+")})`,
      got.err === "" && !got.timedOut && got.out === want.out &&
      obf.stats.fused > 0 && obf.stats.superops === 5,
      `want=${want.out} got=${got.out} err=${got.err.slice(0, 120)}`);
  }
}

// 2. Container fuzzing: mutate a character inside the encrypted literals of a
// sealed program. Every mutation must fail closed: no hang, no accepted answer.
{
  const marker = "FUZZ_SENTINEL_OK";
  const src = `local s = 0 for i = 1, 5 do s = s + i end print("${marker}", s)`;
  const sealed = obfuscate(src, { preset: "max", seed: 77 }).code;
  const baseline = runLuau(sealed);
  check("container baseline output", baseline.out === `${marker}\t15`, baseline.out + baseline.err);

  // Locate the meta literal (line 1, 3-digit decimal escapes per byte) and
  // the shuffled-chunk literal lines that follow the meta assignment.
  const metaMatch = /^local [A-Za-z_][A-Za-z0-9_]* = ("(?:\\.|[^"\\])*");?[ \t]*$/m.exec(sealed);
  check("container has meta literal", !!metaMatch, sealed.slice(0, 60));
  const chunkRanges = [];
  let off = 0;
  for (const line of sealed.split("\n")) {
    if (/^".*",$/.test(line)) chunkRanges.push([off + 1, off + line.length - 2]);
    off += line.length + 1;
  }
  check("container has chunk literals", chunkRanges.length >= 4 && !!metaMatch, String(chunkRanges.length));

  const metaStart = metaMatch.index + metaMatch[0].indexOf('"');
  const minByte = 22; // skip magic/version/flags/16-byte buildId
  const metaBytes = Math.floor((metaMatch[1].length - 2 + 1) / 4);
  let accepted = 0, tested = 0;
  function tryMutation(t, label, pos) {
    const ch = sealed[pos];
    const repl = ch === "0" ? "1" : "0";
    const mutated = sealed.slice(0, pos) + repl + sealed.slice(pos + 1);
    const r = runLuau(mutated, 4000);
    tested++;
    if (r.timedOut) {
      check(`container mutation ${t} no hang`, false, `${label} pos=${pos}`);
    } else if (r.out.includes(marker) && r.status === 0 && r.err === "") {
      accepted++;
      check(`container mutation ${t} rejected`, false, `${label} pos=${pos} out=${r.out.slice(0, 80)}`);
    } else {
      check(`container mutation ${t} rejected`, true);
    }
  }
  for (let t = 0; t < 24; t++) {
    const [s, e] = chunkRanges[ri(0, chunkRanges.length - 1)];
    tryMutation(t, "chunk", ri(s, e - 1));
  }
  // Alphabet (64 B) + key shares (99 B) = bytes 22..184 after magic/version/
  // flags/buildId; mutating these must break decoding or authentication.
  for (let t = 0; t < 8; t++) {
    const k = ri(minByte, minByte + 64 + 99 - 1);
    // \ddd escape: backslash at +1, three digits at +2..+4 per byte.
    tryMutation(24 + t, "meta", metaStart + 1 + 4 * k + 3);
  }
  check("container fuzz exercised", tested === 32 && accepted === 0, `tested=${tested} accepted=${accepted}`);
}

fs.rmSync(TMP, { recursive: true, force: true, maxRetries: 3 });
console.log(`\n  fuzz: ${pass} passed, ${fail} failed`);
if (fail) {
  for (const f of failed) console.error(`  FAIL ${f}`);
  process.exit(1);
}
