// Behaviour-preserving bytecode optimizer.
//
// Passes (per prototype, children first, iterated to a fixed point):
//   1. forward constant-propagation dataflow on the stay-on-constants
//      instructions (MOVE/LOADK/LOADNIL/LOADBOOL/NOT), with folding of
//      arithmetic, unary minus, `not`, comparisons and constant branches;
//      values flow across blocks that contain no side-effecting opcode, and
//      are killed at every instruction that can call a metamethod, closure or
//      error handler;
//   2. liveness-based dead-code elimination of pure writes (MOVE/LOADK/
//      LOADNIL/LOADBOOL/NOT). Cell-mode prototypes (whose locals can be
//      captured by closures) are treated conservatively: any side-effecting
//      instruction reads and writes every register;
//   3. jump threading through unconditional JMP chains;
//   4. unreachable-instruction elimination, pure-op removal, JMP-to-next
//      compaction and relative-offset recomputation;
//   5. leaf-function inlining: a local function bound by a single CLOSURE in
//      a prototype, with no upvalues, no nested prototypes, no varargs and
//      fixed-arity calls/returns, is inlined at fixed-shape CALL sites into a
//      fresh register frame above maxReg.

import { OP } from "./ops.mjs";

const JUMPS = new Set([OP.JMP, OP.JMPF, OP.JMPT, OP.JMPNIL, OP.FORPREP, OP.FORLOOP]);
const MAX_REGS = 250;

const ARITH_REGS = new Set([
  OP.ADD, OP.SUB, OP.MUL, OP.DIV, OP.IDIV, OP.MOD, OP.POW,
]);
const ARITH_K = new Set([
  OP.ADDK, OP.SUBK, OP.MULK, OP.DIVK, OP.IDIVK, OP.MODK, OP.POWK,
]);
const CMP_REGS = new Set([OP.EQ, OP.NE, OP.LT, OP.LE, OP.GT, OP.GE]);
const CMP_K = new Set([OP.EQK, OP.NEK, OP.LTK, OP.LEK, OP.GTK, OP.GEK]);
const REG3 = new Set([
  OP.CONCAT, OP.BAND, OP.BOR, OP.BXOR, OP.SHL, OP.SHR,
  ...ARITH_REGS, ...CMP_REGS,
]);
const K_OPS = new Set([...ARITH_K, ...CMP_K]);

function finite(v) {
  return typeof v === "number" && Number.isFinite(v);
}

function truthy(c) {
  if (!c) return false;
  if (c.t === "bool") return c.v;
  if (c.t === "nil") return false;
  return true;
}

function addK(proto, v) {
  const k = proto.k;
  for (let i = 0; i < k.length; i++) {
    if (typeof k[i] === "number" && Object.is(k[i], v)) return i;
  }
  k.push(v);
  return k.length - 1;
}

function internK(proto, v) {
  if (typeof v === "number" && Number.isNaN(v)) {
    for (let i = 0; i < proto.k.length; i++) {
      if (typeof proto.k[i] === "number" && Number.isNaN(proto.k[i])) return i;
    }
    proto.k.push(v);
    return proto.k.length - 1;
  }
  for (let i = 0; i < proto.k.length; i++) {
    if (typeof proto.k[i] === typeof v &&
        (Object.is(proto.k[i], v) || proto.k[i] === v)) return i;
  }
  proto.k.push(v);
  return proto.k.length - 1;
}

function constOfK(k) {
  if (typeof k === "number") return finite(k) ? { t: "num", v: k } : null;
  if (typeof k === "string") return { t: "str", v: k };
  if (typeof k === "boolean") return { t: "bool", v: k };
  if (k === null || k === undefined) return { t: "nil" };
  return null;
}

// Lua arithmetic semantics on finite numbers: `%` is floored, `//` floors.
function arith(op, a, b) {
  switch (op) {
    case OP.ADD: case OP.ADDK: return a + b;
    case OP.SUB: case OP.SUBK: return a - b;
    case OP.MUL: case OP.MULK: return a * b;
    case OP.DIV: case OP.DIVK: return a / b;
    case OP.IDIV: case OP.IDIVK: return Math.floor(a / b);
    case OP.MOD: case OP.MODK: return b === 0 ? NaN : a - Math.floor(a / b) * b;
    case OP.POW: case OP.POWK: return Math.pow(a, b);
    default: return undefined;
  }
}

// Returns true/false when the comparison is fully determined without any
// metamethod, or null when it must be left to runtime.
function cmpConst(op, l, r) {
  const num = l.t === "num" && r.t === "num";
  const str = l.t === "str" && r.t === "str";
  switch (op) {
    case OP.EQ: case OP.EQK: return l.t === r.t && "v" in r ? l.v === r.v : l.t === r.t;
    case OP.NE: case OP.NEK: return l.t === r.t && "v" in r ? l.v !== r.v : l.t !== r.t;
    case OP.LT: case OP.LTK: return num || str ? l.v < r.v : null;
    case OP.LE: case OP.LEK: return num || str ? l.v <= r.v : null;
    case OP.GT: case OP.GTK: return num || str ? l.v > r.v : null;
    case OP.GE: case OP.GEK: return num || str ? l.v >= r.v : null;
    default: return null;
  }
}

function decodeTargets(code) {
  return code.map((ins, i) => (JUMPS.has(ins[0]) ? i + 1 + ins[1] : -1));
}

/* ── constant-propagation dataflow ───────────────────────────────────────── */

function sameConst(a, b) {
  if (a === b) return true;
  if (!a || !b) return false;
  if (a.t !== b.t) return false;
  if (a.t === "nil") return true;
  return Object.is(a.v, b.v);
}

function cloneState(st) {
  return st ? st.slice() : null;
}

function clearState(st) {
  for (let i = 0; i < st.length; i++) st[i] = null;
}

// Meet: null = UNKNOWN (absorbing), identical constants survive, anything
// else becomes UNKNOWN. The state itself being null means "not yet reached".
function mergeState(dst, src) {
  if (!dst) return src.slice();
  const out = dst.slice();
  for (let i = 0; i < out.length; i++) {
    if (out[i] === null) continue;
    if (src[i] === null) out[i] = null;
    else if (!sameConst(out[i], src[i])) out[i] = null;
  }
  return out;
}

function statesEqual(a, b) {
  if (a === b) return true;
  if (!a || !b) return false;
  for (let i = 0; i < a.length; i++) if (!sameConst(a[i], b[i])) return false;
  return true;
}

// Apply one instruction to the abstract state. Returns true when the
// instruction was rewritten (constant branch or folded op).
function transferInstr(proto, code, targets, i, st, removable, rewrite) {
  const ins = code[i];
  const op = ins[0];
  const a = ins[1], b = ins[2], c = ins[3];
  const maxReg = st.length;
  let rewrote = false;

  if (op === OP.MOVE) {
    st[a] = st[b] ? { ...st[b] } : null;
    return false;
  }
  if (op === OP.LOADK) {
    st[a] = constOfK(proto.k[b]);
    return false;
  }
  if (op === OP.LOADNIL) {
    const count = Math.max(1, b);
    for (let j = 0; j < count && a + j < maxReg; j++) st[a + j] = { t: "nil" };
    return false;
  }
  if (op === OP.LOADBOOL) {
    st[a] = { t: "bool", v: b !== 0 };
    return false;
  }
  if (op === OP.NOT) {
    if (st[b]) {
      const v = !truthy(st[b]);
      if (rewrite) { code[i] = [OP.LOADBOOL, a, v ? 1 : 0, 0]; rewrote = true; }
      st[a] = { t: "bool", v };
    } else {
      st[a] = null;
    }
    return rewrote;
  }
  if (op === OP.UNM) {
    if (st[b] && st[b].t === "num") {
      const v = -st[b].v;
      if (finite(v)) {
        if (rewrite) code[i] = [OP.LOADK, a, addK(proto, v), 0];
        st[a] = { t: "num", v };
        return !!rewrite;
      }
    }
    clearState(st);
    return false;
  }
  if (REG3.has(op)) {
    const l = st[b], r = st[c];
    if (l && r && l.t === "num" && r.t === "num") {
      const v = arith(op, l.v, r.v);
      if (finite(v)) {
        if (rewrite) code[i] = [OP.LOADK, a, addK(proto, v), 0];
        st[a] = { t: "num", v };
        return !!rewrite;
      }
    }
    clearState(st);
    return false;
  }
  if (K_OPS.has(op)) {
    const l = st[b];
    const r = constOfK(proto.k[c]);
    if (l && r) {
      const v = (CMP_K.has(op) ? cmpConst(op, l, r) : (l.t === "num" && r.t === "num"
        ? arith(op, l.v, r.v) : null));
      if (CMP_K.has(op) && v !== null) {
        if (rewrite) code[i] = [OP.LOADBOOL, a, v ? 1 : 0, 0];
        st[a] = { t: "bool", v };
        return !!rewrite;
      }
      if (!CMP_K.has(op) && v !== null && finite(v)) {
        if (rewrite) code[i] = [OP.LOADK, a, addK(proto, v), 0];
        st[a] = { t: "num", v };
        return !!rewrite;
      }
    }
    clearState(st);
    return false;
  }
  if (CMP_REGS.has(op)) {
    const l = st[b], r = st[c];
    const v = l && r ? cmpConst(op, l, r) : null;
    if (v !== null) {
      if (rewrite) code[i] = [OP.LOADBOOL, a, v ? 1 : 0, 0];
      st[a] = { t: "bool", v };
      return !!rewrite;
    }
    clearState(st);
    return false;
  }
  if (op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL) {
    const cv = st[b];
    if (cv) {
      let taken;
      if (op === OP.JMPF) taken = !truthy(cv);
      else if (op === OP.JMPT) taken = truthy(cv);
      else taken = cv.t === "nil";
      if (rewrite) {
        if (taken) code[i] = [OP.JMP, targets[i] - (i + 1), 0, 0];
        else { removable.add(i); code[i] = [OP.JMP, 0, 0, 0]; }
        rewrote = true;
      }
    }
    return rewrote;
  }
  if (op === OP.JMP) return false;
  if (op === OP.RETURN) { clearState(st); return false; }
  // Everything else can write unknown values, invoke metamethods or call
  // closures that may observe or mutate captured locals: drop all knowledge.
  clearState(st);
  return false;
}

function blockLeaders(code, targets) {
  const n = code.length;
  const leader = new Array(n).fill(false);
  if (n > 0) leader[0] = true;
  for (let i = 0; i < n; i++) {
    const op = code[i][0];
    if (JUMPS.has(op)) {
      const t = targets[i];
      if (t >= 0 && t < n) leader[t] = true;
      if (i + 1 < n) leader[i + 1] = true;
    } else if (op === OP.RETURN && i + 1 < n) {
      leader[i + 1] = true;
      leader[i] = leader[i] || false;
    }
  }
  return leader;
}

function structureBlocks(code, targets) {
  const leader = blockLeaders(code, targets);
  const starts = [];
  for (let i = 0; i < code.length; i++) if (leader[i]) starts.push(i);
  const blockAt = new Array(code.length).fill(0);
  for (let b = 0; b < starts.length; b++) {
    const end = b + 1 < starts.length ? starts[b + 1] : code.length;
    for (let i = starts[b]; i < end; i++) blockAt[i] = b;
  }
  return { starts, blockAt };
}

function foldConstants(proto, removable) {
  const code = proto.code;
  const n = code.length;
  if (n === 0) return 0;
  const maxReg = proto.maxReg;
  const targets = decodeTargets(code);
  const { starts, blockAt } = structureBlocks(code, targets);
  const nb = starts.length;

  const succBlocks = (b) => {
    const end = b + 1 < nb ? starts[b + 1] : n;
    const last = end - 1;
    const op = code[last][0];
    const out = [];
    const addT = (t) => {
      if (t >= 0 && t < n) out.push(blockAt[t]);
    };
    if (op === OP.RETURN) return out;
    if (op === OP.JMP) { addT(targets[last]); return out; }
    if (op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL ||
        op === OP.FORPREP || op === OP.FORLOOP) {
      addT(targets[last]);
      if (last + 1 < n) out.push(blockAt[last + 1]);
      return out;
    }
    if (end < n) out.push(blockAt[end]);
    return out;
  };
  const succ = [];
  for (let b = 0; b < nb; b++) succ.push(succBlocks(b));

  const inStates = new Array(nb).fill(null);
  inStates[0] = new Array(maxReg).fill(null);
  let changed = true;
  let guard = 0;
  while (changed && guard++ < 64) {
    changed = false;
    for (let b = 0; b < nb; b++) {
      if (!inStates[b]) continue;
      const st = inStates[b].slice();
      const end = b + 1 < nb ? starts[b + 1] : n;
      for (let i = starts[b]; i < end; i++) {
        transferInstr(proto, code, targets, i, st, removable, false);
      }
      for (const sb of succ[b]) {
        const merged = mergeState(inStates[sb], st);
        if (!statesEqual(inStates[sb], merged)) {
          inStates[sb] = merged;
          changed = true;
        }
      }
    }
  }

  let folded = 0;
  const seenEdges = new Set();
  for (let b = 0; b < nb; b++) {
    if (!inStates[b]) continue;
    void seenEdges;
    const st = inStates[b].slice();
    const end = b + 1 < nb ? starts[b + 1] : n;
    for (let i = starts[b]; i < end; i++) {
      if (transferInstr(proto, code, targets, i, st, removable, true)) folded++;
    }
  }
  return folded;
}

/* ── liveness dead-code elimination ──────────────────────────────────────── */

function maskRange(lo, hi, maxReg) {
  lo = Math.max(0, lo);
  hi = Math.min(maxReg - 1, hi);
  if (hi < lo) return 0n;
  return ((1n << BigInt(hi - lo + 1)) - 1n) << BigInt(lo);
}

function insEffects(ins, maxReg, flat) {
  const bit = (r) => (Number.isInteger(r) && r >= 0 && r < maxReg ? (1n << BigInt(r)) : 0n);
  const range = (lo, hi) => maskRange(lo, hi, maxReg);
  const [op, a, b, c] = ins;
  const all = range(0, maxReg - 1);
  let def = 0n, use = 0n;
  let pure = false;
  let side = true;
  switch (op) {
    case OP.MOVE: def = bit(a); use = bit(b); pure = true; side = false; break;
    case OP.LOADK: def = bit(a); pure = true; side = false; break;
    case OP.LOADNIL: def = range(a, a + Math.max(1, b) - 1); pure = true; side = false; break;
    case OP.LOADBOOL: def = bit(a); pure = true; side = false; break;
    case OP.NOT: def = bit(a); use = bit(b); pure = true; side = false; break;
    case OP.JMP: side = false; break;
    case OP.JMPF: case OP.JMPT: case OP.JMPNIL: use = bit(b); side = false; break;
    case OP.RETURN:
      use = b < 0 ? range(a, maxReg - 1) : range(a, a + b - 1);
      break;
    case OP.GETGLOBAL: case OP.NEWTABLE: case OP.CLOSURE: def = bit(a); break;
    case OP.SETGLOBAL: case OP.SETUPVAL: use = bit(a); break;
    case OP.GETUPVAL: def = bit(a); break;
    case OP.GETTABLE: def = bit(a); use = bit(b) | bit(c); break;
    case OP.SETTABLE: use = bit(a) | bit(b) | bit(c); break;
    case OP.GETFIELD: def = bit(a); use = bit(b); break;
    case OP.SETFIELD: use = bit(a) | bit(b); break;
    case OP.SETINT: use = bit(a) | bit(c); break;
    case OP.SELF: def = bit(a) | bit(b); use = bit(a); break;
    case OP.SETLIST: use = range(a, maxReg - 1); break;
    case OP.APPEND1: use = bit(a) | bit(b); break;
    case OP.APPENDMULTI: use = range(a, maxReg - 1) | bit(b); break;
    case OP.FORPREP: case OP.FORLOOP: use = range(b, b + 2); break;
    case OP.FORCALL: use = range(a, a + 2); def = range(a + 3, a + 3 + b - 1); break;
    case OP.VARARG:
      def = b < 0 ? range(a, maxReg - 1) : range(a, a + b - 1);
      break;
    case OP.CLOSE: use = a < 0 ? range(0, maxReg - 1) : range(a, maxReg - 1); break;
    case OP.CALL: {
      const argc = b;
      use = bit(a) | (argc < 0 ? range(a + 1, maxReg - 1) : range(a + 1, a + argc));
      if (c < 0) def = range(a, maxReg - 1);
      else if (c > 0) def = range(a, a + c - 1);
      break;
    }
    case OP.CALLU: {
      const argc = (c % 256) - 1;
      const nres = Math.floor(c / 256) - 1;
      use = argc < 0 ? range(a + 1, maxReg - 1) : range(a + 1, a + argc);
      if (nres < 0) def = range(a, maxReg - 1);
      else if (nres > 0) def = range(a, a + nres - 1);
      break;
    }
    default:
      if (REG3.has(op)) { def = bit(a); use = bit(b) | bit(c); }
      else if (K_OPS.has(op)) { def = bit(a); use = bit(b); }
      else if (op === OP.UNM || op === OP.LEN || op === OP.BNOT) { def = bit(a); use = bit(b); }
      else { use = all; }
  }
  if (!flat && !pure && side && op !== OP.JMP && op !== OP.JMPF &&
      op !== OP.JMPT && op !== OP.JMPNIL) {
    // Captured-locals prototype: a closure or metamethod may read/write any
    // register that is represented by a cell. Never kill knowledge here.
    use |= all;
    def = 0n;
  }
  return { def, use, pure };
}

function instructionSucc(code, targets, i) {
  const n = code.length;
  const op = code[i][0];
  if (op === OP.RETURN) return [];
  if (op === OP.JMP) return targets[i] >= 0 && targets[i] < n ? [targets[i]] : [];
  if (op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL ||
      op === OP.FORPREP || op === OP.FORLOOP) {
    const out = [];
    if (targets[i] >= 0 && targets[i] < n) out.push(targets[i]);
    if (i + 1 < n) out.push(i + 1);
    return out;
  }
  return i + 1 < n ? [i + 1] : [];
}

function deadElimination(proto, removable) {
  const code = proto.code;
  const n = code.length;
  if (n === 0) return 0;
  const maxReg = proto.maxReg;
  const flat = !(proto.protos || []).some(
    (child) => Array.isArray(child.upvals) && child.upvals.some((u) => u[0] === 0),
  );
  const targets = decodeTargets(code);
  const effect = code.map((ins) => insEffects(ins, maxReg, flat));
  const succ = code.map((_, i) => instructionSucc(code, targets, i));
  const liveIn = new Array(n).fill(0n);
  let changed = true;
  let guard = 0;
  while (changed) {
    if (++guard > 8192) return 0; // did not converge: refuse to eliminate
    changed = false;
    for (let i = n - 1; i >= 0; i--) {
      let out = 0n;
      for (const s of succ[i]) out |= liveIn[s];
      const v = effect[i].use | (out & ~effect[i].def);
      if (v !== liveIn[i]) { liveIn[i] = v; changed = true; }
    }
  }
  let unmodified = 0;
  const pureOps = new Set([OP.MOVE, OP.LOADK, OP.LOADNIL, OP.LOADBOOL, OP.NOT]);
  for (let i = 0; i < n; i++) {
    if (!pureOps.has(code[i][0])) continue;
    let out = 0n;
    for (const s of succ[i]) out |= liveIn[s];
    if ((effect[i].def & out) === 0n) {
      if (!removable.has(i)) unmodified++;
      removable.add(i);
    }
  }
  return unmodified;
}

/* ── jump threading / compaction ─────────────────────────────────────────── */

function threadJumps(code, targets) {
  let changed = false;
  for (let i = 0; i < code.length; i++) {
    if (code[i][0] !== OP.JMP) continue;
    let t = targets[i];
    let hops = 0;
    while (t >= 0 && t < code.length && code[t][0] === OP.JMP && hops < 128) {
      const nt = t + 1 + code[t][1];
      if (nt === t) break;
      if (nt === t + 1) { /* jump-to-next */ }
      t = nt;
      hops++;
    }
    if (t >= 0 && t < code.length) {
      if (targets[i] !== t) changed = true;
      targets[i] = t;
      const off = t - (i + 1);
      if (code[i][1] !== off) { code[i][1] = off; changed = true; }
    }
  }
  return changed;
}

function compact(proto, extraRemovable) {
  const code = proto.code;
  const lines = proto.lines && proto.lines.length === code.length
    ? proto.lines
    : code.map(() => 1);
  const n = code.length;
  if (n === 0) return { changed: false };
  const targets = decodeTargets(code);
  const drop = new Set(extraRemovable);
  for (let i = 0; i < n; i++) {
    if (code[i][0] === OP.JMP && targets[i] === i + 1) drop.add(i);
  }

  const reach = new Array(n).fill(false);
  const stack = [0];
  while (stack.length) {
    const i = stack.pop();
    if (i < 0 || i >= n || reach[i]) continue;
    reach[i] = true;
    const op = code[i][0];
    if (op === OP.RETURN) continue;
    if (op === OP.JMP) { stack.push(targets[i]); continue; }
    if (op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL ||
        op === OP.FORPREP || op === OP.FORLOOP) {
      stack.push(targets[i]);
      if (i + 1 < n) stack.push(i + 1);
      continue;
    }
    if (i + 1 < n) stack.push(i + 1);
  }

  const keep = new Array(n).fill(false);
  for (let i = 0; i < n; i++) keep[i] = reach[i] && !drop.has(i);

  const map = new Array(n).fill(-1);
  let count = 0;
  for (let i = 0; i < n; i++) if (keep[i]) map[i] = count++;
  const resolve = (i, depth = 0) => {
    if (i < 0 || i >= n || depth > 512) return -1;
    if (map[i] >= 0) return map[i];
    if (i + 1 < n) {
      if (code[i][0] === OP.JMP) return resolve(targets[i], depth + 1);
      return resolve(i + 1, depth + 1);
    }
    return -1;
  };
  for (let i = 0; i < n; i++) {
    if (map[i] < 0) map[i] = resolve(i);
  }

  const newCode = [];
  const newLines = [];
  let changed = false;
  for (let i = 0; i < n; i++) {
    if (!keep[i]) { changed = true; continue; }
    const ins = code[i];
    let out = [ins[0], ins[1], ins[2], ins[3]];
    if (JUMPS.has(out[0])) {
      const t = resolve(targets[i]);
      if (t < 0) return { changed, dead: true };
      out = [out[0], t - (newCode.length + 1), out[2], out[3]];
      if (out[1] !== ins[1]) changed = true;
    }
    newCode.push(out);
    newLines.push(lines[i] ?? 1);
  }
  proto.code = newCode;
  proto.lines = newLines;
  return { changed, dead: false };
}

/* ── leaf-function inlining ──────────────────────────────────────────────── */

const INLINE_SUPPORTED = new Set([
  OP.MOVE, OP.LOADK, OP.LOADNIL, OP.LOADBOOL,
  OP.GETGLOBAL, OP.SETGLOBAL,
  OP.GETTABLE, OP.SETTABLE, OP.GETFIELD, OP.SETFIELD, OP.SETINT, OP.SELF,
  OP.NEWTABLE, OP.APPEND1,
  OP.ADD, OP.SUB, OP.MUL, OP.DIV, OP.IDIV, OP.MOD, OP.POW, OP.CONCAT,
  OP.UNM, OP.NOT, OP.LEN, OP.BNOT, OP.BAND, OP.BOR, OP.BXOR, OP.SHL, OP.SHR,
  OP.EQ, OP.NE, OP.LT, OP.LE, OP.GT, OP.GE,
  OP.ADDK, OP.SUBK, OP.MULK, OP.DIVK, OP.IDIVK, OP.MODK, OP.POWK,
  OP.LTK, OP.LEK, OP.GTK, OP.GEK, OP.EQK, OP.NEK,
  OP.JMP, OP.JMPF, OP.JMPT, OP.JMPNIL,
  OP.CALL, OP.RETURN, OP.FORPREP, OP.FORLOOP, OP.FORCALL,
]);

function inlinable(callee) {
  if (!callee || typeof callee !== "object") return false;
  if (callee.vararg) return false;
  if ((callee.upvals && callee.upvals.length) || (callee.protos && callee.protos.length)) return false;
  if (!Array.isArray(callee.code) || callee.code.length === 0 || callee.code.length > 80) return false;
  if (!Array.isArray(callee.k) || !Array.isArray(callee.lines)) return false;
  if (callee.params > callee.maxReg || callee.maxReg > 40) return false;
  const n = callee.code.length;
  for (let j = 0; j < n; j++) {
    const [op, a, b, c] = callee.code[j];
    void a; void c;
    if (!INLINE_SUPPORTED.has(op)) return false;
    if (op === OP.CALL && (b < 0 || c < 0)) return false;
    if (op === OP.RETURN && b < 0) return false;
    if (JUMPS.has(op)) {
      const tgt = j + 1 + callee.code[j][1];
      if (!Number.isInteger(tgt) || tgt < 0 || tgt > n) return false;
    }
  }
  return true;
}

// Which registers does an instruction write? Used only for unique-definition
// centre analysis of CLOSURE bindings; unknown shapes invalidate everything.
function writesOf(ins, maxReg) {
  const [op, a, b, c] = ins;
  void maxReg;
  switch (op) {
    case OP.MOVE: case OP.LOADK: case OP.LOADBOOL:
    case OP.GETGLOBAL: case OP.GETUPVAL: case OP.GETTABLE: case OP.GETFIELD:
    case OP.NEWTABLE: case OP.UNM: case OP.NOT: case OP.LEN: case OP.BNOT:
    case OP.CLOSURE:
      return [a];
    case OP.SELF: return [a, b];
    case OP.LOADNIL: return Array.from({ length: Math.max(1, b) }, (_, i) => a + i);
    case OP.VARARG:
      if (b < 0) return "all";
      return Array.from({ length: b }, (_, i) => a + i);
    case OP.FORPREP: return [b + 3];
    case OP.FORLOOP: return [b, b + 3];
    case OP.FORCALL:
      return Array.from({ length: Math.max(0, b) + 4 }, (_, i) => a + i);
    case OP.CALL:
      if (c < 0) return "all";
      return Array.from({ length: c }, (_, i) => a + i);
    case OP.CALLU: {
      const nres = Math.floor(c / 256) - 1;
      if (nres < 0) return "all";
      return Array.from({ length: nres }, (_, i) => a + i);
    }
    default:
      if (REG3.has(op) || K_OPS.has(op) || op === OP.UNM || op === OP.NOT ||
          op === OP.LEN || op === OP.BNOT) return [a];
      return [];
  }
}

// Reaching-closure analysis over the CFG. Returns every CALL site whose
// function register provably holds the closure of a known child prototype.
function reachingClosureCalls(proto) {
  const code = proto.code;
  const n = code.length;
  const maxReg = proto.maxReg;
  if (n === 0) return [];
  const targets = decodeTargets(code);
  const leader = blockLeaders(code, targets);
  const starts = [];
  for (let i = 0; i < n; i++) if (leader[i]) starts.push(i);
  const nb = starts.length;
  const blockAt = new Array(n);
  for (let b = 0; b < nb; b++) {
    const end = b + 1 < nb ? starts[b + 1] : n;
    for (let i = starts[b]; i < end; i++) blockAt[i] = b;
  }
  const succBlocks = (b) => {
    const end = b + 1 < nb ? starts[b + 1] : n;
    const last = end - 1;
    const op = code[last][0];
    const out = [];
    const addT = (t) => { if (t >= 0 && t < n) out.push(blockAt[t]); };
    if (op === OP.RETURN) return out;
    if (op === OP.JMP) { addT(targets[last]); return out; }
    if (op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL ||
        op === OP.FORPREP || op === OP.FORLOOP) {
      addT(targets[last]);
      if (last + 1 < n) out.push(blockAt[last + 1]);
      return out;
    }
    if (end < n) out.push(blockAt[end]);
    return out;
  };
  const succ = [];
  for (let b = 0; b < nb; b++) succ.push(succBlocks(b));
  const inSt = new Array(nb).fill(null);
  inSt[0] = new Array(maxReg).fill(-1);
  const invalidate = (st, w) => {
    if (w === "all") { for (let r = 0; r < maxReg; r++) st[r] = -1; return; }
    for (const r of w) if (r >= 0 && r < maxReg) st[r] = -1;
  };
  const step = (st, i, record) => {
    const ins = code[i];
    if (record && ins[0] === OP.CALL && st[ins[1]] >= 0) {
      record(ins[1], i, st[ins[1]]);
    }
    if (ins[0] === OP.CLOSURE) {
      st[ins[1]] = ins[2];
      return;
    }
    if (ins[0] === OP.MOVE) {
      st[ins[1]] = st[ins[2]];
      return;
    }
    invalidate(st, writesOf(ins, maxReg));
  };
  const merge = (dst, src) => {
    if (!dst) return src.slice();
    for (let r = 0; r < maxReg; r++) if (dst[r] !== src[r]) dst[r] = -1;
    return dst;
  };
  const eq = (a, b) => {
    if (!a || !b) return a === b;
    for (let r = 0; r < maxReg; r++) if (a[r] !== b[r]) return false;
    return true;
  };
  for (let iter = 0; iter < 64; iter++) {
    let changed = false;
    for (let b = 0; b < nb; b++) {
      if (!inSt[b]) continue;
      const st = inSt[b].slice();
      const end = b + 1 < nb ? starts[b + 1] : n;
      for (let i = starts[b]; i < end; i++) step(st, i, false);
      for (const sb of succ[b]) {
        const merged = merge(inSt[sb], st);
        if (!eq(inSt[sb], merged)) { inSt[sb] = merged; changed = true; }
      }
    }
    if (!changed) break;
  }
  const calls = [];
  for (let b = 0; b < nb; b++) {
    if (!inSt[b]) continue;
    const st = inSt[b].slice();
    const end = b + 1 < nb ? starts[b + 1] : n;
    for (let i = starts[b]; i < end; i++) {
      step(st, i, (reg, idx, child) => {
        if (idx === i) calls.push({ i, childIdx: child });
      });
    }
  }
  return calls;
}

function inlineOne(proto, callIdx, callIns, childIdx, base) {
  const callee = proto.protos[childIdx];
  const code = proto.code;
  const oldLines = proto.lines && proto.lines.length === code.length
    ? proto.lines
    : code.map(() => 1);
  const nc = callee.code;
  const n = nc.length;
  const [callOp, callA, argc, nres] = callIns;
  void callOp;
  const seq = [];
  const seqLines = [];
  const patches = [];
  const pos = new Array(n).fill(-1);
  const emit = (ins, ln) => { seq.push(ins); seqLines.push(ln); return seq.length - 1; };
  const mapK = (idx) => {
    if (!Number.isInteger(idx) || idx < 0 || idx >= callee.k.length) {
      throw new Error(`optimize: inline k index ${idx} out of range`);
    }
    return internK(proto, callee.k[idx]);
  };
  const firstLine = callee.lines[0] ?? 1;

  // Parameters land in the new frame; missing arguments become nil.
  for (let p = 0; p < callee.params; p++) {
    if (p < argc) emit([OP.MOVE, base + p, callA + 1 + p, 0], firstLine);
    else emit([OP.LOADNIL, base + p, 1, 0], firstLine);
  }

  for (let j = 0; j < n; j++) {
    pos[j] = seq.length;
    const [op, a, b, c] = nc[j];
    const ln = callee.lines[j] ?? 1;
    if (op === OP.RETURN) {
      const nret = Math.max(0, Math.min(b, nres));
      for (let k = 0; k < nres; k++) {
        if (k < nret) emit([OP.MOVE, callA + k, base + a + k, 0], ln);
        else emit([OP.LOADNIL, callA + k, 1, 0], ln);
      }
      const idx = emit([OP.JMP, 0, 0, 0], ln);
      patches.push({ seq: idx, target: n });
      continue;
    }
    if (op === OP.JMP || op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL ||
        op === OP.FORPREP || op === OP.FORLOOP) {
      const tgt = j + 1 + a;
      if (!Number.isInteger(tgt) || tgt < 0 || tgt > n) {
        throw new Error("optimize: inline jump target out of range");
      }
      let ins;
      if (op === OP.JMP) ins = [OP.JMP, 0, 0, 0];
      else if (op === OP.JMPF || op === OP.JMPT || op === OP.JMPNIL) ins = [op, 0, base + b, 0];
      else ins = [op, 0, base + b, 0];
      const idx = emit(ins, ln);
      patches.push({ seq: idx, target: tgt });
      continue;
    }
    if (op === OP.CALL) {
      emit([OP.CALL, base + a, b, c], ln);
      continue;
    }
    if (op === OP.FORCALL) {
      emit([OP.FORCALL, base + a, b, c], ln);
      continue;
    }
    if (op === OP.MOVE) { emit([op, base + a, base + b, c], ln); continue; }
    if (op === OP.LOADNIL) { emit([op, base + a, b, c], ln); continue; }
    if (op === OP.LOADBOOL) { emit([op, base + a, b, c], ln); continue; }
    if (op === OP.LOADK || op === OP.GETGLOBAL || op === OP.SETGLOBAL) {
      emit([op, base + a, mapK(b), c], ln);
      continue;
    }
    if (op === OP.GETFIELD || op === OP.SETFIELD || op === OP.SELF) {
      emit([op, base + a, base + b, mapK(c)], ln);
      continue;
    }
    if (op === OP.SETINT) { emit([op, base + a, b, base + c], ln); continue; }
    if (op === OP.GETTABLE || op === OP.SETTABLE) {
      emit([op, base + a, base + b, base + c], ln);
      continue;
    }
    if (op === OP.NEWTABLE) { emit([op, base + a, b, c], ln); continue; }
    if (op === OP.APPEND1) { emit([op, base + a, base + b, c], ln); continue; }
    if (op === OP.APPENDMULTI) { emit([op, base + a, base + b, c], ln); continue; }
    if (REG3.has(op)) { emit([op, base + a, base + b, base + c], ln); continue; }
    if (K_OPS.has(op)) { emit([op, base + a, base + b, mapK(c)], ln); continue; }
    if (op === OP.UNM || op === OP.NOT || op === OP.LEN || op === OP.BNOT) {
      emit([op, base + a, base + b, c], ln);
      continue;
    }
    throw new Error(`optimize: cannot inline op ${op}`);
  }
  const end = seq.length;
  for (const p of patches) {
    const tgt = p.target === n ? end : pos[p.target];
    if (tgt < 0) throw new Error("optimize: inline patch target missing");
    seq[p.seq][1] = tgt - (p.seq + 1);
  }

  // Splice the inlined sequence over the CALL, then relocate every jump that
  // originally belonged to the caller.
  const delta = seq.length - 1;
  const oldJumps = [];
  for (let j = 0; j < code.length; j++) {
    if (j === callIdx) continue;
    if (JUMPS.has(code[j][0])) oldJumps.push({ j, target: j + 1 + code[j][1] });
  }
  const newCode = code.slice(0, callIdx).concat(seq, code.slice(callIdx + 1));
  const newLines = oldLines.slice(0, callIdx).concat(seqLines, oldLines.slice(callIdx + 1));
  const mapIdx = (oldIdx) => (oldIdx <= callIdx ? oldIdx : oldIdx + delta);
  for (const jmp of oldJumps) {
    const src = mapIdx(jmp.j);
    const tgt = mapIdx(jmp.target);
    newCode[src][1] = tgt - (src + 1);
  }
  proto.code = newCode;
  proto.lines = newLines;
  proto.maxReg = base + callee.maxReg;
}

function inlineCalls(proto, stats) {
  let sites = 0;
  const maxSites = 16;
  const maxGrowth = 220;
  const oldLen = proto.code.length;
  for (;;) {
    if (sites >= maxSites) break;
    if (proto.code.length - oldLen > maxGrowth) break;
    const calls = reachingClosureCalls(proto);
    let done = false;
    for (const { i, childIdx } of calls) {
      const ins = proto.code[i];
      const [op, a, argc, nres] = ins;
      void op; void a;
      if (argc < 0 || nres < 0) continue;
      const callee = proto.protos && proto.protos[childIdx];
      if (!callee || !inlinable(callee)) continue;
      if (proto.maxReg + callee.maxReg > MAX_REGS) continue;
      if (proto.code.length + callee.code.length > 200000) continue;
      inlineOne(proto, i, ins, childIdx, proto.maxReg);
      sites++;
      if (stats) stats.inlinedCalls++;
      done = true;
      break;
    }
    if (!done) break;
  }
  return sites;
}

/* ── driver ──────────────────────────────────────────────────────────────── */

function optimizeProto(proto, stats) {
  const children = proto.protos || [];
  for (const child of children) optimizeProto(child, stats);
  if (!proto.code || proto.code.length === 0) return;
  if (proto.k === undefined) proto.k = [];
  if (!proto.lines || proto.lines.length !== proto.code.length) {
    proto.lines = proto.code.map(() => 1);
  }

  inlineCalls(proto, stats);

  for (let round = 0; round < 12; round++) {
    const removable = new Set();
    const folded = foldConstants(proto, removable);
    const dead = deadElimination(proto, removable);
    if (stats) { stats.folded += folded; stats.deadRemoved += dead; }
    const targets = decodeTargets(proto.code);
    const threaded = threadJumps(proto.code, targets);
    const res = compact(proto, removable);
    if (res.dead) break;
    if (!folded && !dead && !threaded && !res.changed) break;
  }
}

function countOps(p) {
  let n = p.code ? p.code.length : 0;
  for (const c of p.protos || []) n += countOps(c);
  return n;
}

export function optimizeTree(root) {
  const before = countOps(root);
  const stats = { inlinedCalls: 0, deadRemoved: 0, folded: 0 };
  optimizeProto(root, stats);
  const after = countOps(root);
  return {
    instructionsBefore: before,
    instructionsAfter: after,
    inlinedCalls: stats.inlinedCalls,
    deadRemoved: stats.deadRemoved,
    folded: stats.folded,
  };
}
