// Build-time bytecode verifier.
//
// Validates the finalized proto tree before it reaches the serializer: every
// register index, constant index, upvalue index, closure child, jump target
// and header field must be in range. A malformed tree is a hard error so a
// compiler or optimizer bug can never be sealed into a blob.

import { OP } from "./ops.mjs";

// Operand descriptors: "r" register, "k" constant index, "u" upvalue index,
// "c" child proto index, "j" relative jump offset, "i" integer literal,
// "t" CFF state token, "-" unused.
const SPEC = {};
function spec(name, a, b, c) { SPEC[OP[name]] = [a, b, c]; }

spec("MOVE", "r", "r", "-");
spec("LOADK", "r", "k", "-");
spec("LOADNIL", "r", "i", "-");
spec("LOADBOOL", "r", "i", "-");
spec("VARARG", "r", "i", "-");
spec("GETGLOBAL", "r", "k", "-");
spec("SETGLOBAL", "r", "k", "-");
spec("GETUPVAL", "r", "u", "-");
spec("SETUPVAL", "r", "u", "-");
spec("GETTABLE", "r", "r", "r");
spec("SETTABLE", "r", "r", "r");
spec("GETFIELD", "r", "r", "k");
spec("SETFIELD", "r", "r", "k");
spec("SETINT", "r", "i", "r");
spec("SELF", "r", "r", "k");
spec("NEWTABLE", "r", "-", "-");
spec("SETLIST", "r", "i", "i");
spec("APPENDMULTI", "r", "r", "i");
spec("APPEND1", "r", "r", "-");
spec("ADD", "r", "r", "r");
spec("SUB", "r", "r", "r");
spec("MUL", "r", "r", "r");
spec("DIV", "r", "r", "r");
spec("IDIV", "r", "r", "r");
spec("MOD", "r", "r", "r");
spec("POW", "r", "r", "r");
spec("CONCAT", "r", "r", "r");
spec("UNM", "r", "r", "-");
spec("NOT", "r", "r", "-");
spec("LEN", "r", "r", "-");
spec("BNOT", "r", "r", "-");
spec("BAND", "r", "r", "r");
spec("BOR", "r", "r", "r");
spec("BXOR", "r", "r", "r");
spec("SHL", "r", "r", "r");
spec("SHR", "r", "r", "r");
spec("EQ", "r", "r", "r");
spec("NE", "r", "r", "r");
spec("LT", "r", "r", "r");
spec("LE", "r", "r", "r");
spec("GT", "r", "r", "r");
spec("GE", "r", "r", "r");
spec("JMP", "j", "-", "-");
spec("JMPF", "j", "r", "-");
spec("JMPT", "j", "r", "-");
spec("JMPNIL", "j", "r", "-");
spec("CALL", "r", "i", "i");
spec("CALLU", "r", "u", "i");
spec("RETURN", "r", "i", "-");
spec("CLOSURE", "r", "c", "-");
spec("CLOSE", "rc", "-", "-");
spec("FORPREP", "j", "rb", "-");
spec("FORLOOP", "j", "rb", "-");
spec("FORCALL", "r", "i", "-");
spec("ADDK", "r", "r", "k");
spec("SUBK", "r", "r", "k");
spec("MULK", "r", "r", "k");
spec("DIVK", "r", "r", "k");
spec("IDIVK", "r", "r", "k");
spec("MODK", "r", "r", "k");
spec("POWK", "r", "r", "k");
spec("LTK", "r", "r", "k");
spec("LEK", "r", "r", "k");
spec("GTK", "r", "r", "k");
spec("GEK", "r", "r", "k");
spec("EQK", "r", "r", "k");
spec("NEK", "r", "r", "k");

const MAX_REGS = 250;
const MAX_CODE = 1000000;

function fail(where, msg) {
  throw new Error(`verify: ${where}: ${msg}`);
}

function checkReg(where, idx, i, maxReg, slot) {
  if (!Number.isInteger(idx) || idx < 0 || idx >= maxReg) {
    fail(where, `instruction ${i} operand ${slot} register ${idx} outside 0..${maxReg - 1}`);
  }
}

function checkProto(proto, path, isRoot, upvalCountOfParent) {
  const where = `${path}`;
  if (!proto || typeof proto !== "object") fail(where, "proto is not an object");
  if (!Number.isInteger(proto.params) || proto.params < 0) fail(where, `bad params ${proto.params}`);
  if (typeof proto.vararg !== "boolean") fail(where, "vararg flag must be boolean");
  if (!Number.isInteger(proto.maxReg) || proto.maxReg < 0 || proto.maxReg > MAX_REGS) {
    fail(where, `bad maxReg ${proto.maxReg}`);
  }
  if (proto.params > proto.maxReg) fail(where, "params exceed maxReg");
  if (!Array.isArray(proto.code)) fail(where, "code must be an array");
  if (proto.code.length > MAX_CODE) fail(where, `code too large (${proto.code.length})`);
  if (!Array.isArray(proto.k)) fail(where, "k must be an array");
  if (!Array.isArray(proto.upvals)) fail(where, "upvals must be an array");
  if (!Array.isArray(proto.protos)) fail(where, "protos must be an array");
  if (proto.lines !== undefined) {
    if (!Array.isArray(proto.lines) || proto.lines.length !== proto.code.length) {
      fail(where, "lines table length mismatch");
    }
  }
  for (const kv of proto.k) {
    const ok = typeof kv === "string" || typeof kv === "number";
    if (!ok) fail(where, `unsupported constant type ${typeof kv}`);
  }

  // Upvalue descriptors of this proto must be valid relative to the parent.
  for (let u = 0; u < proto.upvals.length; u++) {
    const desc = proto.upvals[u];
    if (!Array.isArray(desc) || desc.length !== 2) fail(where, `upval ${u} malformed`);
    const [kind, idx] = desc;
    if (kind === 0) {
      if (!upvalCountOfParent || idx < 0 || idx >= upvalCountOfParent.maxReg) {
        fail(where, `upval ${u} captures missing parent register ${idx}`);
      }
    } else if (kind === 1) {
      if (!upvalCountOfParent || idx < 0 || idx >= upvalCountOfParent.upvals.length) {
        fail(where, `upval ${u} captures missing parent upvalue ${idx}`);
      }
    } else {
      fail(where, `upval ${u} has bad kind ${kind}`);
    }
  }
  // Root chunk has no upvalues.
  if (isRoot && proto.upvals.length !== 0) fail(where, "root proto cannot have upvalues");

  const code = proto.code;
  const n = code.length;
  const nk = proto.k.length;
  const nu = proto.upvals.length;
  const nc = proto.protos.length;
  for (let i = 0; i < n; i++) {
    const ins = code[i];
    if (!Array.isArray(ins) || ins.length !== 4) fail(where, `instruction ${i} malformed`);
    const [op, a, b, c] = ins;
    const kind = SPEC[op];
    if (!kind) fail(where, `instruction ${i} unknown opcode ${op}`);
    if (!Number.isInteger(a) || !Number.isInteger(b) || !Number.isInteger(c)) {
      fail(where, `instruction ${i} has non-integer operand`);
    }
    const ops = [a, b, c];
    for (let slot = 0; slot < 3; slot++) {
      const k = kind[slot];
      const v = ops[slot];
      if (k === "-") {
        // Must still be an integer (checked above); zero is not required.
        continue;
      }
      // RETURN with count 0 returns no values and never indexes R[a], so its
      // base slot (the frame top) may equal maxReg.
      if (k === "r" && !(op === OP.RETURN && b === 0)) {
        checkReg(where, v, i, proto.maxReg, slot === 0 ? "a" : slot === 1 ? "b" : "c");
      } else if (k === "rb") {
        if (v < 0 || v + 3 >= proto.maxReg) fail(where, `instruction ${i} base register ${v} out of range`);
      } else if (k === "rc") {
        // CLOSE can name the current register watermark, at or above maxReg.
        if (v < 0 || v > MAX_REGS) fail(where, `instruction ${i} close base ${v} out of range`);
      } else if (k === "k") {
        if (v < 0 || v >= nk) fail(where, `instruction ${i} constant index ${v} outside 0..${nk - 1}`);
      } else if (k === "u") {
        if (v < 0 || v >= nu) fail(where, `instruction ${i} upvalue index ${v} outside 0..${nu - 1}`);
      } else if (k === "c") {
        if (v < 0 || v >= nc) fail(where, `instruction ${i} child proto ${v} outside 0..${nc - 1}`);
      } else if (k === "j") {
        const target = i + 1 + v;
        if (target < 0 || target >= Math.max(1, n)) {
          fail(where, `instruction ${i} jump target ${target} outside 0..${n - 1}`);
        }
      } else if (k === "i") {
        // integer literal: range sanity only
        if (v < -100000000 || v > 100000000) fail(where, `instruction ${i} literal ${v} out of range`);
      }
    }
    // Cross-operand structural checks.
    if (op === OP.SELF) {
      if (b !== a + 1) fail(where, `instruction ${i} SELF expects b = a + 1`);
    }
    if (op === OP.FORCALL) {
      // CALL base holds function, state, control: a..a+2 must exist.
      if (a + 2 >= proto.maxReg) fail(where, `instruction ${i} FORCALL base needs 3 registers`);
    }
  }
  for (let i = 0; i < proto.protos.length; i++) {
    checkProto(proto.protos[i], `${path}.${i}`, false, proto);
  }
}

export function verifyTree(root) {
  if (!root || typeof root !== "object") throw new Error("verify: missing root proto");
  checkProto(root, "proto", true, null);
  return { protos: countProtos(root), instructions: countCode(root) };
}

function countProtos(p) {
  let n = 1;
  for (const c of p.protos || []) n += countProtos(c);
  return n;
}

function countCode(p) {
  let n = p.code ? p.code.length : 0;
  for (const c of p.protos || []) n += countCode(c);
  return n;
}
