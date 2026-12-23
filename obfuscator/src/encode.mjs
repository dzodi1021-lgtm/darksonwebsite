// Seals a compiled proto tree into a self-contained, encrypted Lua program.
//
// Layers:
//   1. every prototype is serialized independently (own opcode permutation,
//      own constant-pool order, own stream key),
//   2. the packed prototype directory is encrypted with a second stream key,
//   3. the result is base64-encoded with a shuffled alphabet, split into
//      randomly sized chunks and shuffled again,
//   4. the runtime template is renamed per build (every __identifier gets a
//      random local name), so no two outputs share runtime symbols.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { OP, OPNAMES } from "./ops.mjs";

// Runtime superopcode catalogue: fused two-instruction handlers selected per
// build. Internal code uses ids 100+kind; encodeProto maps them to the
// per-build wire slot after the base opcode table.
export const SUPER_KINDS = [
  { name: "GETGFIELD", kSlots: [2, 3] }, // GETGLOBAL a,k; GETFIELD a,a,k
  { name: "UFIELD", kSlots: [3] },       // GETUPVAL a,u; GETFIELD a,a,k
  { name: "NEWTABK", kSlots: [3] },      // NEWTABLE a; LOADK r,k
  { name: "SETINTK", kSlots: [3] },      // LOADK r,k; SETINT t,idx,r
  { name: "CALLM", kSlots: [2] },        // SELF a,b,k; CALL a,1,0|1
];
const SUPER_BASE = 100;

const HERE = path.dirname(fileURLToPath(import.meta.url));
// Runtime is assembled from ordered fragments under src/runtime/*.lua. Plain
// concatenation keeps the same single-chunk runtime for the mangler and lets
// each layer (meta, XOR, ciphers, S-box, guard, loader, executors) live apart.
function loadRuntime() {
  const dir = path.join(HERE, "runtime");
  const files = fs.readdirSync(dir).filter((f) => f.endsWith(".lua")).sort();
  if (files.length === 0) throw new Error("encode: no runtime fragments found");
  return files.map((f) => fs.readFileSync(path.join(dir, f), "utf8")).join("\n") + "\n";
}
const RUNTIME = loadRuntime();

const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

/* ── deterministic RNG so a seed reproduces the exact same output ─────────── */

export function makeRng(seed = Date.now() >>> 0) {
  let a = (Number(seed) >>> 0) || 1;
  return function next() {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function shuffled(arr, rng) {
  const a = arr.slice();
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(rng() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

function randInt(rng, lo, hi) {
  return lo + Math.floor(rng() * (hi - lo + 1));
}

/* ── byte buffer ──────────────────────────────────────────────────────────── */

class Bytes {
  constructor() {
    this.a = [];
  }
  u8(v) {
    this.a.push(v & 0xff);
  }
  uvar(v) {
    let n = Math.floor(v);
    if (n < 0) throw new Error(`encode: negative varint ${v}`);
    while (n >= 0x80) {
      this.a.push((n % 128) | 0x80);
      n = Math.floor(n / 128);
    }
    this.a.push(n);
  }
  svar(v) {
    const n = Math.floor(v);
    this.uvar(n >= 0 ? n * 2 : -n * 2 - 1);
  }
  str(s) {
    const b = Buffer.from(s, "utf8");
    this.uvar(b.length);
    for (let i = 0; i < b.length; i++) this.a.push(b[i]);
  }
}

/** Dual 16-bit LCG stream cipher — mirrors __cipher() in runtime.lua.
 *  The four LCG parameters are randomized per build and derived at runtime. */
function cipherBytes(bytes, sa, sb, p, sbox) {
  let a = sa % 65536;
  let b = sb % 65536;
  let prev = 0;
  const out = new Array(bytes.length);
  for (let i = 0; i < bytes.length; i++) {
    a = (a * p.a1 + p.c1) % 65536;
    b = (b * p.a2 + p.c2) % 65536;
    const k = ((a >> 8) ^ (b >> 8)) & 0xff;
    prev = sbox[(bytes[i] ^ k ^ prev) & 0xff];
    out[i] = prev;
  }
  return out;
}

/** Per-build byte substitution box — mirrors __sbox() in runtime.lua. */
function makeSbox(a, c, seed) {
  const s = Array.from({ length: 256 }, (_, i) => i);
  let x = seed % 65536;
  for (let i = 255; i > 0; i--) {
    x = (x * a + c) % 65536;
    const j = x % (i + 1);
    const t = s[i];
    s[i] = s[j];
    s[j] = t;
  }
  return s;
}

/** Adler-32 over a byte array — mirrors __adler() in runtime.lua. */
function adler32(bytes) {
  let s1 = 1;
  let s2 = 0;
  for (let i = 0; i < bytes.length; i++) {
    s1 = (s1 + bytes[i]) % 65521;
    s2 = (s2 + s1) % 65521;
  }
  return s2 * 65536 + s1;
}

/** Full-period 16-bit LCG parameters: multiplier = 1 (mod 4), odd increment. */
function makeCipherParams(rng) {
  return {
    a1: randInt(rng, 1, 16383) * 4 + 1,
    c1: randInt(rng, 1, 32767) * 2 + 1,
    a2: randInt(rng, 1, 16383) * 4 + 1,
    c2: randInt(rng, 1, 32767) * 2 + 1,
  };
}

/** Hide one 16-bit secret behind three shares; runtime __key() rebuilds it. */
function keyShares(value, rng) {
  const s1 = randInt(rng, 0, 65535);
  const s2 = randInt(rng, 1, 65535);
  const inner = (s1 + s2 * 40503) % 65536;
  const s3 = (value ^ inner) & 0xffff;
  return [s1, s2, s3];
}

/* ── constant-pool remapping ──────────────────────────────────────────────── */

/** raw-instruction slot holding a constant index, keyed by canonical opcode. */
const K_OPERAND = new Map([
  [OP.LOADK, 2],
  [OP.GETGLOBAL, 2],
  [OP.SETGLOBAL, 2],
  [OP.GETFIELD, 3],
  [OP.SETFIELD, 3],
  [OP.SELF, 3],
  [OP.ADDK, 3],
  [OP.SUBK, 3],
  [OP.MULK, 3],
  [OP.DIVK, 3],
  [OP.IDIVK, 3],
  [OP.MODK, 3],
  [OP.POWK, 3],
  [OP.LTK, 3],
  [OP.LEK, 3],
  [OP.GTK, 3],
  [OP.GEK, 3],
  [OP.EQK, 3],
  [OP.NEK, 3],
]);

/* ── prototype tree → flat directory ──────────────────────────────────────── */

function flatten(root) {
  const list = [];
  const ids = new Map();
  const visit = (proto) => {
    const id = list.length + 1;
    ids.set(proto, id);
    list.push(proto);
    for (const child of proto.protos) visit(child);
    return id;
  };
  visit(root);
  return { list, ids };
}

/**
 * Control-flow flattening: split the linear compiled stream into basic blocks
 * at every jump/branch target and terminator, give each block a random token,
 * shuffle the blocks into one dispatched stream, and rewrite all edges as
 * token transitions. Every block ends with an explicit dispatcher op:
 *   BR      unconditional indirect jump through the token table
 *   BRF/T/N conditional: [cond, fallTok, jumpTok]
 *   FORPREPX/FORLOOPX numeric-loop state transitions
 *   FALL    straight-line fallthrough to the next shuffled block
 * The original instruction bodies are unchanged; registers and constants are
 * untouched, so semantics are identical.
 */
function flattenCode(proto, rng, opts = {}) {
  const code = proto.code || [];
  const lines = proto.lines && proto.lines.length === code.length
    ? proto.lines
    : code.map(() => 1);
  const n = code.length;
  const cffOpt = opts.cff ?? "map";
  let mode;
  if (cffOpt === "none") mode = 0;
  else if (cffOpt === "map") mode = 1;
  else if (cffOpt === "encoded") mode = 2;
  else {
    // mixed: per-proto random choice so one build exercises every path.
    const r = rng();
    mode = r < 0.2 ? 0 : r < 0.6 ? 1 : 2;
  }
  if (n === 0) {
    return { code: [], lines: [], entTok: 1, bmap: [], mode, tkey: 0, opq: 0 };
  }
  if (mode === 0) {
    return {
      code: code.map((ins) => [ins[0], ins[1], ins[2] ?? 0, ins[3] ?? 0]),
      lines: lines.slice(),
      entTok: 1,
      bmap: [],
      mode: 0,
      tkey: 0,
      opq: 0,
    };
  }
  // Wire-level token encoding key (mode 2): every token operand and map key is
  // XORed with this per-proto key on the wire and decoded once at load.
  const tkey = mode === 2 ? randInt(rng, 1, 65535) : 0;
  const useOpaque = opts.opaqueBranches !== false;
  const sa = Number.isInteger(opts.sa) ? opts.sa & 0xffff : 0;
  // Opaque predicate constant: branches take BRFO/BRTO/BRNILO, whose runtime
  // handler first checks __xor16(__SA, tkey) % 251 == opq. The value depends
  // on the build secret, so static analysis of the blob cannot fold the branch.
  const opq = useOpaque ? (((sa ^ tkey) & 0xffff) % 251) : 0;
  const isJump = (op) =>
    op === OP.JMP || op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL ||
    op === OP.FORPREP || op === OP.FORLOOP;
  const jumpTarget = (i) => i + 1 + code[i][1];
  const checkTarget = (t, i) => {
    if (!Number.isInteger(t) || t < 0 || t >= n) {
      throw new Error(`cff: jump target out of range at ${i}: ${t}`);
    }
    return t;
  };

  const leaders = new Set([0]);
  for (let i = 0; i < n; i++) {
    const op = code[i][0];
    if (isJump(op)) {
      leaders.add(checkTarget(jumpTarget(i), i));
      if (op !== OP.JMP && i + 1 < n) leaders.add(i + 1);
    }
    if ((op === OP.RETURN || op === OP.JMP) && i + 1 < n) leaders.add(i + 1);
  }
  // Mid-block splitting: promote a few random interior instructions to block
  // leaders (linked by FALL), so the flattened CFG has more states than the
  // original branch structure alone would create.
  if (mode !== 0 && n > 8) {
    const want = Math.min(8, Math.max(1, Math.floor(n / 7)));
    let added = 0, tries = 0;
    while (added < want && tries++ < 64) {
      const p = randInt(rng, 1, n - 1);
      if (!leaders.has(p)) { leaders.add(p); added++; }
    }
  }
  const starts = [...leaders].sort((a, b) => a - b);
  const m = starts.length;
  const blockAt = new Array(n);
  for (let b = 0; b < m; b++) {
    const end = b + 1 < m ? starts[b + 1] : n;
    for (let i = starts[b]; i < end; i++) blockAt[i] = b;
  }

  // Random distinct state tokens across the full 1..65535 space; entry token
  // is block 0's token. Tokens carry no ordering information.
  const usedTok = new Set();
  const nextTok = () => {
    for (;;) {
      const t = randInt(rng, 1, 65535);
      if (!usedTok.has(t)) { usedTok.add(t); return t; }
    }
  };
  const tok = [];
  for (let i = 0; i < m; i++) tok.push(nextTok());
  const blocks = [];

  for (let b = 0; b < m; b++) {
    const st = starts[b];
    const en = b + 1 < m ? starts[b + 1] : n;
    const out = [];
    let term = false;
    for (let i = st; i < en; i++) {
      const [op, a, bi, ci] = code[i];
      const ln = lines[i] ?? 1;
      const last = i === en - 1;
      if (op === OP.JMP) {
        if (!last) throw new Error("cff: JMP mid-block");
        const t = checkTarget(jumpTarget(i), i);
        out.push([OP.BR, tok[blockAt[t]], 0, 0, ln]);
        term = true;
      } else if (op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL) {
        if (!last) throw new Error("cff: branch mid-block");
        const t = checkTarget(jumpTarget(i), i);
        if (i + 1 >= n) throw new Error("cff: branch without fallthrough");
        const targetTok = tok[blockAt[t]];
        const fallTok = tok[blockAt[i + 1]];
        const baseBr =
          op === OP.JMPF ? OP.BRF : op === OP.JMPT ? OP.BRT : OP.BRNIL;
        const brOp = useOpaque
          ? (baseBr === OP.BRF ? OP.BRFO : baseBr === OP.BRT ? OP.BRTO : OP.BRNILO)
          : baseBr;
        out.push([brOp, bi, fallTok, targetTok, ln]);
        term = true;
      } else if (op === OP.FORPREP) {
        if (!last) throw new Error("cff: FORPREP mid-block");
        const t = checkTarget(jumpTarget(i), i);
        if (i + 1 >= n) throw new Error("cff: FORPREP without fallthrough");
        const skipTok = tok[blockAt[t]];
        const bodyTok = tok[blockAt[i + 1]];
        out.push([OP.FORPREPX, bi, bodyTok, skipTok, ln]);
        term = true;
      } else if (op === OP.FORLOOP) {
        if (!last) throw new Error("cff: FORLOOP mid-block");
        const t = checkTarget(jumpTarget(i), i);
        if (i + 1 >= n) throw new Error("cff: FORLOOP without fallthrough");
        const bodyTok = tok[blockAt[t]];
        const exitTok = tok[blockAt[i + 1]];
        out.push([OP.FORLOOPX, bi, exitTok, bodyTok, ln]);
        term = true;
      } else if (op === OP.RETURN) {
        out.push([op, a, bi, ci, ln]);
        term = true;
      } else {
        out.push([op, a, bi, ci, ln]);
      }
    }
    if (!term) {
      const nextTok = b + 1 < m ? tok[b + 1] : tok[0];
      out.push([OP.FALL, nextTok, 0, 0, lines[en - 1] ?? 1]);
    }
    blocks.push(out);
  }

  // Decoy blocks: unreachable from the entry token, with real-looking
  // straight-line bodies and a valid exit edge, so static recovery sees
  // extra states that never resolve to a live path.
  const decoyOpt = opts.decoys;
  const decoyCount = decoyOpt === undefined || decoyOpt === null || decoyOpt < 0
    ? 2 + Math.floor(rng() * 3)
    : decoyOpt;
  for (let d = 0; d < decoyCount; d++) {
    const dt = nextTok();
    const out = [];
    const len = 2 + Math.floor(rng() * 4);
    for (let k = 0; k < len; k++) {
      const r = randInt(rng, 0, Math.max(0, proto.maxReg));
      const r2 = randInt(rng, 0, Math.max(0, proto.maxReg));
      const pick = Math.floor(rng() * 4);
      if (pick === 0) out.push([OP.MOVE, r, r2, 0, 1]);
      else if (pick === 1) out.push([OP.ADD, r, r, r2, 1]);
      else if (pick === 2) out.push([OP.NOT, r, r2, 0, 1]);
      else out.push([OP.LOADBOOL, r, rng() < 0.5 ? 0 : 1, 0, 1]);
    }
    out.push([OP.BR, tok[Math.floor(rng() * m)], 0, 0, 1]);
    blocks.push(out);
    tok.push(dt);
  }
  const total = blocks.length;

  // Shuffle blocks into the final flat instruction stream.
  const perm = shuffled(Array.from({ length: total }, (_, i) => i), rng);
  const flat = [];
  const flatLines = [];
  const bmap = [];
  for (const b of perm) {
    const start = flat.length + 1; // 1-based instruction index
    bmap.push([tok[b], start]);
    for (const ins of blocks[b]) {
      flat.push([ins[0], ins[1], ins[2], ins[3]]);
      flatLines.push(ins[4]);
    }
  }
  return { code: flat, lines: flatLines, entTok: tok[0], bmap, mode, tkey, opq };
}

// Fuse selected adjacent instruction pairs into superopcodes. Runs after the
// build's superop selection and before flattenCode, so the CFF leader map is
// computed on the fused stream. Jump targets inside a fused pair are absent
// by construction (a leader after any jump/branch blocks fusion), so jump
// offsets remap through the per-old-instruction index table.
export function fuseProto(proto, selectedKinds) {
  const code = proto.code || [];
  const n = code.length;
  const lines = proto.lines && proto.lines.length === n ? proto.lines : code.map(() => 1);
  if (n < 2 || selectedKinds.length === 0) {
    for (const ch of proto.protos || []) fuseProto(ch, selectedKinds);
    return 0;
  }
  const isJump = (op) =>
    op === OP.JMP || op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL ||
    op === OP.FORPREP || op === OP.FORLOOP;
  const targets = code.map((ins, i) => (isJump(ins[0]) ? i + 1 + ins[1] : -1));
  const leader = new Array(n).fill(false);
  leader[0] = true;
  for (let i = 0; i < n; i++) {
    const op = code[i][0];
    if (isJump(op)) {
      const t = targets[i];
      if (t >= 0 && t < n) leader[t] = true;
      if (op !== OP.JMP && i + 1 < n) leader[i + 1] = true;
    }
    if ((op === OP.RETURN || op === OP.JMP) && i + 1 < n) leader[i + 1] = true;
  }
  const sel = new Set(selectedKinds);
  const match = (i) => {
    const [o1, a1, b1, c1] = code[i];
    const [o2, a2, b2, c2] = code[i + 1];
    if (sel.has(0) && o1 === OP.GETGLOBAL && o2 === OP.GETFIELD &&
        a2 === a1 && b2 === a1) {
      return [SUPER_BASE + 0, a1, b1, c2];
    }
    if (sel.has(1) && o1 === OP.GETUPVAL && o2 === OP.GETFIELD &&
        a2 === a1 && b2 === a1) {
      return [SUPER_BASE + 1, a1, b1, c2];
    }
    if (sel.has(2) && o1 === OP.NEWTABLE && o2 === OP.LOADK &&
        b1 === 0 && c1 === 0) {
      return [SUPER_BASE + 2, a1, a2, b2];
    }
    if (sel.has(3) && o1 === OP.LOADK && o2 === OP.SETINT &&
        c2 === a1 && a1 !== a2 && b2 >= 0 && b2 < 1024) {
      return [SUPER_BASE + 3, a2, b2 * 1024 + a1, b1];
    }
    if (sel.has(4) && o1 === OP.SELF && o2 === OP.CALL &&
        a2 === a1 && b2 === 1 && (c2 === 0 || c2 === 1) && b1 === a1 + 1 &&
        a1 + 1 < (proto.maxReg || 250)) {
      return [SUPER_BASE + 4, a1, c1, c2];
    }
    return null;
  };
  const out = [];
  const outLines = [];
  const map = new Array(n).fill(-1);
  let fused = 0;
  for (let i = 0; i < n; ) {
    const m = i + 1 < n && !leader[i + 1] ? match(i) : null;
    map[i] = out.length;
    if (m) {
      out.push(m);
      outLines.push(lines[i] ?? 1);
      map[i + 1] = out.length - 1;
      i += 2;
      fused++;
    } else {
      out.push(code[i].slice());
      outLines.push(lines[i] ?? 1);
      i += 1;
    }
  }
  // Relocate caller jumps through the old -> new index map.
  for (let j = 0; j < n; j++) {
    if (!isJump(code[j][0])) continue;
    const src = map[j];
    const tgt = map[targets[j]];
    if (src >= 0 && tgt >= 0) out[src][1] = tgt - (src + 1);
  }
  proto.code = out;
  proto.lines = outLines;
  let total = fused;
  for (const ch of proto.protos || []) total += fuseProto(ch, selectedKinds);
  return total;
}

function encodeProto(proto, ids, rng, a0, b0, p, canon, opts = {}) {
  const b = new Bytes();
  const baseOps = OPNAMES.length;
  const selectedKinds = opts.selectedKinds || [];
  const superCids = opts.superCids || [];
  const nOps = baseOps + selectedKinds.length;
  const stringSplit = !!opts.stringSplit;
  const debugLines = opts.debugLines !== false;
  const maskConstants = opts.maskConstants !== false;
  const opSlot = (op) =>
    op >= SUPER_BASE ? baseOps + selectedKinds.indexOf(op - SUPER_BASE) : op;

  // String constants use a second cipher stream seeded from the block keys,
  // so even a fully decrypted prototype block still holds no plaintext strings.
  let tsa = (a0 ^ 0x5a5a) % 65536;
  let tsb = (b0 ^ 0xa5a5) % 65536;
  const encStrBytes = (bytes) => {
    b.uvar(bytes.length);
    for (let i = 0; i < bytes.length; i++) {
      tsa = (tsa * p.a1 + p.c1) % 65536;
      tsb = (tsb * p.a2 + p.c2) % 65536;
      const k = ((tsa >> 8) ^ (tsb >> 8)) & 0xff;
      b.a.push(bytes[i] ^ k);
    }
  };
  const encStr = (s) => encStrBytes(Buffer.from(s, "utf8"));

  // Instruction operands are zigzag-varint encoded and XOR-masked with a
  // rolling 16-bit stream. The runtime unmasks once when loading the proto,
  // so the interpreter pays nothing for it.
  let ma = (a0 ^ 0x3c3c) % 65536;
  let mb = (b0 ^ 0xc3c3) % 65536;
  const encOp = (v) => {
    ma = (ma * p.a1 + p.c1) % 65536;
    mb = (mb * p.a2 + p.c2) % 65536;
    const mask = (ma ^ mb) & 0xffff;
    const u = v >= 0 ? v * 2 : -v * 2 - 1;
    const lo = u % 65536;
    b.uvar(u - lo + (lo ^ mask));
  };

  // Fresh opcode permutation for this prototype: perm[old] = new,
  // map[new] = canonical random id (the runtime reads map[byte] to get the
  // opcode value it compares against its own randomized locals).
  const perm = shuffled(
    Array.from({ length: nOps }, (_, i) => i),
    rng,
  );
  const map = new Array(nOps);
  perm.forEach((newId, oldId) => {
    map[newId] = oldId < baseOps
      ? canon[oldId]
      : superCids[selectedKinds[oldId - baseOps]];
  });

  const nk = proto.k.length;
  const order = shuffled(
    Array.from({ length: nk }, (_, i) => i),
    rng,
  );
  const kPerm = new Array(nk);
  order.forEach((oldIdx, newIdx) => {
    kPerm[oldIdx] = newIdx;
  });

  // Flat-mode capable: no child closure captures one of this proto's locals,
  // so registers can hold plain values instead of heap cells.
  const isFlat = !proto.protos.some(
    (child) => Array.isArray(child.upvals) && child.upvals.some((u) => u[0] === 0),
  );

  const fx = flattenCode(proto, rng, {
    cff: opts.cff,
    decoys: opts.decoys,
    sa: opts.sa,
    opaqueBranches: opts.opaqueBranches,
  });
  const tkey = fx.tkey || 0;
  const wireTok = (t) => (tkey ? (t ^ tkey) & 0xffff : t);

  b.uvar(proto.params);
  b.u8((proto.vararg ? 1 : 0) | (isFlat ? 2 : 0));
  b.uvar(proto.maxReg);
  // Per-proto dispatch mode: 0 = straight linear code, 1 = flattened with
  // plain token map, 2 = flattened with XOR-encoded token operands/map keys.
  b.u8(fx.mode);

  // Canonical ids are randomized per build (0..4095), so the map entries are
  // varints rather than bytes. Superopcode entries follow the base table and
  // carry their own per-build ids.
  b.uvar(nOps);
  for (let i = 0; i < nOps; i++) b.uvar(map[i]);

  // Token operand slots per pseudo-op (a/b/c slots that carry state tokens).
  const tokSlots = (op) => {
    if (op === OP.BR || op === OP.FALL) return [1];
    if (op === OP.BRF || op === OP.BRT || op === OP.BRNIL ||
        op === OP.BRFO || op === OP.BRTO || op === OP.BRNILO ||
        op === OP.FORPREPX || op === OP.FORLOOPX) return [2, 3];
    return null;
  };

  b.uvar(fx.code.length);
  let prevLine = 1;
  for (let fi = 0; fi < fx.code.length; fi++) {
    const raw = fx.code[fi];
    const op = raw[0];
    const ins = [op, raw[1], raw[2] ?? 0, raw[3] ?? 0];
    if (op >= SUPER_BASE) {
      const kind = SUPER_KINDS[op - SUPER_BASE];
      for (const slot of kind.kSlots) ins[slot] = kPerm[ins[slot]];
    } else {
      const kSlot = K_OPERAND.get(op);
      if (kSlot !== undefined) ins[kSlot] = kPerm[ins[kSlot]];
    }
    if (op === OP.CLOSURE) {
      // child index in proto.protos → global proto id - 1
      const child = proto.protos[raw[2]];
      ins[2] = ids.get(child) - 1;
    }
    const ts = tkey ? tokSlots(op) : null;
    if (ts) for (const slot of ts) ins[slot] = wireTok(ins[slot]);
    b.u8(perm[opSlot(op)]);
    encOp(ins[1]);
    encOp(ins[2]);
    encOp(ins[3]);
    // Source-line delta: lets the runtime map a faulting instruction back to
    // the original script line without exposing a plaintext line table.
    const ln = debugLines ? (fx.lines[fi] ?? prevLine) : 1;
    encOp(ln - prevLine);
    prevLine = ln;
  }

  if (fx.mode !== 0) {
    // Flattening metadata: per-proto key (mode 2), entry token, token→index map.
    if (fx.mode === 2) encOp(tkey);
    encOp(wireTok(fx.entTok));
    encOp(fx.bmap.length);
    for (const [tk, ix] of fx.bmap) {
      encOp(wireTok(tk));
      encOp(ix);
    }
  }
  // Opaque branch predicate constant (only meaningful for BRFO/BRTO/BRNILO).
  encOp(fx.opq || 0);

  b.uvar(nk);
  for (const oldIdx of order) {
    const v = proto.k[oldIdx];
    if (typeof v === "string") {
      const bytes = Buffer.from(v, "utf8");
      if (stringSplit && bytes.length >= 8) {
        // Split long strings into short encrypted chunks (tag 7), each with
        // its own length prefix; the loader concatenates them at load time.
        b.u8(7);
        const parts = [];
        let off = 0;
        while (off < bytes.length) {
          const step = randInt(rng, 3, 7);
          parts.push(bytes.subarray(off, Math.min(bytes.length, off + step)));
          off += step;
        }
        b.uvar(parts.length);
        for (const part of parts) encStrBytes(part);
      } else {
        b.u8(3);
        encStrBytes(bytes);
      }
    } else if (typeof v === "number") {
      if (Number.isNaN(v)) b.u8(6);
      else if (v === Infinity) b.u8(4);
      else if (v === -Infinity) b.u8(5);
      else if (Number.isInteger(v) && Math.abs(v) <= Number.MAX_SAFE_INTEGER) {
        if (maskConstants && Math.abs(v) <= 4503599627370495) {
          b.u8(8);
          encOp(v);
        } else {
          b.u8(1);
          encStr(String(v));
        }
      } else {
        if (maskConstants) {
          const dv = new DataView(new ArrayBuffer(8));
          dv.setFloat64(0, v, true);
          b.u8(9);
          encOp(dv.getUint32(4, true));
          encOp(dv.getUint32(0, true));
        } else {
          b.u8(2);
          encStr(String(v));
        }
      }
    } else {
      throw new Error(`encode: unsupported constant ${typeof v}`);
    }
  }

  b.uvar(proto.upvals.length);
  for (const u of proto.upvals) {
    b.u8(u[0]);
    b.uvar(u[1]);
  }

  return b.a;
}

/* ── base64 with a shuffled alphabet, junk chars ignored by the decoder ───── */

function toBase64(bytes, alphabet) {
  const out = [];
  for (let i = 0; i < bytes.length; i += 3) {
    const b0 = bytes[i];
    const b1 = i + 1 < bytes.length ? bytes[i + 1] : 0;
    const b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
    const n = (b0 << 16) | (b1 << 8) | b2;
    out.push(alphabet[(n >> 18) & 63]);
    out.push(alphabet[(n >> 12) & 63]);
    if (i + 1 < bytes.length) out.push(alphabet[(n >> 6) & 63]);
    if (i + 2 < bytes.length) out.push(alphabet[n & 63]);
  }
  return out.join("");
}

/* ── runtime identifier mangling ──────────────────────────────────────────── */

const RESERVED = new Set([
  "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
  "if", "in", "local", "nil", "not", "or", "repeat", "return", "then", "true",
  "until", "while", "goto",
  "print", "pairs", "ipairs", "next", "type", "tostring", "tonumber", "error",
  "pcall", "xpcall", "select", "setmetatable", "getmetatable", "rawget",
  "rawset", "rawequal", "rawlen", "load", "loadstring", "getfenv", "setfenv",
  "require", "table", "string", "math", "os", "io", "coroutine", "debug",
  "bit32", "utf8", "assert", "unpack", "collectgarbage", "newproxy",
  "_G", "_ENV", "_VERSION", "self",
]);

function mangleRuntime(code, rng) {
  // Collect only identifiers the runtime itself declares (never fields like
  // `__mt.__iter`, which live in the Lua string/key namespace).
  const names = [...new Set(code.match(/__[A-Za-z_][A-Za-z0-9_]*/g) || [])].filter(
    (n) => n !== "__iter" && n !== "__index" && n !== "__call" && n !== "__newindex",
  );
  const map = new Map();
  const used = new Set(RESERVED);
  const letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
  const alnum = letters + "0123456789";
  for (const name of names) {
    let out;
    do {
      const len = randInt(rng, 5, 8);
      out = "_";
      for (let i = 0; i < len; i++) {
        out += i === 0 ? letters[Math.floor(rng() * letters.length)] : alnum[Math.floor(rng() * alnum.length)];
      }
    } while (used.has(out));
    used.add(out);
    map.set(name, out);
  }

  // Token-aware rewrite: skip comments and `.field` / `:method` names so only
  // real local identifiers change; short string literals are re-emitted as
  // decimal escapes so no runtime message or global name is greppable.
  let out = "";
  let i = 0;
  const n = code.length;
  const idRe = /[A-Za-z_][A-Za-z0-9_]*/y;
  const escapeString = (lit) => {
    // `lit` is the decoded content between the quotes.
    const bytes = Buffer.from(lit, "utf8");
    let s = '"';
    for (const byte of bytes) s += "\\" + String(byte).padStart(3, "0");
    return s + '"';
  };
  const decodeLiteral = (raw) => {
    let val = "";
    for (let j = 0; j < raw.length; j++) {
      const c = raw[j];
      if (c !== "\\") { val += c; continue; }
      const e = raw[++j];
      if (e === "n") val += "\n";
      else if (e === "t") val += "\t";
      else if (e === "r") val += "\r";
      else if (e === "a") val += "\x07";
      else if (e === "b") val += "\b";
      else if (e === "f") val += "\f";
      else if (e === "v") val += "\v";
      else if (e === "\\") val += "\\";
      else if (e === '"') val += '"';
      else if (e === "'") val += "'";
      else if (e === "\n") val += "\n";
      else if (e === "x") { val += String.fromCharCode(parseInt(raw.slice(j + 1, j + 3), 16)); j += 2; }
      else if (e >= "0" && e <= "9") {
        let d = e;
        for (let k = 0; k < 2 && raw[j + 1] >= "0" && raw[j + 1] <= "9"; k++) d += raw[++j];
        val += String.fromCharCode(Number(d));
      } else val += e;
    }
    return val;
  };
  while (i < n) {
    const ch = code[i];
    // comments: stripped from the emitted runtime
    if (ch === "-" && code[i + 1] === "-") {
      const long = code.slice(i).match(/^--\[(=*)\[/);
      if (long) {
        const close = "]" + long[1] + "]";
        const end = code.indexOf(close, i + long[0].length);
        const stop = end < 0 ? n : end + close.length;
        out += " ";
        i = stop;
      } else {
        const end = code.indexOf("\n", i);
        const stop = end < 0 ? n : end;
        out += "\n";
        i = stop;
      }
      continue;
    }
    // strings
    if (ch === '"' || ch === "'") {
      let j = i + 1;
      while (j < n) {
        if (code[j] === "\\") { j += 2; continue; }
        if (code[j] === ch) { j++; break; }
        j++;
      }
      const raw = code.slice(i + 1, j - 1);
      // Runtime literals get escaped; data chunks in the header (long random
      // alphabet runs) stay as-is — escaping them would quadruple the output.
      if (raw.length <= 40 || raw.includes(" ")) out += escapeString(decodeLiteral(raw));
      else out += code.slice(i, j);
      i = j;
      continue;
    }
    if (ch === "[") {
      const long = code.slice(i).match(/^\[(=*)\[/);
      if (long) {
        const close = "]" + long[1] + "]";
        const end = code.indexOf(close, i + long[0].length);
        const stop = end < 0 ? n : end + close.length;
        out += code.slice(i, stop);
        i = stop;
        continue;
      }
    }
    // identifiers
    idRe.lastIndex = i;
    const m = idRe.exec(code);
    if (m) {
      const word = m[0];
      let k = i - 1;
      while (k >= 0 && (code[k] === " " || code[k] === "\t")) k--;
      let isField = false;
      if (k >= 0 && code[k] === ".") {
        // `..` / `...` are concat/vararg, not a field access.
        isField = code[k - 1] !== "." && code[k - 1] !== ":";
      } else if (k >= 0 && code[k] === ":") {
        isField = code[k - 1] !== ":"; // `::` is a label
      }
      out += map.has(word) && !isField ? map.get(word) : word;
      i += word.length;
      continue;
    }
    out += ch;
    i++;
  }
  return out;
}

/* ── public entry ─────────────────────────────────────────────────────────── */

/** @param {object} root compiled proto from compiler.mjs */
function cloneProto(p) {
  return {
    params: p.params,
    vararg: p.vararg,
    maxReg: p.maxReg,
    code: p.code.map((ins) => ins.slice()),
    lines: p.lines ? p.lines.slice() : p.code.map(() => 1),
    k: p.k.slice(),
    upvals: p.upvals.map((u) => u.slice()),
    protos: (p.protos || []).map(cloneProto),
  };
}

export function seal(root, opts = {}) {
  const rng = makeRng(opts.seed ?? (Math.random() * 0xffffffff) >>> 0);
  const nBaseOps = OPNAMES.length;
  const cff = opts.cff ?? "map";
  if (!["none", "map", "encoded", "mixed"].includes(cff)) {
    throw new Error(`encode: unknown cff mode '${cff}'`);
  }
  const decoys = opts.decoys ?? -1;
  const stringSplit = !!opts.stringSplit;
  const debugLines = opts.debugLines !== false;
  const maskConstants = opts.maskConstants !== false;
  const opaqueBranches = opts.opaqueBranches !== false;
  const superops = opts.superops !== false;

  const selectedKinds = [];
  if (superops) {
    const count = Number.isInteger(opts.superopCount)
      ? Math.max(0, Math.min(SUPER_KINDS.length, opts.superopCount))
      : 2 + Math.floor(rng() * (SUPER_KINDS.length - 1));
    selectedKinds.push(
      ...shuffled(SUPER_KINDS.map((_, i) => i), rng).slice(0, count),
    );
    selectedKinds.sort((a, b) => a - b);
  }
  const superCids = new Array(SUPER_KINDS.length).fill(0);
  if (selectedKinds.length) {
    const pool = shuffled(
      Array.from({ length: 65536 - 4096 }, (_, i) => i + 4096),
      rng,
    );
    for (const kind of selectedKinds) superCids[kind] = pool[kind];
  }
  const tree = selectedKinds.length ? cloneProto(root) : root;
  const { list, ids } = flatten(tree);
  let fusedCount = 0;
  if (selectedKinds.length) {
    for (const p of list) fusedCount += fuseProto(p, selectedKinds);
  }

  // Per-build cipher parameters and key material. Keys: (ia, ib) seed the
  // per-prototype block + string streams, (sa, sb) seed the outer directory,
  // (sca, scc, scs) seed the byte substitution box. Every key is emitted only
  // as three arithmetic shares and rebuilt at boot.
  const params = makeCipherParams(rng);
  const ia = randInt(rng, 1, 65535);
  const ib = randInt(rng, 1, 65535);
  const sa = randInt(rng, 1, 65535);
  const sb = randInt(rng, 1, 65535);
  const sca = randInt(rng, 1, 16383) * 4 + 1;
  const scc = randInt(rng, 1, 32767) * 2 + 1;
  const scs = randInt(rng, 1, 65535);
  const sbox = makeSbox(sca, scc, scs);
  const protoOpts = {
    cff, decoys, stringSplit, debugLines, maskConstants, opaqueBranches, sa,
    selectedKinds, superCids,
  };

  // Random canonical opcode ids: every runtime local `__MOVE ... __NEK` gets a
  // unique random number so the emitted code never exposes opcode semantics.
  const canon = shuffled(
    Array.from({ length: 4096 }, (_, i) => i),
    rng,
  ).slice(0, nBaseOps);

  const blocks = list.map((p, idx) => {
    const a0 = (ia + idx * 40503) % 65536;
    const b0 = (ib + idx * 22441) % 65536;
    return encodeProto(p, ids, rng, a0, b0, params, canon, protoOpts);
  });

  // Directory: [count] { [len][encrypted block] }...
  const payload = new Bytes();
  payload.uvar(blocks.length);
  for (let i = 0; i < blocks.length; i++) {
    const a0 = (ia + i * 40503) % 65536;
    const b0 = (ib + i * 22441) % 65536;
    const enc = cipherBytes(blocks[i], a0, b0, params, sbox);
    payload.uvar(enc.length);
    for (const byte of enc) payload.u8(byte);
  }

  const checksum = adler32(payload.a);
  const xored = cipherBytes(payload.a, sa, sb, params, sbox);
  const alphabet = shuffled(B64.split(""), rng).join("");
  const blob = toBase64(xored, alphabet);

  // Random chunking + shuffled reassembly order. Junk punctuation is sprinkled
  // into every chunk; the runtime's base64 decoder ignores unknown characters.
  const chunks = [];
  const JUNK = "!#$%&()*,.:;<=>?@[]^_`{|}~-";
  let pos = 0;
  while (pos < blob.length) {
    const len = randInt(rng, 37, 113);
    let piece = blob.slice(pos, pos + len);
    pos += len;
    let noisy = "";
    for (const c of piece) {
      noisy += c;
      if (rng() < 0.08) noisy += JUNK[Math.floor(rng() * JUNK.length)];
    }
    piece = noisy;
    chunks.push(piece);
  }
  const order = shuffled(
    Array.from({ length: chunks.length }, (_, i) => i + 1),
    rng,
  );
  // Runtime reads CHUNKS[ORDER[i]] in sequence, so store chunk i at slot ORDER[i].
  const stored = new Array(chunks.length);
  for (let i = 0; i < chunks.length; i++) stored[order[i] - 1] = chunks[i];

  // Header meta blob (container v2): everything the runtime needs to start
  // lives in one byte string, decoded by __META at the top of runtime.lua:
  //   [magic "ASTR"][version 2][flags u8][buildId 16 bytes]
  //   [64 alphabet bytes][order: uvar count + uvars][kd: 33 x u16 LE]
  //   [checksum uvar][payload length uvar][canon: nOps uvars]
  const buildId = [];
  for (let i = 0; i < 16; i++) buildId.push(Math.floor(rng() * 256));
  const metaFlags = (cff !== "none" ? 1 : 0) | (stringSplit ? 2 : 0) | (debugLines ? 4 : 0);
  const meta = [];
  for (const byte of [0x41, 0x53, 0x54, 0x52, 2, metaFlags, ...buildId]) meta.push(byte);
  const metaU = (v) => {
    let x = v;
    do {
      let chunk = x % 128;
      x = Math.floor(x / 128);
      if (x > 0) chunk |= 128;
      meta.push(chunk);
    } while (x > 0);
  };
  for (const ch of alphabet) meta.push(ch.charCodeAt(0));
  metaU(order.length);
  for (const v of order) metaU(v);
  const secrets = [ia, ib, sa, sb, params.a1, params.c1, params.a2, params.c2, sca, scc, scs];
  const kd = secrets.flatMap((v) => keyShares(v, rng));
  for (const v of kd) {
    meta.push(v & 0xff, (v >> 8) & 0xff);
  }
  metaU(checksum);
  metaU(payload.a.length);
  for (const v of canon) metaU(v);
  // Superopcode selection: [count]{[kind][canonical id]}...
  metaU(selectedKinds.length);
  for (const kind of selectedKinds) metaU(kind);
  for (const kind of selectedKinds) metaU(superCids[kind]);
  // Source name for debug line mapping (error messages, tracebacks).
  const sourceName = String(opts.source || "chunk");
  const srcBytes = Buffer.from(sourceName, "utf8");
  metaU(srcBytes.length);
  for (const byte of srcBytes) meta.push(byte);
  // Periodic anti-debug/anti-hook re-check interval: explicit override or
  // randomized per build.
  const guardPeriod = opts.guardPeriod != null
    ? opts.guardPeriod
    : 250000 + Math.floor(rng() * 750000);
  metaU(guardPeriod);
  const metaLit = '"' + meta.map((b) => "\\" + String(b).padStart(3, "0")).join("") + '"';

  const header = [];
  header.push(`local __META = ${metaLit}`);
  header.push("local __CHUNKS = {");
  for (const c of stored) header.push(`"${c}",`);
  header.push("}");
  header.push("");

  const code = mangleRuntime(header.join("\n") + RUNTIME, rng);
  return {
    code,
    stats: {
      protos: list.length,
      payloadBytes: payload.a.length,
      blobChars: blob.length,
      codeChars: code.length,
      opcodes: nBaseOps,
      superops: selectedKinds.length,
      superopKinds: selectedKinds.map((k) => SUPER_KINDS[k].name),
      fused: fusedCount,
      opaqueBranches: opaqueBranches && cff !== "none",
      maskConstants,
      chunks: chunks.length,
      containerVersion: 2,
      buildId: buildId.map((b) => b.toString(16).padStart(2, "0")).join(""),
      cff,
      stringSplit,
      debugLines,
    },
  };
}
