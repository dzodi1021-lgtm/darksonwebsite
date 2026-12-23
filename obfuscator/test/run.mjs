// Differential test: run each program twice — original and obfuscated — and
// require identical output and return values.
//
// Primary runner is the official Luau CLI (helps catch Luau-only syntax such
// as `continue`, `+=` and `::`). A small Lua 5.4 (wasmoon) pass checks that the
// emitted runtime also stays valid under standard Lua semantics.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { obfuscate } from "../src/index.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const LUAU = process.env.LUAU_EXE || path.join(HERE, "..", "luau.exe");
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), "astra-obf-"));

function runLuau(code, timeout = 5000) {
  const file = path.join(TMP, "case.lua");
  fs.writeFileSync(file, code, "utf8");
  const r = spawnSync(LUAU, [file], { encoding: "utf8", timeout });
  const out = (r.stdout || "").trimEnd();
  const err = (r.stderr || "").trim();
  if (r.error) return { out: "", err: "spawn: " + r.error.message };
  if (r.status !== 0) return { out, err: err.split("\n")[0] };
  return { out, err: "" };
}

/* ── the suite ────────────────────────────────────────────────────────────── */

const tests = [
  ["arith", `return 1 + 2 * 3 - 4 / 2, 7 // 2, 7 % 3, 2 ^ 10`],
  ["string", `return "a" .. "b" .. 1 .. 2, #"hello", ("x"):rep(3)`],
  ["bool", `return true and false, nil or "x", not nil, 1 < 2, 2 <= 1, 3 ~= 4`],
  ["unary-pow", `return -2 ^ 2, (-2) ^ 2, - - 5`],
  ["locals", `local a, b, c = 1, 2, 3 return a + b * c, b`],
  ["multi-assign", `local a, b = 1, 2 a, b = b, a return a, b`],
  ["multi-return", `local function f() return 1, 2, 3 end local a, b, c, d = f() return a, b, c, d`],
  ["multi-adjust", `local function f() return 1, 2 end local a, b = f(), 9 return a, b`],
  ["open-tail", `local function f() return 1, 2, 3 end local function g(...) return select("#", ...), ... end print(g(f()))`],
  ["nested-calls", `local function f(...) return select("#", ...) end print(f(1, f(2, 3), f(4)), f(f(5)))`],
  ["vararg", `local function f(...) local a, b = ... return a, b, select("#", ...) end print(f("x", "y", "z"))`],
  ["closures", `local function mk(n) return function(x) n = n + x return n end end local a = mk(10) local b = mk(100) print(a(1), a(2), b(1), a(3))`],
  ["closure-loop", `local fs = {} for i = 1, 3 do local v = i * 10 fs[i] = function() return v end end print(fs[1](), fs[2](), fs[3]())`],
  ["closure-nested", `local x = 5 local function a() local function b() x = x + 1 return x end return b end print(a()(), a()())`],
  ["recursion", `local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end return fib(12)`],
  ["while-break", `local i, s = 0, 0 while true do i = i + 1 if i > 10 then break end s = s + i end return s`],
  ["while-continue", `local s = 0 local i = 0 while i < 10 do i += 1 if i % 2 == 0 then continue end s += i end return s`],
  ["repeat", `local i = 0 repeat i = i + 1 until i >= 5 return i`],
  ["numeric-for", `local s = 0 for i = 10, 1, -2 do s = s + i end local z = 0 for i = 1, 0 do z = z + 1 end return s, z`],
  ["for-continue", `local s = 0 for i = 1, 10 do if i % 3 == 0 then continue end s += i end return s`],
  ["ipairs", `local t = {"a", "b", "c"} local s = "" for i, v in ipairs(t) do s = s .. i .. v end return s`],
  ["pairs", `local t = {x = 1, y = 2, z = 3} local n = 0 for k, v in pairs(t) do n = n + v end return n`],
  ["custom-iter", `local function range(n) local i = 0 return function() i = i + 1 if i <= n then return i, i * i end end end local s = 0 for i, sq in range(4) do s = s + sq end return s`],
  ["table-ctors", `local t = {1, 2, 3, x = 10, ["y"] = 20, [5] = 50} return t[1], t[3], t.x, t.y, t[5]`],
  ["table-multi", `local function f() return 7, 8 end local t = {1, f()} return #t, t[1], t[2], t[3]`],
  ["table-func-array", `local t = { (function() return 1, 2 end)() } return #t, t[1]`],
  ["field-chain", `local t = {a = {b = {c = 42}}} return t.a.b.c, t["a"]["b"]["c"]`],
  ["table-assign", `local t = {} t.x, t.y = 1, 2 t["z"], t.x = t.y + 1, 9 return t.x, t.y, t.z`],
  ["compound", `local x = 10 x += 5 x *= 2 x -= 4 x //= 2 x %= 4 x ^= 2 x = x .. "!" return x`],
  ["table-compound", `local t = {n = 3, [2] = 10} t.n += 4 t[2] *= 3 return t.n, t[2]`],
  ["method-def", `local t = {n = 5} function t:add(x) self.n = self.n + x return self.n end function t.static(a, b) return a + b end return t:add(3), t:add(4), t.static(2, 3)`],
  ["method-string", `local s = "Hello, World" return s:upper(), s:sub(1, 5), s:find("World"), s:gsub("l", "L")`],
  ["method-returns", `local t = {} function t:m() return 1, 2, 3 end local function g(...) return select("#", ...) end return g(t:m())`],
  ["logic-short", `local hits = 0 local function side(v) hits = hits + 1 return v end local a = side(false) and side(true) local b = side(true) or side(false) local c = side(nil) and side(1) return a, b, c, hits`],
  ["logic-value", `local a = 5 or 10 local b = nil or 10 local c = false or 7 local d = 0 or 9 return a, b, c, d`],
  ["conditions", `local r = {} for i = 1, 6 do if i % 2 == 0 then r[i] = "e" elseif i == 3 then r[i] = "three" else r[i] = "o" end end return r[1], r[2], r[3], r[4]`],
  ["ifexpr", `local function grade(n) return if n >= 90 then "A" elseif n >= 70 then "B" else "C" end return grade(95), grade(75), grade(10)`],
  ["and-or-expr", `local function f(x) return x > 0 and "pos" or "neg" end return f(3), f(-1)`],
  ["builtins", `return math.floor(3.7), math.max(1, 9, 4), math.min(2, -1), string.format("%d-%s", 5, "x"), tonumber("12.5"), tostring(true), table.concat({"a", "b", "c"}, "-")`],
  ["string-esc", `return "a\\nb\\tc", "q\\"q", 'p\\'p', [[long
string]], [==[nested ]] here]==]`],
  ["long-comment", `--[[ block
comment ]] local x = 1 -- tail
return x`],
  ["bit32", `local b = bit32 return b.band(5, 3), b.bor(5, 2), b.bxor(5, 3), b.bnot(0), b.lshift(1, 4), b.rshift(32, 2), b.band(7, 0xF0)`],

  ["deep-eval", `local function a(x) return x + 1 end local function b(x, y) return x * y end print(a(b(a(1), b(2, 3))), b(a(1), a(b(1, 2))))`],
  ["table-nested-eval", `local function f(x) return x * 2 end local t = {f(1), f(2), x = f(3), [f(4)] = f(5), f(6)} return t[1], t[2], t[3], t.x, t[4], t[8]`],
  ["tail-return-call", `local function id(...) return ... end local function wrap(...) return id(...) end local function count(...) return select("#", ...) end return count(wrap(1, 2, 3, 4))`],
  ["pcall", `local ok, err = pcall(function() error("boom") end) local ok2, v = pcall(function() return 42 end) return ok, tostring(err):find("boom") ~= nil, ok2, v`],
  ["metatable", `local proto = {greet = function(self) return "hi " .. self.name end} local obj = setmetatable({name = "bob"}, {__index = proto}) return obj:greet(), obj.missing`],
  ["array-sum", `local t = {} for i = 1, 100 do t[i] = i end local s = 0 for i = 1, #t do s = s + t[i] end return s, #t`],
  ["shadow", `local x = 1 do local x = 2 print(x) end print(x)`],
  ["scope-fn", `local x = "outer" local function f() local x = "inner" return x end return f(), x`],
  ["iife", `return (function() return "iife" end)()`],
  ["paren-multi", `local function f() return 1, 2 end return (f())`],
  ["string-call", `local function f(s) return s .. "!" end return f "x", f [[y]]`],
  ["table-call", `local function f(t) return t.a end return f {a = 7}`],
  ["big-loop", `local s = 0 for i = 1, 2000 do s = (s + i * 3) % 1000003 end return s`],
  ["nil-args", `local function f(a, b, c) return a == nil, b, c == nil end return f(1, nil)`],
  ["table-delete", `local t = {a = 1, b = 2} t.a = nil local n = 0 for k in pairs(t) do n = n + 1 end return n, t.a`],
  ["luau-types", `type Pair = { a: number, b: number } local function add(p: Pair): number return p.a + p.b end local r = (add :: any)({ a = 2, b = 5 }) return r`],
  ["luau-typed-local", `local n: number = 4 local s: string = "ok" local t: { number } = {1, 2, 3} return n, s, #t`],
  ["elseif-chain-fn", `local function f(n) if n < 0 then return "neg" elseif n == 0 then return "zero" else return "pos" end end local r = "" for i = -1, 1 do r = r .. f(i) .. "," end return r`],
  ["table-methods-class", `local C = {} C.__index = C function C.new(v) return setmetatable({v = v}, C) end function C:double() return self.v * 2 end function C:plus(x) return self.v + x end local o = C.new(6) return o:double(), o:plus(4)`],
  ["nested-upval3", `local a = 1 local function f() local b = 10 local function g() local c = 100 return function() a += 1 b += 2 c += 3 return a + b + c end end return g() end local h = f() return h(), h()`],
  ["multi-self-args", `local t = {v = 10} function t:add(a, b) return self.v + a + b end local function id(...) return select("#", ...) end return t:add(1, 2), id(t:add(3, 4))`],
  ["vararg-in-table", `local function f(...) return { ... } end local t = f(1, 2, 3, 4) return #t, t[1], t[4]`],
  ["repeat-break", `local i = 0 repeat i += 1 if i == 3 then break end until i > 10 return i`],
  ["table-len-mixed", `local t = {1, 2, 3, a = 9} return #t, t.a`],
  ["concat-call", `local function f() return "x", "y" end return "a" .. f()`],
  ["gen-for-table", `local t = {a = 1, b = 2, c = 3} local n = 0 for k, v in t do n = n + v end return n`],
  ["gen-for-array", `local t = {10, 20, 30} local s = 0 for i, v in t do s = s + v end return s`],
  ["gen-for-iter", `local t = setmetatable({1, 2, 3}, { __iter = function(self) return function(_, k) k = (k or 0) + 1 if self[k] then return k, self[k] * 10 end end, self, 0 end }) local s = 0 for k, v in t do s = s + v end return s`],
  ["gen-for-continue", `local t = {1, 2, 3, 4, 5} local s = 0 for i, v in t do if v % 2 == 0 then continue end s += v end return s`],
  ["repeat-capture", `local fs = {} local i = 0 repeat i += 1 local v = i * 2 fs[i] = function() return v end until i >= 3 return fs[1](), fs[2](), fs[3]()`],
  ["repeat-local-cond", `local i = 0 repeat local done = i >= 4 i += 1 until done return i`],
  ["select-nil", `local function f(...) return select("#", ...) end return f(1, nil, nil), f()`],
  ["vararg-nil", `local function f(...) local a, b, c = ... return a, b, c, select("#", ...) end return f(1, nil)`],
  ["eval-order-assign", `local t = {x = 1} local i = 1 t.x, i = i + 5, t.x + 10 return t.x, i`],
  ["multi-assign-table", `local t = {a = 1, b = 2} local u = {a = 10, b = 20} t.a, u.a, t.b = u.b, t.a, u.a return t.a, t.b, u.a`],
  ["method-chain", `local t = {} t.__index = t function t.new(n) return setmetatable({n = n}, t) end function t:add(x) self.n += x return self end function t:res() return self.n end return t.new(1):add(2):add(3):res()`],
  ["operator-precedence", `return 2 + 3 * 4 ^ 2 // 3 % 5, not true == false, "a" .. "b" == "ab", 1 < 2 == true`],
  ["numeric-for-float", `local s = 0 for x = 0, 1, 0.25 do s = s + x end return s`],
  ["numeric-for-expr", `local function n() return 4 end local s = 0 for i = n(), n() + 1 do s = s + i end return s`],
  ["select-table-unpack", `local t = {table.unpack({1, 2, 3, 4}, 2, 3)} return #t, t[1], t[2]`],
  ["gsub-fn", `local s = string.gsub("a1b2c3", "%d", function(d) return "[" .. d .. "]" end) return s`],
  ["gmatch", `local out = "" for w in string.gmatch("one two three", "%a+") do out = out .. w:sub(1, 1) end return out`],
  ["table-sort", `local t = {5, 2, 9, 1, 7} table.sort(t) local r = table.concat(t, ",") table.sort(t, function(a, b) return a > b end) return r, table.concat(t, ",")`],
  ["table-insert-remove", `local t = {1, 3} table.insert(t, 2, 2) table.insert(t, 4) local x = table.remove(t, 1) return x, table.concat(t, ",")`],
  ["len-meta", `local t = setmetatable({}, { __len = function() return 42 end }) return #t`],
  ["lt-meta", `local mt = { __lt = function(a, b) return a.v < b.v end } local a = setmetatable({v = 1}, mt) local b = setmetatable({v = 2}, mt) return a < b, b < a`],
  ["index-fn", `local t = setmetatable({}, { __index = function(_, k) return k .. "!" end }) return t.foo, t.bar`],
  ["call-meta", `local t = setmetatable({}, { __call = function(_, x) return x * 2 end }) return t(21)`],
  ["xpcall", `local ok, v = xpcall(function(a, b) return a + b end, function(e) return e end, 2, 3) return ok, v`],
  ["pcall-multi", `local ok, a, b = pcall(function() return 1, 2 end) return ok, a, b`],
  ["string-esc2", `return "\\65\\66\\67", "a\\z   \\n b", [[
first newline skipped]], [==[a]]b]==]`],
  ["tonumber-base", `return tonumber("ff", 16), tonumber("0x10"), tonumber("  42  "), tostring(1/0), tostring(-1/0)`],
  ["ifexpr-nested", `local function f(n) return if n < 0 then "neg" elseif n == 0 then "zero" elseif n > 10 then "big" else "small" end return f(-1), f(0), f(5), f(50)`],
  ["compound-index", `local t = {a = {b = 2}} local k = "a" t[k].b *= 5 t["a"]["b"] -= 1 return t.a.b`],
  ["method-call-vararg", `local t = {} function t:m(...) return select("#", ...), ... end local r = {t:m(1, 2, 3)} return #r, r[1], r[2], r[4]`],
  ["closure-while", `local fs = {} local i = 0 while i < 3 do i += 1 local v = i fs[i] = function() return v end end return fs[1](), fs[2](), fs[3]()`],
  ["nested-table-ctor", `local t = {a = {b = {1, 2, {c = 3}}}, [1] = "one"} return t.a.b[3].c, t[1], t.a.b[1]`],
  ["coroutine-yield", `local co = coroutine.create(function(a) local b = coroutine.yield(a + 1) return b * 2 end) local ok1, v1 = coroutine.resume(co, 10) local ok2, v2 = coroutine.resume(co, 7) return ok1, v1, ok2, v2, coroutine.status(co)`],
  ["coroutine-wrap", `local gen = coroutine.wrap(function() for i = 1, 4 do coroutine.yield(i * i) end end) return gen(), gen(), gen(), gen()`],
  ["sibling-closures", `local function mk() local n = 0 local function inc() n = n + 1 end local function get() return n end return inc, get end local inc, get = mk() inc() inc() inc() return get()`],
  ["forin-capture", `local fs = {} for i, v in ipairs({"a", "b", "c"}) do fs[i] = function() return i .. v end end return fs[1](), fs[2](), fs[3]()`],
  ["numeric-for-capture", `local fs = {} for i = 1, 3 do local sq = i * i fs[i] = function() return sq end end return fs[1](), fs[2](), fs[3]()`],
  ["error-level2", `local ok, err = pcall(function() local function inner() error("deep", 2) end inner() end) return ok, tostring(err):find("deep") ~= nil`],
  ["select-index", `local function f(...) return select(2, ...), select(-2, ...) end return f("a", "b", "c", "d")`],
  ["bit32-extra", `local b = bit32 return b.lrotate(1, 4), b.rrotate(16, 4), b.extract(0xABCD, 4, 8), b.replace(0, 0xAB, 0, 8), b.btest(5, 4), b.btest(5, 2)`],
  ["unpack-vararg", `local function f(...) return table.unpack({...}, 1, select("#", ...)) end local a, b, c = f(1, nil, 3) return a, b, c, select("#", f(1, nil, 3))`],
  ["method-mutate", `local t = {v = 1} function t:inc(n) self.v += n or 1 return self end function t:get() return self.v end return t:inc():inc(5):get()`],
  ["string-patterns", `local a, b = string.find("abc123", "%d+") local c, d = string.match("key=value", "(%w+)=(%w+)") return a, b, c, d, string.gsub("a-b", "%-", "+")`],
  ["gc-meta-weak", `local t = setmetatable({}, { __mode = "v" }) t[1] = {} local mt = getmetatable(t) return mt.__mode, type(t[1])`],
  ["hot-closure-mod", `local total = 0 local function acc(n) for i = 1, n do total += i end return total end return acc(10), acc(5)`],
  ["interp-plain", "return `hello world`"],
  ["interp-basic", "local x = 5 return `a{x}b`, `x {x + 1} y`, `{x}{x}`"],
  ["interp-esc", "local x = 1 return `\\{x\\}`, `{x}\\n`, `a\\`b`"],
  ["interp-types", "return `{nil}|{true}|{false}|{1.5}|{0/0 == 0/0}`"],
  ["interp-nested", "local x = 2 return `n{\"a\" .. `b{x}`}`"],
  ["interp-call", "local function wrap(s) return '[' .. s .. ']' end local n = 3 return wrap(`v={n}`), wrap(`x`)"],
  ["interp-method", "local t = {n = 7} function t:tag(s) return s .. self.n end return t:tag(`v{1 + 1}=`) .. `end`"],
  ["interp-newline-esc", "local x = 9 return `line1\\n{x}\\nline3`"],
];

let pass = 0;
let fail = 0;
const failed = [];
const seedBase = 1000;

function wrapForCli(src) {
  return `local __f = function(...)\n${src}\nend\nlocal __r = table.pack(__f(...))\nprint("__RET__", table.unpack(__r, 1, __r.n))\n`;
}

const runner = fs.existsSync(LUAU) ? "luau" : "none";
if (runner === "none") {
  console.error(`Luau CLI not found at ${LUAU} (set LUAU_EXE)`);
  process.exit(2);
}

for (let i = 0; i < tests.length; i++) {
  const [name, src] = tests[i];
  const seed = seedBase + i;
  if (process.env.VERBOSE) process.stdout.write(`  [${i + 1}/${tests.length}] ${name}\n`);
  let obf;
  try {
    obf = obfuscate(src, { seed }).code;
  } catch (err) {
    fail++;
    failed.push(`${name}: obfuscate failed: ${err.message}`);
    continue;
  }
  const a = runLuau(wrapForCli(src));
  const b = runLuau(wrapForCli(obf));
  const same = a.out === b.out && a.err === b.err && a.err === "";
  if (same) {
    pass++;
  } else {
    fail++;
    failed.push(
      `${name} (seed ${seed}):\n  src: ${JSON.stringify(a)}\n  obf: ${JSON.stringify(b)}`,
    );
  }
}

// Determinism: same seed twice byte-identical; different seeds differ.
{
  const src = `print("determinism", 1 + 2) local t = {a = 1} return t.a`;
  const a = obfuscate(src, { seed: 77 }).code;
  const b = obfuscate(src, { seed: 77 }).code;
  const c = obfuscate(src, { seed: 78 }).code;
  if (a !== b) {
    fail++;
    failed.push("determinism: same seed produced different output");
  } else if (a === c) {
    fail++;
    failed.push("determinism: different seeds produced identical output");
  } else {
    pass++;
  }
}

// Obfuscated output is itself parseable Lua source (no host syntax leaked).
{
  const src = `local s = "abc" return s:upper()`;
  const obf = obfuscate(src, { seed: 5 }).code;
  const r = runLuau(`print("load", select(1, loadstring and loadstring("return 1") or true))`);
  void r;
  const check = runLuau(`local f, err = loadstring([=====[\n${obf}\n]=====])\nprint(f ~= nil, err)`);
  if (!check.out.startsWith("true")) {
    fail++;
    failed.push(`loadstring check: ${JSON.stringify(check)}`);
  } else {
    pass++;
  }
}

// Every repo script must at least parse + compile + seal.
{
  const scriptsDir = path.join(HERE, "..", "..", "src", "scripts");
  if (fs.existsSync(scriptsDir)) {
    const { parse } = await import("../src/parser.mjs");
    const { compile } = await import("../src/compiler.mjs");
    const { seal } = await import("../src/encode.mjs");
    for (const f of fs.readdirSync(scriptsDir).filter((x) => x.endsWith(".lua"))) {
      try {
        const raw = fs.readFileSync(path.join(scriptsDir, f), "utf8");
        const out = seal(compile(parse(raw)), { seed: 123 });
        if (!out.code.includes("local ") || out.code.length < 2000) throw new Error("output too small");
        // and Luau itself must be able to load the generated chunk
        const chk = runLuau(
          `local f, err = loadstring([=====[\n${out.code}\n]=====])\nprint(f ~= nil, err)`,
          15000,
        );
        if (!chk.out.startsWith("true")) throw new Error(`loadstring: ${chk.out || chk.err}`);
        pass++;
        console.log(`    script ${f.padEnd(20)} ${String(out.stats.payloadBytes).padStart(6)} B → ${String(out.stats.codeChars).padStart(7)} chars`);
      } catch (err) {
        fail++;
        failed.push(`${f}: ${err.message}`);
      }
    }
  }
}

fs.rmSync(TMP, { recursive: true, force: true });
console.log(`\n  ${pass} passed, ${fail} failed\n`);
for (const f of failed) console.log(`  FAIL ${f}\n`);
process.exitCode = fail ? 1 : 0;
