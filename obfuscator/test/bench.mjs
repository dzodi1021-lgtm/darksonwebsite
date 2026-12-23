import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { obfuscate } from "../src/index.mjs";

const cases = {
  loop: `local s = 0 for i = 1, 200000 do s = (s + i * 3) % 1000003 end print(s)`,
  fib: `local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end print(fib(24))`,
  table: `local t = {} for i = 1, 50000 do t[i] = i * 2 end local s = 0 for i = 1, #t do s = s + t[i] end print(s)`,
  strings: `local s = "" for i = 1, 2000 do s = s .. tostring(i % 10) end print(#s)`,
};

const ROUNDS = 3;
const luau = path.join(process.cwd(), "luau.exe");
const scratch = path.join(process.cwd(), "test", "_bench.lua");
function run(code) {
  fs.writeFileSync(scratch, code, "utf8");
  const t = Date.now();
  const r = spawnSync(luau, [scratch], { encoding: "utf8", timeout: 60000 });
  return { ms: Date.now() - t, out: (r.stdout || "").trim(), err: (r.stderr || "").slice(0, 120) };
}
function best(code) {
  let res = null;
  for (let i = 0; i < ROUNDS; i++) {
    const r = run(code);
    if (!res || r.ms < res.ms) res = r;
  }
  return res;
}

try {
  for (const [name, src] of Object.entries(cases)) {
    const obf = obfuscate(src, { seed: 99 }).code;
    const a = best(src);
    const b = best(obf);
    console.log(`${name.padEnd(8)} orig ${String(a.ms).padStart(4)}ms  obf ${String(b.ms).padStart(5)}ms  ratio ${(b.ms / Math.max(a.ms, 1)).toFixed(1)}x  out=${a.out} ${a.out === b.out ? "OK" : "MISMATCH " + b.out + " " + b.err}`);
  }
} finally {
  try { fs.unlinkSync(scratch); } catch {}
}
