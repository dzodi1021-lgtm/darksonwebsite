// Compiles the AST into register-machine bytecode for the bundled VM.
//
// Instruction: [op, a, b, c]. Registers are a stack; `nextReg` is the top.
// Jumps are emitted with the absolute target in slot 1 and rewritten to
// signed offsets (relative to the instruction after the jump) in finalize().

import { OP } from "./ops.mjs";
import { LuaError } from "./lexer.mjs";

const JUMPS = new Set([OP.JMP, OP.JMPF, OP.JMPT, OP.JMPNIL, OP.FORPREP, OP.FORLOOP]);

class Func {
  constructor(parent, params, vararg) {
    this.parent = parent;
    this.params = params;
    this.vararg = vararg;
    this.code = [];
    this.k = [];
    this.kMap = new Map();
    this.protos = [];
    this.upvals = [];
    this.upvalMap = new Map();
    this.scopes = [{ base: 0, locals: new Map(), captured: false }];
    this.nextReg = 0;
    // Named locals are never deallocated: an upvalue closure keeps a cell
    // alive after its block ends, so the register must not be recycled for a
    // later variable. Temporaries above `perm` are still reused freely.
    this.perm = 0;
    this.maxReg = 0;
    this.loops = [];
    this.labels = new Map();
    this.gotos = [];
    this.curLine = 1;
  }

  reserve(n = 1) {
    const base = this.nextReg;
    this.nextReg += n;
    if (this.nextReg > this.maxReg) this.maxReg = this.nextReg;
    return base;
  }

  reserveTo(n) {
    if (n > this.nextReg) this.nextReg = n;
    if (n > this.maxReg) this.maxReg = n;
  }

  freeTo(n) {
    const floor = Math.max(n, this.perm);
    if (floor < this.nextReg) this.nextReg = floor;
  }

  constIdx(v) {
    const key = (typeof v)[0] + ":" + String(v);
    if (this.kMap.has(key)) return this.kMap.get(key);
    const idx = this.k.length;
    this.k.push(v);
    this.kMap.set(key, idx);
    return idx;
  }

  emit(op, a = 0, b = 0, c = 0) {
    this.code.push([op, a, b, c, this.curLine]);
    return this.code.length - 1;
  }

  here() {
    return this.code.length;
  }

  setTarget(instrIdx, target) {
    this.code[instrIdx][1] = target;
  }

  declare(name, reg) {
    const scope = this.scopes[this.scopes.length - 1];
    scope.locals.set(name, { reg, scope, name });
    if (reg + 1 > this.perm) this.perm = reg + 1;
    if (reg + 1 > this.maxReg) this.maxReg = reg + 1;
  }

  activeBindings() {
    const set = new Set();
    for (const s of this.scopes) for (const b of s.locals.values()) set.add(b);
    return set;
  }

  pushScope() {
    this.scopes.push({ base: this.nextReg, locals: new Map(), captured: false });
  }

  popScope() {
    const scope = this.scopes.pop();
    if (scope.captured) this.emit(OP.CLOSE, scope.base);
    this.freeTo(scope.base);
  }

  findLocal(name) {
    for (let i = this.scopes.length - 1; i >= 0; i--) {
      const hit = this.scopes[i].locals.get(name);
      if (hit) return hit;
    }
    return null;
  }

  addUpval(desc, key) {
    if (key && this.upvalMap.has(key)) return this.upvalMap.get(key);
    const idx = this.upvals.length;
    this.upvals.push(desc);
    if (key) this.upvalMap.set(key, idx);
    return idx;
  }

  resolve(name) {
    const hit = this.findLocal(name);
    if (hit) return { kind: "local", reg: hit.reg };
    const up = this.resolveFromParent(name);
    if (up !== null) return { kind: "upval", idx: up };
    return { kind: "global" };
  }

  resolveFromParent(name) {
    if (!this.parent) return null;
    const p = this.parent;
    const hit = p.findLocal(name);
    if (hit) {
      hit.scope.captured = true;
      return this.addUpval({ fromLocal: hit.reg }, "L" + hit.reg);
    }
    const pIdx = p.resolveFromParent(name);
    if (pIdx !== null) return this.addUpval({ fromUpval: pIdx }, "U" + pIdx);
    return null;
  }

  closeDownTo(floor) {
    let min = Infinity;
    for (let i = this.scopes.length - 1; i >= floor; i--) {
      const s = this.scopes[i];
      if (s.captured && s.base < min) min = s.base;
    }
    if (min !== Infinity) this.emit(OP.CLOSE, min);
  }
}

/* ── jumps & blocks ───────────────────────────────────────────────────────── */

function emitJump(fn, op, a = 0) {
  return fn.emit(op, 0, a, 0);
}

function patchHere(fn, instrIdx) {
  fn.code[instrIdx][1] = fn.here();
}

function compileBlock(fn, body, scoped = true) {
  if (scoped) fn.pushScope();
  for (const st of body) compileStmt(fn, st);
  if (scoped) fn.popScope();
}

/* ── finalize: offsets + recursive protos ─────────────────────────────────── */

function finalize(fn) {
  const code = fn.code;
  for (let i = 0; i < code.length; i++) {
    const ins = code[i];
    if (JUMPS.has(ins[0])) {
      ins[1] = ins[1] - (i + 1);
    }
  }
  // Line table is emitted separately from the instruction stream (and later
  // encoded as deltas) so the runtime can map a faulting pc back to source.
  const lines = code.map((ins) => ins[4] || 1);
  const clean = code.map((ins) => [ins[0], ins[1], ins[2] ?? 0, ins[3] ?? 0]);
  return {
    params: fn.params.length,
    vararg: fn.vararg,
    maxReg: fn.maxReg,
    code: clean,
    lines,
    k: fn.k,
    upvals: fn.upvals.map((u) =>
      u.fromLocal !== undefined ? [0, u.fromLocal] : [1, u.fromUpval],
    ),
    protos: fn.protos.map(finalize),
  };
}

/** Resolve every `goto` once the whole function body has been emitted. */
function resolveGotos(fn) {
  for (const g of fn.gotos) {
    const target = fn.labels.get(g.name);
    if (target === undefined) throw new LuaError(`no visible label '${g.name}'`);
    // Jumping into the scope of a local is a Lua compile error.
    for (const b of target.bindings) {
      if (!g.bindings.has(b)) {
        throw new LuaError(`goto '${g.name}' jumps into the scope of local '${b.name}'`);
      }
    }
    // Jumping out of a captured scope closes its upvalue cells.
    let min = Infinity;
    if (target.depth < g.depth) {
      for (let i = g.scopes.length - 1; i > target.depth; i--) {
        const s = g.scopes[i];
        if (s.captured && s.base < min) min = s.base;
      }
    }
    fn.code[g.closeIdx][1] = min === Infinity ? fn.maxReg + 1 : min;
    fn.code[g.instr][1] = target.pos;
  }
}

export function compile(chunk) {
  const main = new Func(null, [], true);
  for (const st of chunk.body) compileStmt(main, st);
  main.emit(OP.RETURN, 0, 0);
  resolveGotos(main);
  return finalize(main);
}

/* ── expression helpers ───────────────────────────────────────────────────── */

function isMulti(e) {
  return e.k === "Call" || e.k === "MethodCall" || e.k === "Vararg";
}

/**
 * Expressions that can write their final op straight into an arbitrary local
 * register `dst` without disturbing registers above `nextReg`. Operands are
 * still computed in temps at `nextReg` or higher.
 */
function canEvalInto(e) {
  switch (e.k) {
    case "Nil": case "True": case "False": case "Number": case "String":
    case "Name": case "Paren": case "Un": case "Bin": case "Field":
    case "Index": case "Function":
      return true;
    default:
      return false;
  }
}

/** Compile `e` writing one value directly into `dst`. Returns the register. */
function evalInto(fn, e, dst) {
  const mark = fn.nextReg;
  switch (e.k) {
    case "Nil":
      fn.emit(OP.LOADNIL, dst, 1);
      return dst;
    case "True":
    case "False":
      fn.emit(OP.LOADBOOL, dst, e.k === "True" ? 1 : 0);
      return dst;
    case "Number":
    case "String":
      fn.emit(OP.LOADK, dst, fn.constIdx(e.v));
      return dst;
    case "Name": {
      const res = fn.resolve(e.v);
      if (res.kind === "local") {
        if (res.reg !== dst) fn.emit(OP.MOVE, dst, res.reg);
      } else if (res.kind === "upval") {
        fn.emit(OP.GETUPVAL, dst, res.idx);
      } else {
        fn.emit(OP.GETGLOBAL, dst, fn.constIdx(e.v));
      }
      return dst;
    }
    case "Paren":
      return evalInto(fn, e.e, dst);
    case "Un": {
      const r = evalExpr(fn, e.e);
      const op = e.op === "-" ? OP.UNM : e.op === "#" ? OP.LEN : e.op === "~" ? OP.BNOT : OP.NOT;
      fn.emit(op, dst, r);
      fn.freeTo(mark);
      return dst;
    }
    case "Bin": {
      const op = BIN_OP[e.op];
      if (op === undefined) throw new Error(`compiler: unknown operator ${e.op}`);
      const kOp = BIN_OP_K[e.op];
      if (kOp !== undefined && (e.r.k === "Number" || e.r.k === "String")) {
        const rl = evalExpr(fn, e.l);
        fn.emit(kOp, dst, rl, fn.constIdx(e.r.v));
        fn.freeTo(mark);
        return dst;
      }
      const rl = evalExpr(fn, e.l);
      const rr = evalExpr(fn, e.r);
      fn.emit(op, dst, rl, rr);
      fn.freeTo(mark);
      return dst;
    }
    case "Field": {
      const ro = evalExpr(fn, e.obj);
      fn.emit(OP.GETFIELD, dst, ro, fn.constIdx(e.name));
      fn.freeTo(mark);
      return dst;
    }
    case "Index": {
      const ro = evalExpr(fn, e.obj);
      const rk = evalExpr(fn, e.key);
      fn.emit(OP.GETTABLE, dst, ro, rk);
      fn.freeTo(mark);
      return dst;
    }
    case "Function": {
      const proto = compileFunctionBody(fn, e, false);
      fn.emit(OP.CLOSURE, dst, proto);
      return dst;
    }
    default:
      throw new Error(`compiler: cannot evalInto ${e.k}`);
  }
}

/** Put `e` into `slot` (== current top or below), one value. */
function singleInto(fn, e, slot) {
  fn.reserveTo(slot);
  const r = evalExpr(fn, e);
  if (r !== slot) {
    fn.reserveTo(slot + 1);
    fn.emit(OP.MOVE, slot, r);
  }
  fn.freeTo(slot + 1);
}

/** Place `e` at `slot`; nres < 0 expands a trailing call/vararg at runtime. */
function multiInto(fn, e, slot, nres) {
  fn.reserveTo(slot);
  if (e.k === "Call" || e.k === "MethodCall") {
    evalCall(fn, e, slot, nres);
    fn.freeTo(nres > 0 ? slot + nres : slot + 1);
    return;
  }
  if (e.k === "Vararg") {
    fn.reserve();
    fn.emit(OP.VARARG, slot, nres);
    fn.freeTo(nres > 0 ? slot + nres : slot + 1);
    return;
  }
  singleInto(fn, e, slot);
  if (nres > 1) {
    fn.reserveTo(slot + nres);
    fn.emit(OP.LOADNIL, slot + 1, nres - 1);
  }
}

/**
 * Evaluate an expression list adjusted to `want` values, starting at the
 * current top. want === -1 leaves the last position open (call/vararg).
 */
function evalList(fn, exprs, want) {
  const base = fn.nextReg;
  const n = exprs.length;

  if (n === 0) {
    if (want > 0) {
      fn.reserve(want);
      fn.emit(OP.LOADNIL, base, want);
    }
    return base;
  }

  if (want < 0) {
    for (let i = 0; i < n - 1; i++) singleInto(fn, exprs[i], base + i);
    multiInto(fn, exprs[n - 1], base + n - 1, -1);
    return base;
  }

  const lastIdx = Math.min(n, want) - 1;
  for (let i = 0; i <= lastIdx; i++) {
    if (i === n - 1 && i < want && isMulti(exprs[i])) {
      multiInto(fn, exprs[i], base + i, want - i);
      fn.reserveTo(base + want);
    } else {
      singleInto(fn, exprs[i], base + i);
    }
  }
  // expressions past the wanted count are evaluated for side effects only
  for (let i = want; i < n; i++) {
    const mark = fn.nextReg;
    evalExpr(fn, exprs[i]);
    fn.freeTo(mark);
  }
  if (fn.nextReg < base + want) {
    const from = fn.nextReg;
    fn.reserveTo(base + want);
    fn.emit(OP.LOADNIL, from, base + want - from);
  }
  return base;
}

/** Collapse dead temporaries so the result ends at `mark` when possible. */
function settle(fn, mark, r) {
  if (r <= mark) return r;
  fn.emit(OP.MOVE, mark, r);
  fn.freeTo(mark + 1);
  return mark;
}

/* ── expressions ──────────────────────────────────────────────────────────── */

const BIN_OP = {
  "+": OP.ADD, "-": OP.SUB, "*": OP.MUL, "/": OP.DIV, "//": OP.IDIV, "%": OP.MOD,
  "^": OP.POW, "..": OP.CONCAT, "&": OP.BAND, "|": OP.BOR, "~": OP.BXOR,
  "<<": OP.SHL, ">>": OP.SHR,
  "==": OP.EQ, "~=": OP.NE, "<": OP.LT, "<=": OP.LE, ">": OP.GT, ">=": OP.GE,
};

// Right-operand-constant variants: `x * 3` becomes MULK with the constant
// read from the pool, removing the LOADK from the instruction stream.
const BIN_OP_K = {
  "+": OP.ADDK, "-": OP.SUBK, "*": OP.MULK, "/": OP.DIVK, "//": OP.IDIVK,
  "%": OP.MODK, "^": OP.POWK,
  "==": OP.EQK, "~=": OP.NEK, "<": OP.LTK, "<=": OP.LEK, ">": OP.GTK, ">=": OP.GEK,
};

function evalExpr(fn, e) {
  const mark = fn.nextReg;

  switch (e.k) {
    case "Nil": {
      const t = fn.reserve();
      fn.emit(OP.LOADNIL, t, 1);
      return t;
    }
    case "True":
    case "False": {
      const t = fn.reserve();
      fn.emit(OP.LOADBOOL, t, e.k === "True" ? 1 : 0);
      return t;
    }
    case "Number":
    case "String": {
      const t = fn.reserve();
      fn.emit(OP.LOADK, t, fn.constIdx(e.v));
      return t;
    }
    case "Vararg": {
      const t = fn.reserve();
      fn.emit(OP.VARARG, t, 1);
      return t;
    }
    case "Name": {
      const res = fn.resolve(e.v);
      if (res.kind === "local") return res.reg;
      const t = fn.reserve();
      if (res.kind === "upval") fn.emit(OP.GETUPVAL, t, res.idx);
      else fn.emit(OP.GETGLOBAL, t, fn.constIdx(e.v));
      return t;
    }
    case "Paren":
      return evalExpr(fn, e.e);
    case "Interp": {
      let ast = { k: "String", v: e.parts[0] };
      for (let i = 1; i < e.parts.length; i += 2) {
        const call = { k: "Call", fn: { k: "Name", v: "tostring" }, args: [e.parts[i]] };
        ast = { k: "Bin", op: "..", l: ast, r: call };
        ast = { k: "Bin", op: "..", l: ast, r: { k: "String", v: e.parts[i + 1] } };
      }
      return evalExpr(fn, ast);
    }
    case "Function": {
      const proto = compileFunctionBody(fn, e, false);
      const t = fn.reserve();
      fn.emit(OP.CLOSURE, t, proto);
      return t;
    }
    case "Table":
      return evalTable(fn, e);
    case "Field": {
      const ro = evalExpr(fn, e.obj);
      // The VM reads all operands before storing the result, so writing into
      // `mark` directly is safe even when it equals an operand register.
      fn.reserveTo(mark + 1);
      fn.emit(OP.GETFIELD, mark, ro, fn.constIdx(e.name));
      fn.freeTo(mark + 1);
      return mark;
    }
    case "Index": {
      const ro = evalExpr(fn, e.obj);
      const rk = evalExpr(fn, e.key);
      fn.reserveTo(mark + 1);
      fn.emit(OP.GETTABLE, mark, ro, rk);
      fn.freeTo(mark + 1);
      return mark;
    }
    case "Call":
    case "MethodCall": {
      // Evaluate the callee at `mark` directly: reserving the slot first would
      // push the callee's own temp above it and force a follow-up MOVE.
      const t = mark;
      evalCall(fn, e, t, 1);
      fn.freeTo(t + 1);
      return t;
    }
    case "Un": {
      const r = evalExpr(fn, e.e);
      fn.reserveTo(mark + 1);
      const op = e.op === "-" ? OP.UNM : e.op === "#" ? OP.LEN : e.op === "~" ? OP.BNOT : OP.NOT;
      fn.emit(op, mark, r);
      fn.freeTo(mark + 1);
      return mark;
    }
    case "Bin": {
      const op = BIN_OP[e.op];
      if (op === undefined) throw new Error(`compiler: unknown operator ${e.op}`);
      const kOp = BIN_OP_K[e.op];
      if (kOp !== undefined && (e.r.k === "Number" || e.r.k === "String")) {
        const rl = evalExpr(fn, e.l);
        fn.reserveTo(mark + 1);
        fn.emit(kOp, mark, rl, fn.constIdx(e.r.v));
        fn.freeTo(mark + 1);
        return mark;
      }
      const rl = evalExpr(fn, e.l);
      const rr = evalExpr(fn, e.r);
      fn.reserveTo(mark + 1);
      fn.emit(op, mark, rl, rr);
      fn.freeTo(mark + 1);
      return mark;
    }
    case "Logic": {
      const ra = evalExpr(fn, e.l);
      const t = mark;
      if (ra !== t) fn.emit(OP.MOVE, t, ra);
      const j = emitJump(fn, e.op === "and" ? OP.JMPF : OP.JMPT, t);
      fn.reserveTo(t + 1);
      const markB = fn.nextReg;
      const rb = evalExpr(fn, e.r);
      if (rb !== t) fn.emit(OP.MOVE, t, rb);
      fn.freeTo(markB);
      patchHere(fn, j);
      fn.freeTo(t + 1);
      return t;
    }
    case "IfExpr": {
      const t = fn.reserve(); // t == mark, so no settle MOVE is needed
      const ends = [];
      for (const clause of e.clauses) {
        const inner = fn.nextReg;
        const rc = evalExpr(fn, clause.cond);
        const jf = emitJump(fn, OP.JMPF, rc);
        fn.freeTo(inner);
        const rv = evalExpr(fn, clause.value);
        if (rv !== t) fn.emit(OP.MOVE, t, rv);
        fn.freeTo(inner);
        ends.push(emitJump(fn, OP.JMP));
        patchHere(fn, jf);
      }
      if (e.elseBody) {
        const inner = fn.nextReg;
        const rv = evalExpr(fn, e.elseBody);
        if (rv !== t) fn.emit(OP.MOVE, t, rv);
        fn.freeTo(inner);
      } else {
        fn.emit(OP.LOADNIL, t, 1);
      }
      const endPos = fn.here();
      for (const j of ends) fn.setTarget(j, endPos);
      return t;
    }
    default:
      throw new Error(`compiler: unknown expression ${e.k}`);
  }
}

function evalCall(fn, e, slot, nres) {
  fn.reserveTo(slot);
  let isMethod = false;
  let upIdx = -1;
  if (e.k === "MethodCall") {
    isMethod = true;
    singleInto(fn, e.obj, slot);
    fn.reserveTo(slot + 2);
    fn.emit(OP.SELF, slot, slot + 1, fn.constIdx(e.name));
    fn.nextReg = slot + 2;
  } else if (e.fn.k === "Name") {
    const res = fn.resolve(e.fn.v);
    if (res.kind === "upval") {
      // Call directly through the upvalue cell; the callee never needs a
      // register and CALLU skips the GETUPVAL + CALL pair.
      upIdx = res.idx;
      fn.reserveTo(slot + 1);
    } else {
      singleInto(fn, e.fn, slot);
    }
  } else {
    singleInto(fn, e.fn, slot);
  }
  void isMethod;

  const argBase = fn.nextReg;
  let open = false;
  for (let i = 0; i < e.args.length; i++) {
    const arg = e.args[i];
    const target = argBase + i;
    if (i === e.args.length - 1 && isMulti(arg)) {
      multiInto(fn, arg, target, -1);
      open = true;
      break;
    }
    singleInto(fn, arg, target);
  }
  // A method call carries `self` at slot+1; argBase is slot+2, so the count
  // stored in CALL must include self.
  const argc = open ? -1 : fn.nextReg - argBase + (isMethod ? 1 : 0);
  if (upIdx >= 0) {
    // Pack argc and nres into one operand: (nres + 1) * 256 + (argc + 1).
    fn.emit(OP.CALLU, slot, upIdx, (nres + 1) * 256 + (argc + 1));
  } else {
    fn.emit(OP.CALL, slot, argc, nres);
  }
}

function evalTable(fn, e) {
  const mark = fn.nextReg;
  const t = fn.reserve();
  fn.emit(OP.NEWTABLE, t);
  let arrayIdx = 0;

  for (let i = 0; i < e.fields.length; i++) {
    const f = e.fields[i];
    const inner = fn.nextReg;
    if (f.type === "array") {
      const isLast = i === e.fields.length - 1;
      if (isLast && isMulti(f.value)) {
        const base = fn.nextReg;
        multiInto(fn, f.value, base, -1);
        fn.emit(OP.APPENDMULTI, t, base, arrayIdx < 0 ? 0 : arrayIdx);
        fn.freeTo(inner);
        arrayIdx = -1; // remaining static index no longer used
        continue;
      }
      arrayIdx = arrayIdx < 0 ? arrayIdx : arrayIdx + 1;
      const r = evalExpr(fn, f.value);
      fn.reserveTo(r + 1);
      if (arrayIdx > 0) fn.emit(OP.SETINT, t, arrayIdx, r);
      else fn.emit(OP.APPEND1, t, r);
      fn.freeTo(inner);
    } else if (f.type === "named") {
      const r = evalExpr(fn, f.value);
      fn.reserveTo(r + 1);
      fn.emit(OP.SETFIELD, r, t, fn.constIdx(f.name));
      fn.freeTo(inner);
    } else {
      const rk = evalExpr(fn, f.key);
      const rv = evalExpr(fn, f.value);
      fn.reserveTo(rv + 1);
      fn.emit(OP.SETTABLE, t, rk, rv);
      fn.freeTo(inner);
    }
  }
  fn.freeTo(mark + 1);
  return t;
}

/* ── statements ───────────────────────────────────────────────────────────── */

function compileStmt(fn, st) {
  if (st.line !== undefined) fn.curLine = st.line;
  switch (st.k) {
    case "Local": {
      const base = fn.nextReg;
      evalList(fn, st.exprs, st.names.length);
      fn.reserveTo(base + st.names.length);
      for (let i = 0; i < st.names.length; i++) fn.declare(st.names[i], base + i);
      return;
    }
    case "LocalFunction": {
      const reg = fn.reserve();
      fn.declare(st.name, reg);
      const proto = compileFunctionBody(fn, st.func, false);
      fn.emit(OP.CLOSURE, reg, proto);
      return;
    }
    case "FunctionDecl": {
      const e = st.func;
      const addSelf = st.method !== null;
      if (st.target.k === "Name") {
        const res = fn.resolve(st.target.v);
        if (res.kind === "local") {
          const proto = compileFunctionBody(fn, e, addSelf);
          fn.emit(OP.CLOSURE, res.reg, proto);
        } else {
          const mark = fn.nextReg;
          const proto = compileFunctionBody(fn, e, addSelf);
          const t = fn.reserve();
          fn.emit(OP.CLOSURE, t, proto);
          if (res.kind === "upval") fn.emit(OP.SETUPVAL, t, res.idx);
          else fn.emit(OP.SETGLOBAL, t, fn.constIdx(st.target.v));
          fn.freeTo(mark);
        }
        return;
      }
      const mark = fn.nextReg;
      const ro = evalExpr(fn, st.target.obj);
      let rk = -1;
      if (st.target.k === "Index") rk = evalExpr(fn, st.target.key);
      const proto = compileFunctionBody(fn, e, addSelf);
      const t = fn.reserve();
      fn.emit(OP.CLOSURE, t, proto);
      if (st.target.k === "Field") {
        fn.emit(OP.SETFIELD, t, ro, fn.constIdx(st.target.name));
      } else {
        fn.emit(OP.SETTABLE, ro, rk, t);
      }
      fn.freeTo(mark);
      return;
    }
    case "Assign": {
      // Single assignment to a local: write the result straight into its
      // register instead of computing a temp and moving it down.
      if (st.targets.length === 1 && st.targets[0].k === "Name") {
        const res = fn.resolve(st.targets[0].v);
        if (res.kind === "local" && st.exprs.length === 1 && canEvalInto(st.exprs[0])) {
          evalInto(fn, st.exprs[0], res.reg);
          return;
        }
      }
      const mark = fn.nextReg;
      const addrs = [];
      for (const t of st.targets) {
        if (t.k === "Name") addrs.push({ kind: "name", name: t.v });
        else if (t.k === "Field") {
          const ro = evalExpr(fn, t.obj);
          addrs.push({ kind: "field", obj: ro, name: t.name });
        } else {
          const ro = evalExpr(fn, t.obj);
          const rk = evalExpr(fn, t.key);
          addrs.push({ kind: "index", obj: ro, key: rk });
        }
      }
      const n = st.targets.length;
      const rhsBase = evalList(fn, st.exprs, n);
      fn.reserveTo(rhsBase + n);
      for (let i = n - 1; i >= 0; i--) {
        const a = addrs[i];
        const v = rhsBase + i;
        if (a.kind === "field") fn.emit(OP.SETFIELD, v, a.obj, fn.constIdx(a.name));
        else if (a.kind === "index") fn.emit(OP.SETTABLE, a.obj, a.key, v);
        else {
          const res = fn.resolve(a.name);
          if (res.kind === "local") fn.emit(OP.MOVE, res.reg, v);
          else if (res.kind === "upval") fn.emit(OP.SETUPVAL, v, res.idx);
          else fn.emit(OP.SETGLOBAL, v, fn.constIdx(a.name));
        }
      }
      fn.freeTo(mark);
      return;
    }
    case "Compound": {
      const op = BIN_OP[st.op];
      if (op === undefined) throw new Error(`compiler: unknown operator ${st.op}`);
      const kOp = BIN_OP_K[st.op];
      const t = st.target;
      const mark = fn.nextReg;
      if (t.k === "Name") {
        const cur = evalExpr(fn, t);
        const r = fn.resolve(t.v);
        const useK = kOp !== undefined && (st.expr.k === "Number" || st.expr.k === "String");
        const rv = useK ? null : evalExpr(fn, st.expr);
        if (r.kind === "local") {
          // VM reads operands before storing, so dest may equal `cur`.
          if (useK) fn.emit(kOp, r.reg, cur, fn.constIdx(st.expr.v));
          else fn.emit(op, r.reg, cur, rv);
        } else {
          const res = fn.reserve();
          if (useK) fn.emit(kOp, res, cur, fn.constIdx(st.expr.v));
          else fn.emit(op, res, cur, rv);
          if (r.kind === "upval") fn.emit(OP.SETUPVAL, res, r.idx);
          else fn.emit(OP.SETGLOBAL, res, fn.constIdx(t.v));
        }
        fn.freeTo(mark);
        return;
      }
      const ro = evalExpr(fn, t.obj);
      let rk = -1;
      if (t.k === "Index") rk = evalExpr(fn, t.key);
      const cur = fn.reserve();
      if (t.k === "Field") fn.emit(OP.GETFIELD, cur, ro, fn.constIdx(t.name));
      else fn.emit(OP.GETTABLE, cur, ro, rk);
      const rv = evalExpr(fn, st.expr);
      const res = fn.reserve();
      fn.emit(op, res, cur, rv);
      if (t.k === "Field") fn.emit(OP.SETFIELD, res, ro, fn.constIdx(t.name));
      else fn.emit(OP.SETTABLE, ro, rk, res);
      fn.freeTo(mark);
      return;
    }
    case "CallStat": {
      const base = fn.nextReg;
      evalCall(fn, st.expr, base, 0);
      fn.freeTo(base);
      return;
    }
    case "Do":
      compileBlock(fn, st.body, true);
      return;
    case "If": {
      const ends = [];
      for (const clause of st.clauses) {
        const mark = fn.nextReg;
        const rc = evalExpr(fn, clause.cond);
        const jf = emitJump(fn, OP.JMPF, rc);
        fn.freeTo(mark);
        compileBlock(fn, clause.body, true);
        ends.push(emitJump(fn, OP.JMP));
        patchHere(fn, jf);
      }
      if (st.elseBody) compileBlock(fn, st.elseBody, true);
      const endPos = fn.here();
      for (const j of ends) fn.setTarget(j, endPos);
      return;
    }
    case "While": {
      const start = fn.here();
      const mark = fn.nextReg;
      const rc = evalExpr(fn, st.cond);
      const jf = emitJump(fn, OP.JMPF, rc);
      fn.freeTo(mark);
      const loop = { breaks: [], continues: [], scopeFloor: fn.scopes.length };
      fn.loops.push(loop);
      compileBlock(fn, st.body, true);
      fn.loops.pop();
      for (const j of loop.continues) fn.setTarget(j, start);
      fn.emit(OP.JMP, start);
      const endPos = fn.here();
      fn.setTarget(jf, endPos);
      for (const j of loop.breaks) fn.setTarget(j, endPos);
      return;
    }
    case "Repeat": {
      const start = fn.here();
      fn.pushScope();
      const scopeBase = fn.scopes[fn.scopes.length - 1].base;
      // `until cond` reads body locals, so a continue must not close them
      // before the condition runs.
      const loop = { breaks: [], continues: [], scopeFloor: fn.scopes.length - 1, repeat: true };
      fn.loops.push(loop);
      for (const s of st.body) compileStmt(fn, s);
      const condPos = fn.here();
      for (const j of loop.continues) fn.setTarget(j, condPos);
      fn.loops.pop();
      const rc = evalExpr(fn, st.cond);
      const repScope = fn.scopes[fn.scopes.length - 1];
      const repCaptured = repScope.captured;
      const jf = emitJump(fn, OP.JMPF, rc); // false → next iteration
      if (repCaptured) fn.emit(OP.CLOSE, scopeBase); // true → close and leave
      const jEnd = emitJump(fn, OP.JMP);
      fn.setTarget(jf, fn.here());
      if (repCaptured) fn.emit(OP.CLOSE, scopeBase);
      fn.emit(OP.JMP, start);
      const endPos = fn.here();
      fn.setTarget(jEnd, endPos);
      for (const j of loop.breaks) fn.setTarget(j, endPos);
      const sc = fn.scopes.pop();
      fn.freeTo(sc.base);
      return;
    }
    case "ForNum": {
      const base = fn.reserve(4);
      singleInto(fn, st.start, base);
      singleInto(fn, st.stop, base + 1);
      if (st.step) singleInto(fn, st.step, base + 2);
      else fn.emit(OP.LOADK, base + 2, fn.constIdx(1));
      fn.reserveTo(base + 4);

      const prep = emitJump(fn, OP.FORPREP, base);
      const bodyStart = fn.here();

      fn.pushScope();
      fn.declare(st.name, base + 3);
      const loop = { breaks: [], continues: [], scopeFloor: fn.scopes.length - 1 };
      fn.loops.push(loop);
      for (const s of st.body) compileStmt(fn, s);
      fn.loops.pop();
      for (const j of loop.continues) fn.setTarget(j, fn.here());

      // Each iteration gets fresh cells for the loop variable and any local
      // captured by a closure (Lua creates a new variable per iteration).
      // Skipped when nothing in the body captures a cell.
      const loopCaptured = fn.scopes[fn.scopes.length - 1].captured;
      if (loopCaptured) fn.emit(OP.CLOSE, base + 3);

      // FORLOOP is a jump back to the body start; its target lives in slot 2.
      const loopIns = fn.emit(OP.FORLOOP, 0, base, 0);
      fn.code[loopIns][1] = bodyStart;
      patchHere(fn, prep);
      fn.popScope();
      const endPos = fn.here();
      for (const j of loop.breaks) fn.setTarget(j, endPos);
      fn.freeTo(base);
      return;
    }
    case "ForIn": {
      const base = fn.reserve(3);
      fn.freeTo(base); // evalList places the three iterator values at `base`
      evalList(fn, st.exprs, 3);
      const n = st.names.length;
      const varBase = base + 3;
      // Keep the loop variables below every register the body allocates.
      fn.reserveTo(varBase + n);

      const loopStart = fn.here();
      fn.emit(OP.FORCALL, base, n);
      const jNil = emitJump(fn, OP.JMPNIL, varBase);

      fn.pushScope();
      for (let i = 0; i < n; i++) fn.declare(st.names[i], varBase + i);
      const loop = { breaks: [], continues: [], scopeFloor: fn.scopes.length - 1 };
      fn.loops.push(loop);
      for (const s of st.body) compileStmt(fn, s);
      fn.loops.pop();
      for (const j of loop.continues) fn.setTarget(j, loopStart);
      const inCaptured = fn.scopes[fn.scopes.length - 1].captured;
      if (inCaptured) fn.emit(OP.CLOSE, varBase);
      fn.emit(OP.JMP, loopStart);
      const endPos = fn.here();
      fn.setTarget(jNil, endPos);
      for (const j of loop.breaks) fn.setTarget(j, endPos);
      fn.popScope();
      fn.freeTo(base);
      return;
    }
    case "Return": {
      const base = fn.nextReg;
      if (st.exprs.length === 0) {
        fn.emit(OP.RETURN, base, 0);
        return;
      }
      if (st.exprs.length === 1 && !isMulti(st.exprs[0])) {
        const mark = fn.nextReg;
        const r = evalExpr(fn, st.exprs[0]);
        fn.emit(OP.RETURN, r, 1);
        fn.freeTo(mark);
        return;
      }
      const open = isMulti(st.exprs[st.exprs.length - 1]);
      evalList(fn, st.exprs, open ? -1 : st.exprs.length);
      fn.emit(OP.RETURN, base, open ? -1 : st.exprs.length);
      fn.freeTo(base);
      return;
    }
    case "Break": {
      const loop = fn.loops[fn.loops.length - 1];
      if (!loop) throw new LuaError("break outside loop");
      fn.closeDownTo(loop.scopeFloor);
      loop.breaks.push(emitJump(fn, OP.JMP));
      return;
    }
    case "Continue": {
      const loop = fn.loops[fn.loops.length - 1];
      if (!loop) throw new LuaError("continue outside loop");
      if (!loop.repeat) fn.closeDownTo(loop.scopeFloor);
      loop.continues.push(emitJump(fn, OP.JMP));
      return;
    }
    case "Label": {
      if (fn.labels.has(st.name)) throw new LuaError(`label '${st.name}' already defined`);
      fn.labels.set(st.name, {
        pos: fn.here(),
        depth: fn.scopes.length - 1,
        bindings: fn.activeBindings(),
      });
      return;
    }
    case "Goto": {
      const closeIdx = fn.here();
      fn.emit(OP.CLOSE, -1);
      const j = emitJump(fn, OP.JMP);
      fn.gotos.push({
        name: st.name,
        instr: j,
        closeIdx,
        depth: fn.scopes.length - 1,
        bindings: fn.activeBindings(),
        scopes: fn.scopes.slice(),
      });
      return;
    }
    default:
      throw new Error(`compiler: unknown statement ${st.k}`);
  }
}

function compileFunctionBody(parent, e, addSelf) {
  const params = addSelf ? ["self", ...e.params] : e.params;
  const f = new Func(parent, params, e.vararg);
  if (e.line) f.curLine = e.line;
  f.nextReg = params.length;
  for (let i = 0; i < params.length; i++) f.declare(params[i], i);
  for (const stmt of e.body) compileStmt(f, stmt);
  f.emit(OP.RETURN, 0, 0);
  resolveGotos(f);
  const idx = parent.protos.length;
  parent.protos.push(f);
  return idx;
}
