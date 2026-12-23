import afterburnLua from "@/scripts/afterburn.lua";
import drivingempireLua from "@/scripts/drivingempire.lua";
import mainLua from "@/scripts/main.lua";
import retroraceLua from "@/scripts/retrorace.lua";
import road51Lua from "@/scripts/road51.lua";
import runawaysLua from "@/scripts/runaways.lua";

const LOGO = "https://i.postimg.cc/RVqqZZvX/astraxbg.png";
const DISCORD =
  process.env.NEXT_PUBLIC_DISCORD_INVITE || "https://discord.gg/teh6H7q3v6";

export type ScriptName = "runaways" | "main" | "afterburn" | "drivingempire" | "road51" | "retrorace";

// Inlined at build time by the `asset/source` webpack rule in next.config.js.
// Workers have no filesystem, so the scripts cannot be read with fs at runtime.
const SCRIPTS: Record<ScriptName, string> = {
  main: mainLua,
  afterburn: afterburnLua,
  drivingempire: drivingempireLua,
  road51: road51Lua,
  runaways: runawaysLua,
  retrorace: retroraceLua,
};

export function readScript(name: ScriptName): string {
  return SCRIPTS[name] || "-- ASTRA X: script not found";
}

/**
 * A real browser navigating to the URL announces itself (it asks for HTML
 * and sets Sec-Fetch headers). Roblox's game:HttpGet and executors send a
 * plain fetch with no such hints. We show the protected page to browsers
 * and hand the raw script to everything else.
 */
export function looksLikeBrowser(h: Headers): boolean {
  const accept = (h.get("accept") || "").toLowerCase();
  const secMode = (h.get("sec-fetch-mode") || "").toLowerCase();
  const secDest = (h.get("sec-fetch-dest") || "").toLowerCase();
  const ua = (h.get("user-agent") || "").toLowerCase();

  if (ua.includes("roblox") || ua.includes("wininet")) return false;
  if (secMode === "navigate" || secDest === "document") return true;
  if (accept.includes("text/html")) return true;
  return false;
}

export function protectedPage(): string {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1"/>
<meta name="robots" content="noindex, nofollow"/>
<title>ASTRA X · Protected</title>
<style>
  @import url("https://fonts.googleapis.com/css2?family=Space+Grotesk:wght@500;600&family=Inter:wght@400;500&display=swap");
  :root{--void:#0b0d12;--ink:#e9ebf0;--dim:#828a99;--accent:#7c93ff;--line:#1c212b;}
  *{box-sizing:border-box;margin:0}
  body{
    min-height:100dvh;display:flex;align-items:center;justify-content:center;
    background:radial-gradient(60% 60% at 50% 42%,#0f1220 0%,var(--void) 70%);
    color:var(--ink);font-family:Inter,system-ui,sans-serif;padding:28px 20px;text-align:center;
  }
  .card{max-width:420px}
  .logo{width:104px;height:104px;object-fit:contain;filter:drop-shadow(0 12px 44px rgba(124,147,255,.45));
    animation:in .9s cubic-bezier(.18,.9,.24,1) both}
  @keyframes in{from{opacity:0;transform:scale(.7)}to{opacity:1;transform:none}}
  h1{font-family:"Space Grotesk",sans-serif;font-weight:600;font-size:22px;margin:24px 0 10px;letter-spacing:-.01em}
  p{color:var(--dim);font-size:14px;line-height:1.6;margin:0 0 24px}
  a.btn{display:inline-flex;align-items:center;gap:9px;padding:12px 20px;border-radius:12px;
    background:var(--accent);color:#0a0c10;text-decoration:none;font-family:"Space Grotesk",sans-serif;
    font-weight:600;font-size:14px;transition:transform .14s ease,background .14s ease}
  a.btn:hover{transform:translateY(-1px);background:#93a6ff}
  .tag{margin-top:22px;font-size:12px;color:#545b69;letter-spacing:.04em}
</style>
</head>
<body>
  <div class="card">
    <img class="logo" src="${LOGO}" alt="ASTRA X"/>
    <h1>This script is protected</h1>
    <p>This script is protected and obfuscated by ASTRAX custom obfuscation.</p>
    <a class="btn" href="${DISCORD}" target="_blank" rel="noopener">Join the Discord</a>
    <div class="tag">ASTRA X</div>
  </div>
</body>
</html>`;
}
