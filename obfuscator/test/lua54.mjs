// Standard Lua 5.4 compatibility pass (wasmoon): the runtime must not depend on
// Luau-only globals. One engine is reused for every case to keep this quick.

import { LuaFactory } from "wasmoon";
import { obfuscate } from "../src/index.mjs";

const factory = new LuaFactory();
const lua = await factory.createEngine();
const out = [];
lua.global.set("print", (...a) => out.push(a.map(String).join("\t")));

async function run(src) {
  out.length = 0;
  let res;
  try {
    res = await lua.doString(src);
  } catch (err) {
    res = "ERR:" + String(err.message || err).replace(/^.*?:\d+: /s, "");
  }
  return { out: [...out], res };
}

const cases = [
  ["goto-down", `local s = 0 goto skip s = 99 ::skip:: return s`],
  ["goto-loop", `local s = 0 for i = 1, 6 do if i == 4 then goto cont end s = s + i ::cont:: end return s`],
  ["goto-outward-capture", `local fs = {} for i = 1, 3 do if i == 2 then goto skip end do local f = function() return i end fs[i] = f end ::skip:: end local s = 0 for i, f in pairs(fs) do s = s + f() end return s`],
  ["goto-repeat", `local i = 0 repeat i = i + 1 if i < 3 then goto cont end i = i + 10 ::cont:: until i > 15 return i`],
  ["goto-undeclared", `local x = 1 do goto out end ::out:: return x`],
  ["arith", `return 1 + 2 * 3, 7 // 2, 7 % 3, 2 ^ 10, -2 ^ 2`],
  ["bitwise", `return 5 & 3, 5 | 2, 5 ~ 3, ~0, 1 << 4, 32 >> 2, 7 & 0xF0`],
  ["closures", `local function mk(n) return function(x) n = n + x return n end end local a = mk(10) print(a(1), a(2))`],
  ["closure-loop", `local fs = {} for i = 1, 3 do local v = i * 10 fs[i] = function() return v end end print(fs[1](), fs[2](), fs[3]())`],
  ["loops", `local s = 0 for i = 1, 10 do if i % 2 == 0 then goto skip end s = s + i ::skip:: end print(s) local i = 0 repeat i = i + 1 until i >= 5 print(i)`],
  ["tables", `local t = {1, 2, x = 10, ["y"] = 20} t[#t + 1] = 3 print(#t, t.x, t.y, table.concat(t, ","))`],
  ["multi", `local function f() return 1, 2, 3 end local a, b, c = f() print(a, b, c, select("#", f()))`],
  ["methods", `local t = {n = 5} function t:add(x) self.n = self.n + x return self.n end print(t:add(3), t:add(4))`],
  ["varargs", `local function f(...) local t = {...} return #t, ... end print(f("a", "b", "c"))`],
  ["strings", `local s = "Hello" print(s:upper(), s:sub(2, 4), #s, "a" .. "b")`],
  ["goto-loop", `local s = 0 local i = 0 ::top:: i = i + 1 s = s + i if i < 5 then goto top end print(s)`],
  ["errors", `local ok, err = pcall(function() error("boom") end) print(ok, tostring(err):find("boom") ~= nil)`],
  ["multiret", `local function f() return 1, nil, 3, "x" end local a, b, c, d = f() return a, b, c, d, select("#", f())`],
  ["metamethods", `local mt = { __add = function(a, b) return a.v + b.v end, __tostring = function(a) return "V" .. a.v end } local a = setmetatable({v = 2}, mt) local b = setmetatable({v = 5}, mt) return a + b, tostring(a)`],
  ["sort", `local t = {5, 2, 9, 1, 7} table.sort(t) return table.concat(t, ",")`],
  ["sort-cmp", `local t = {"bbb", "a", "cc"} table.sort(t, function(a, b) return #a < #b end) return table.concat(t, ",")`],
  ["coroutine", `local co = coroutine.create(function(a) local b = coroutine.yield(a + 1) return b * 2 end) local ok1, v1 = coroutine.resume(co, 10) local ok2, v2 = coroutine.resume(co, 7) return v1, v2, coroutine.status(co)`],
  ["coroutine-wrap", `local gen = coroutine.wrap(function() for i = 1, 3 do coroutine.yield(i * i) end end) return gen(), gen(), gen()`],
  ["sibling-closures", `local function mk() local n = 0 local function inc() n = n + 1 end local function get() return n end return inc, get end local inc, get = mk() inc() inc() return get()`],
  ["nested-varargs", `local function f(...) local function g(...) return select("#", ...), ... end return g(...) end return f(1, nil, 3)`],
  ["index-meta", `local base = {x = 1} local t = setmetatable({}, { __index = base, __newindex = function(t, k, v) rawset(t, k, v * 2) end }) t.y = 5 return t.x, t.y`],
  ["numeric-for-negative", `local s = 0 for i = 5, 1, -2 do s = s + i end return s`],
  ["table-len-holes", `local t = {} t[1] = 1 t[2] = 2 t[4] = 4 return #t >= 2`],
  ["vararg-table-nil", `local function f(...) return table.unpack({...}, 1, select("#", ...)) end local a, b, c = f(1, nil, 3) return a, b, c, select("#", f(1, nil, 3))`],
  ["table-ctor-nil", `local t = {1, nil, 3} return t[1], t[2] == nil, t[3]`],
];

const wrapRet = (code) => `local __res = table.pack((function(...)\n${code}\nend)())\nprint("__RET__", table.unpack(__res, 1, __res.n))`;

let pass = 0;
let fail = 0;
for (let i = 0; i < cases.length; i++) {
  const [name, src] = cases[i];
  const obf = obfuscate(src, { seed: 5000 + i }).code;
  const a = await run(wrapRet(src));
  const b = await run(wrapRet(obf));
  const same = JSON.stringify(a) === JSON.stringify(b);
  if (same) pass++;
  else {
    fail++;
    console.log(`FAIL ${name}\n  src ${JSON.stringify(a)}\n  obf ${JSON.stringify(b)}`);
  }
}
console.log(`\n  lua 5.4: ${pass} passed, ${fail} failed\n`);
process.exitCode = fail ? 1 : 0;
