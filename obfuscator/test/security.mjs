// Hardening checks: tamper detection, debug-hook refusal, compile-time goto
// validation, seed determinism and a few static-hygiene assertions.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { LuaFactory } from "wasmoon";
import { obfuscate } from "../src/index.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const LUAU = process.env.LUAU_EXE || path.join(HERE, "..", "luau.exe");
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), "astra-sec-"));

let pass = 0;
let fail = 0;
function check(name, ok, detail = "") {
  if (ok) pass++;
  else {
    fail++;
    console.log(`FAIL ${name}${detail ? " — " + detail : ""}`);
  }
}

function runLuauCode(code, name) {
  const file = path.join(TMP, name);
  fs.writeFileSync(file, code, "utf8");
  const r = spawnSync(LUAU, [file], { encoding: "utf8", timeout: 10000 });
  return {
    out: (r.stdout || "").trim(),
    err: ((r.stderr || "") + (r.stdout || "")).trim(),
    status: r.status,
  };
}

function parseMeta(code) {
  const m = /^local [A-Za-z_][A-Za-z0-9_]* = ("(?:\\.|[^"\\])*");?[ \t]*$/m.exec(code);
  if (!m) return null;
  const raw = m[1];
  const bytes = [];
  for (let i = 1; i < raw.length - 1;) {
    const esc = /^\\(\d{3})/.exec(raw.slice(i));
    if (esc) {
      bytes.push(Number(esc[1]));
      i += 4;
    } else {
      bytes.push(raw.charCodeAt(i));
      i++;
    }
  }
  return { bytes, raw, match: m };
}

function withMetaBytes(code, meta, bytes) {
  const literal = '"' + bytes.map((b) => "\\" + String(b).padStart(3, "0")).join("") + '"';
  const line = meta.match[0].replace(meta.raw, literal);
  return code.slice(0, meta.match.index) + line + code.slice(meta.match.index + meta.match[0].length);
}

function readUvar(bytes, pos) {
  let v = 0;
  let mult = 1;
  for (let guard = 0; guard < 8; guard++) {
    const b = bytes[pos++];
    v += (b & 0x7f) * mult;
    if (b < 0x80) return [v, pos];
    mult *= 128;
  }
  return [v, pos];
}

const SAMPLE = `
local function fib(n)
  if n < 2 then return n end
  return fib(n - 1) + fib(n - 2)
end
local t = {}
for i = 1, 20 do t[i] = fib(i) end
print(table.concat(t, ","))
`;

/* ── 1. tamper detection ─────────────────────────────────────────────────── */

{
  const { code } = obfuscate(SAMPLE, { seed: 777 });
  // Flip one base64 character inside the first chunk literal.
  const m = code.match(/^"([^"]+)"/m);
  check("chunk-literal-present", !!m);
  if (m) {
    const lit = m[1];
    const pos = m.index + 3;
    const swap = lit[2] === "A" ? "B" : "A";
    const tampered = code.slice(0, pos) + swap + code.slice(pos + 1);
    const file = path.join(TMP, "tampered.lua");
    fs.writeFileSync(file, tampered, "utf8");
    const r = spawnSync(LUAU, [file], { encoding: "utf8", timeout: 10000 });
    const err = (r.stderr || "") + (r.stdout || "");
    check("tamper-rejected", r.status !== 0 && /integrity|corrupt|bad constant/.test(err), err.slice(0, 200));
  }
}

/* ── 2. debug hook refusal (Lua 5.4 / wasmoon) ───────────────────────────── */

{
  const { code } = obfuscate(SAMPLE, { seed: 778 });
  const factory = new LuaFactory();
  const lua = await factory.createEngine();
  const out = [];
  lua.global.set("print", (...a) => out.push(a.map(String).join("\t")));
  // Pass the obfuscated source via a global string then load it.
  lua.global.set("OBF_CODE", code);
  const res = await lua.doString(`
    local f = assert(load(OBF_CODE, "=obf"))
    debug.sethook(function() end, "c")
    local ok, err = pcall(f)
    debug.sethook()
    return tostring(ok) .. "|" .. tostring(err)
  `);
  check("debug-hook-rejected", String(res).startsWith("false|") && /hook/i.test(String(res)), String(res));
  lua.global.close();
}

/* ── 3. compile-time goto scope validation ───────────────────────────────── */

{
  let threw = "";
  try {
    obfuscate(`goto skip\nlocal x = 1\n::skip::\nreturn x\n`, { seed: 1 });
  } catch (err) {
    threw = err.message;
  }
  check("goto-into-local-rejected", /jumps into the scope of local 'x'/.test(threw), threw);

  let okOut = true;
  try {
    obfuscate(`local s = 0\nfor i = 1, 3 do\n  if i == 2 then goto cont end\n  s = s + i\n  ::cont::\nend\nreturn s\n`, { seed: 1 });
  } catch (err) {
    okOut = false;
    check("goto-valid-accepted", false, err.message);
  }
  if (okOut) check("goto-valid-accepted", true);
}

/* ── 4. seed determinism and per-build variability ───────────────────────── */

{
  const a = obfuscate(SAMPLE, { seed: 4242 }).code;
  const b = obfuscate(SAMPLE, { seed: 4242 }).code;
  const c = obfuscate(SAMPLE, { seed: 4243 }).code;
  check("seed-deterministic", a === b);
  check("seed-distinct", a !== c);
  const kinds = new Set();
  for (let s = 1; s <= 16; s++) {
    kinds.add(obfuscate(SAMPLE, { seed: s }).stats.superopKinds.join(","));
  }
  check("superop-seed-diversity", kinds.size >= 4, String(kinds.size));
}

/* ── 4b. container meta v2 and superop table tamper ──────────────────────── */

{
  const src = `local s = 0 for i = 1, 10 do s = s + i end return s`;
  const built = obfuscate(src, { seed: 31415, cff: "encoded", debugLines: true, superopCount: 4, source: "meta.lua" });
  const meta = parseMeta(built.code);
  check("meta literal parsed", !!meta && meta.bytes.length > 150);
  if (meta) {
    const b = meta.bytes;
    check("meta magic", b[0] === 0x41 && b[1] === 0x53 && b[2] === 0x54 && b[3] === 0x52);
    check("meta version", b[4] === 2);
    check("meta flags", (b[5] & 1) === 1 && (b[5] & 4) === 4);
    const idHex = b.slice(6, 22).map((x) => x.toString(16).padStart(2, "0")).join("");
    check("meta buildId", idHex === built.stats.buildId, `${idHex} vs ${built.stats.buildId}`);
    let pos = 22 + 64;
    let orderCount;
    [orderCount, pos] = readUvar(b, pos);
    for (let i = 0; i < orderCount; i++) [, pos] = readUvar(b, pos);
    pos += 66; // key shares
    [, pos] = readUvar(b, pos); // checksum
    [, pos] = readUvar(b, pos); // payload length
    for (let i = 0; i < built.stats.opcodes; i++) [, pos] = readUvar(b, pos);
    let nsup;
    [nsup, pos] = readUvar(b, pos);
    check("meta superop count", nsup === 4 && built.stats.superops === 4, `${nsup}`);
    const kindPos = pos;
    // Invalid kind id must fail closed at boot.
    const bad = meta.bytes.slice();
    bad[kindPos] = 7;
    const res = runLuauCode(withMetaBytes(built.code, meta, bad), "bad-superop.lua");
    check("meta superop tamper rejected", res.status !== 0 && /corrupt|bad|superop|integrity/i.test(res.err),
      res.err.slice(0, 160));
    // Plain superops run must succeed and match native.
    const okRes = runLuauCode(built.code + "\n", "meta-ok.lua");
    check("meta sealed build runs", okRes.status === 0 && okRes.err === "", okRes.err.slice(0, 160));
  }
}

/* ── 4c. anti-hook guard checks ──────────────────────────────────────────── */

{
  const { code } = obfuscate(`return 7`, { seed: 2718 });
  const factory = new LuaFactory();
  const lua = await factory.createEngine();
  lua.global.set("OBF_CODE", code);

  const mt = await lua.doString(`
    local sm = getmetatable("")
    local old = sm.__index
    sm.__index = {}
    local ok, err = pcall(function()
      local f = assert(load(OBF_CODE, "=obf"))
      return f()
    end)
    sm.__index = old
    return tostring(ok) .. "|" .. tostring(err)
  `);
  check("guard-metatable-hook-rejected", String(mt).startsWith("false|") && /environment hook/i.test(String(mt)), String(mt));

  // Periodic guard: hooks installed by the running program are caught at the
  // next guard tick (FORLOOP increments the counter). The optimizer cannot
  // fold the loop because its bound comes from tonumber().
  const pcallHook = obfuscate(`
pcall = tostring
local n = tonumber("60000")
local s = 0
for i = 1, n do s = s + i end
return s
`, { seed: 2718, guardPeriod: 50000 });
  const pc = runLuauCode(pcallHook.code, "pcall-hook.lua");
  check("guard-pcall-hook-rejected", pc.status !== 0 && /environment hook/i.test(pc.err), pc.err.slice(0, 160));

  const coHook = obfuscate(`
coroutine.resume = function(...) return true end
local n = tonumber("60000")
local s = 0
for i = 1, n do s = s + i end
return s
`, { seed: 2719, guardPeriod: 50000 });
  let coErr = "";
  try {
    await lua.doString(coHook.code);
  } catch (err) {
    coErr = String(err && err.message ? err.message : err);
  }
  check("guard-coroutine-hook-rejected", /coroutine hook/i.test(coErr), coErr.slice(0, 160));
  lua.global.close();
}

/* ── 5. static hygiene on the runtime portion ────────────────────────────── */

{
  const { code } = obfuscate(SAMPLE, { seed: 555 });
  // The header is the first N lines of chunks; the runtime follows.
  const lines = code.split("\n");
  const headerEnd = lines.findIndex((l) => l.trim() === "};" || l.trim() === "}");
  const runtime = lines.slice(Math.max(0, headerEnd)).join("\n");
  check("no-opcode-names", !/\b__MOVE\b|\b__LOADK\b|\b__FORLOOP\b|\b__CALLU\b/.test(code));
  // Only Lua metamethod keys (__index, __iter, ...) may keep the __ prefix.
  const leftover = [...new Set(runtime.match(/__[A-Za-z_][A-Za-z0-9_]*/g) || [])].filter(
    (n) => !/^__(index|iter|call|mode|newindex|tostring|len|eq|lt|le|concat|add|sub|mul|div|mod|pow|unm|name)$/.test(n),
  );
  check("no-runtime-prefix", leftover.length === 0, leftover.join(","));
  check("no-plain-messages", !/astra vm/i.test(code) && !/integrity check/i.test(code));
  check("no-comments", !/--/.test(runtime.replace(/-?\d+\s*-\s*\d+/g, "")));
}

/* ── 6. no global leaks at runtime (Lua 5.4 / wasmoon) ───────────────────── */

{
  const { code } = obfuscate(`local s = 0 for i = 1, 10 do s = s + i end return s`, { seed: 556 });
  const factory = new LuaFactory();
  const lua = await factory.createEngine();
  lua.global.set("OBF_CODE", code);
  const res = await lua.doString(`
    local before = {}
    for k in pairs(_G) do before[k] = true end
    local f = assert(load(OBF_CODE, "=obf"))
    local r = f()
    local leaked = {}
    for k in pairs(_G) do if not before[k] then leaked[#leaked + 1] = k end end
    return tostring(r) .. "|" .. table.concat(leaked, ",")
  `);
  check("no-global-leak", String(res) === "55|", String(res));
  lua.global.close();
}

/* ── 7. debug line mapping through errors and coroutines ─────────────────── */

{
  const src = `local function boom()
  local x = 1
  error("kaboom")
end
local ok, err = pcall(boom)
print(ok, err)
local co = coroutine.create(function()
  error("coboom")
end)
local okc, errc = coroutine.resume(co)
print(okc, errc)
local function idx()
  local t = nil
  return t.x
end
local oki, erri = pcall(idx)
print(oki, erri)
`;
  const { code } = obfuscate(src, { seed: 9001, source: "mapped.lua" });
  const factory = new LuaFactory();
  const lua = await factory.createEngine();
  const out = [];
  lua.global.set("print", (...a) => out.push(a.map(String).join("\t")));
  lua.global.set("OBF_CODE", code);
  await lua.doString(`local f = assert(load(OBF_CODE)); f()`);
  check("line-map-pcall", out[0] === "false\tmapped.lua:3: kaboom", out[0]);
  check("line-map-coroutine", out[1] === "false\tmapped.lua:8: coboom", out[1]);
  check("line-map-runtime-error", out[2] === "false\tmapped.lua:14: attempt to index a nil value (field '?')" ||
    (out[2] && out[2].startsWith("false\tmapped.lua:14:")), out[2]);
  lua.global.close();
}

/* ── 8. control-flow flattening stress across seeds ─────────────────────── */

{
  const src = `local acc = {}
for i = 1, 5 do
  local j = 0
  while j < i do
    j = j + 1
    if j == 2 then
      goto cont
    end
    acc[#acc + 1] = i * 10 + j
    ::cont::
  end
end
local x = 0
repeat
  x = x + 1
  if x == 3 then break end
until x > 10
local function f(n, ...)
  if n <= 0 then return 0 end
  local s = 0
  for k, v in ipairs({...}) do s = s + (k * v) end
  return n + s + f(n - 1)
end
return table.concat(acc, ","), x, f(4, 2, 3, 4)`;
  const harness = (body) => `local __r = table.pack((function(...)\n${body}\nend)())\nprint(table.concat(__r, "|"))`;
  const factory = new LuaFactory();
  const lua = await factory.createEngine();
  const out = [];
  lua.global.set("print", (...a) => out.push(a.map(String).join("\t")));
  async function runBody(code) {
    out.length = 0;
    await lua.doString(harness(code));
    return out.join("\n");
  }
  const expected = await runBody(src);
  let allSame = true;
  let detail = "";
  for (const seed of [11, 222, 3333, 44444, 555555]) {
    const { code } = obfuscate(src, { seed });
    const got = await runBody(code);
    if (got !== expected) {
      allSame = false;
      detail = `seed ${seed}: ${got}`;
      break;
    }
  }
  check("cff-semantics-preserved", allSame && expected.length > 0, detail);
  lua.global.close();
}

fs.rmSync(TMP, { recursive: true, force: true });
console.log(`\n  security: ${pass} passed, ${fail} failed\n`);
process.exitCode = fail ? 1 : 0;
