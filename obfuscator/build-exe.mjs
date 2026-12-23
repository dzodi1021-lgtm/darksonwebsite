// Builds AstraObfuscator.exe: bundles src/*.mjs + runtime.lua into one CJS file
// and embeds it into a Node single executable application (Windows).
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";

const ROOT = path.dirname(fileURLToPath(import.meta.url));
const SRC = path.join(ROOT, "src");
const BUILD = path.join(ROOT, "build-sea");
const OUT = path.join(ROOT, "AstraObfuscator.exe");

const MODULES = [
  "ops.mjs", "lexer.mjs", "parser.mjs", "dialects.mjs", "semantics.mjs",
  "compiler.mjs", "verify.mjs", "optimize.mjs", "config.mjs", "encode.mjs", "index.mjs",
];

function moduleDeps(file) {
  const code = fs.readFileSync(path.join(SRC, file), "utf8");
  const deps = [];
  for (const m of code.matchAll(/^\s*(?:import|export)\b[^"'\n]*?from\s+["']([^"']+)["']/gm)) {
    deps.push(m[1]);
  }
  return deps;
}

function topoModules() {
  const seen = new Set();
  const out = [];
  const visit = (file) => {
    if (seen.has(file)) return;
    seen.add(file);
    for (const dep of moduleDeps(file)) {
      if (!dep.startsWith("./")) continue;
      const name = dep.slice(2);
      if (!MODULES.includes(name)) throw new Error(`build-exe: ${file} imports unlisted module ${name}`);
      visit(name);
    }
    out.push(file);
  };
  for (const m of MODULES) visit(m);
  return out;
}

function transform(file) {
  let code = fs.readFileSync(path.join(SRC, file), "utf8");
  const exported = [];

  if (file === "encode.mjs") {
    const rdir = path.join(SRC, "runtime");
    const runtime = fs.readdirSync(rdir)
      .filter((f) => f.endsWith(".lua"))
      .sort()
      .map((f) => fs.readFileSync(path.join(rdir, f), "utf8"))
      .join("\n") + "\n";
    code = code.replace(/^const HERE = path\.dirname\(fileURLToPath\(import\.meta\.url\)\);\n/m, "");
    code = code.replace(
      /const RUNTIME = loadRuntime\(\);/,
      `const RUNTIME = ${JSON.stringify(runtime)};`,
    );
    code = code.replace(/^import fs from "node:fs";\n/m, "");
    code = code.replace(/^import path from "node:path";\n/m, "");
    code = code.replace(/^import \{ fileURLToPath \} from "node:url";\n/m, "");
  }

  code = code.replace(/^import\s+(\w+)\s+from\s+["']([^"']+)["'];?\s*$/gm, 'const $1 = require("$2");');
  code = code.replace(/^import\s+\{([^}]+)\}\s+from\s+["']([^"']+)["'];?\s*$/gm, 'const {$1} = require("$2");');
  code = code.replace(/^export\s+\{([^}]+)\}\s+from\s+["']([^"']+)["'];?\s*$/gm, 'Object.assign(exports, require("$2"));');
  code = code.replace(/^export\s+(async\s+)?function\s+([A-Za-z_$][\w$]*)/gm, (_, asyncKw, name) => {
    exported.push(name);
    return `${asyncKw || ""}function ${name}`;
  });
  code = code.replace(/^export\s+class\s+([A-Za-z_$][\w$]*)/gm, (_, name) => {
    exported.push(name);
    return `class ${name}`;
  });
  code = code.replace(/^export\s+const\s+([A-Za-z_$][\w$]*)/gm, (_, name) => {
    exported.push(name);
    return `const ${name}`;
  });
  code = code.replace(/^export\s+default\s+([A-Za-z_$][\w$]*);?\s*$/gm, "exports.default = $1;");

  if (exported.length > 0) {
    code += "\n" + exported.map((n) => `exports[${JSON.stringify(n)}] = ${n};`).join("\n") + "\n";
  }
  return code;
}

const parts = [];
parts.push(`"use strict";`);
parts.push(`const __nativeRequire = require;`);
parts.push(`const __modules = {};`);
parts.push(`const __cache = {};`);
parts.push(`function __bundleRequire(id) {`);
parts.push(`  if (id === "node:sea" || id.startsWith("node:") || !id.startsWith(".")) return __nativeRequire(id);`);
parts.push(`  if (__cache[id]) return __cache[id].exports;`);
parts.push(`  const mod = { exports: {} };`);
parts.push(`  __cache[id] = mod;`);
parts.push(`  __modules[id](mod, mod.exports, __bundleRequire);`);
parts.push(`  return mod.exports;`);
parts.push(`}`);

for (const file of topoModules()) {
  parts.push(`__modules["./${file}"] = function(module, exports, require) {`);
  parts.push(transform(file));
  parts.push(`};`);
}

const mainCode = fs.readFileSync(path.join(SRC, "exe-main.cjs"), "utf8");
parts.push(mainCode);

fs.mkdirSync(BUILD, { recursive: true });
const bundlePath = path.join(BUILD, "bundle.cjs");
fs.writeFileSync(bundlePath, parts.join("\n"), "utf8");

const configPath = path.join(BUILD, "sea-config.json");
fs.writeFileSync(
  configPath,
  JSON.stringify({ main: bundlePath, output: OUT, disableExperimentalSEAWarning: true }, null, 2),
  "utf8",
);

const r = spawnSync(process.execPath, [`--build-sea=${configPath}`], { stdio: "inherit" });
if (r.status !== 0) process.exit(r.status || 1);

const stat = fs.statSync(OUT);
console.log(`Built ${OUT} (${(stat.size / 1048576).toFixed(1)} MB)`);
