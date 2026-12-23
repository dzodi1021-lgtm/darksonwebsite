// Entry point for the standalone Windows executable.
// Bundled by build-exe.mjs; not loaded by the Node CLI.
"use strict";

const path = require("node:path");
const fs = require("node:fs");
const { spawnSync } = require("node:child_process");

const { obfuscate } = __bundleRequire("./index.mjs");

function runPowerShell(script) {
  const r = spawnSync(
    "powershell.exe",
    ["-NoProfile", "-STA", "-Command", script],
    { encoding: "utf8", timeout: 120000 },
  );
  return (r.stdout || "").trim();
}

function pickFile() {
  const script = [
    "Add-Type -AssemblyName System.Windows.Forms",
    "$d = New-Object System.Windows.Forms.OpenFileDialog",
    "$d.Title = 'Choisir un fichier Lua / Luau a obfusquer'",
    "$d.Filter = 'Lua / Luau (*.lua;*.luau)|*.lua;*.luau|Tous les fichiers (*.*)|*.*'",
    "if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {",
    "  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8",
    "  [Console]::Out.Write($d.FileName)",
    "}",
  ].join("\n");
  return runPowerShell(script);
}

function showMessage(text, isError) {
  if (process.env.ASTRA_NO_MSG) return;
  const icon = isError ? "Error" : "Information";
  const safe = text.replace(/'/g, "''");
  const script = [
    "Add-Type -AssemblyName System.Windows.Forms",
    `[System.Windows.Forms.MessageBox]::Show('${safe}', 'Astra Obfuscator', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::${icon}) | Out-Null`,
  ].join("\n");
  runPowerShell(script);
}

function baseDir() {
  try {
    const sea = require("node:sea");
    if (sea && sea.isSea && sea.isSea()) return path.dirname(process.execPath);
  } catch {}
  return process.cwd();
}

function parseArgs(argv) {
  const opts = {};
  let input = "";
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--preset") opts.preset = argv[++i];
    else if (a === "--dialect") opts.dialect = argv[++i];
    else if (a === "--cff") opts.cff = argv[++i];
    else if (a === "--seed") opts.seed = Number(argv[++i]);
    else if (a === "--split-strings") opts.stringSplit = true;
    else if (a === "--superop-count") opts.superopCount = Number(argv[++i]);
    else if (a === "--no-superops") opts.superops = false;
    else if (a === "--superops") opts.superops = true;
    else if (a === "--no-opaque-branches") opts.opaqueBranches = false;
    else if (a === "--opaque-branches") opts.opaqueBranches = true;
    else if (a === "--no-mask-constants") opts.maskConstants = false;
    else if (a === "--mask-constants") opts.maskConstants = true;
    else if (a === "--no-optimize") opts.optimize = false;
    else if (a === "--no-debug-lines") opts.debugLines = false;
    else if (!input) input = a;
    else throw new Error(`option inconnue: ${a}`);
  }
  return { input, opts };
}

function main() {
  const parsed = parseArgs(process.argv.slice(2));
  let input = parsed.input;
  if (!input) input = pickFile();
  if (!input) return 0;

  if (!fs.existsSync(input)) {
    showMessage(`Fichier introuvable:\n${input}`, true);
    return 1;
  }

  const source = fs.readFileSync(input, "utf8");
  const { code, stats } = obfuscate(source, { source: path.basename(input), ...parsed.opts });

  const outDir = path.join(baseDir(), "obfuscated");
  fs.mkdirSync(outDir, { recursive: true });
  const stem = path.basename(input).replace(/\.(lua|luau)$/i, "");
  const outFile = path.join(outDir, `${stem}.obf.lua`);
  fs.writeFileSync(outFile, code, "utf8");

  console.log(
    `${input}\n-> ${outFile}  (${stats.payloadBytes} B payload, ${stats.protos} protos, ${stats.chunks} chunks, ` +
    `superops=${stats.superops}${stats.fused ? "/" + stats.fused + " fused" : ""}, ` +
    `${stats.preset}/${stats.dialect}, cff=${stats.cff})`,
  );
  showMessage(`Obfuscation terminee.\n\n${outFile}\n\n${stats.protos} prototypes, ${stats.chunks} chunks, ${stats.codeChars} caracteres, profil ${stats.preset}/${stats.dialect}.`, false);
  return 0;
}

try {
  process.exitCode = main();
} catch (err) {
  const msg = err && err.message ? err.message : String(err);
  console.error(msg);
  showMessage(`Erreur d'obfuscation:\n${msg}`, true);
  process.exitCode = 1;
}
