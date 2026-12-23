// Opcode list. Order here is the compiler-side numbering; the serializer
// permutes it per build so the emitted numbers carry no meaning.
export const OPNAMES = [
  "MOVE", "LOADK", "LOADNIL", "LOADBOOL", "VARARG",
  "GETGLOBAL", "SETGLOBAL", "GETUPVAL", "SETUPVAL",
  "GETTABLE", "SETTABLE", "GETFIELD", "SETFIELD", "SETINT", "SELF",
  "NEWTABLE", "SETLIST", "APPENDMULTI", "APPEND1",
  "ADD", "SUB", "MUL", "DIV", "IDIV", "MOD", "POW", "CONCAT",
  "UNM", "NOT", "LEN", "BNOT", "BAND", "BOR", "BXOR", "SHL", "SHR",
  "EQ", "NE", "LT", "LE", "GT", "GE",
  "JMP", "JMPF", "JMPT", "JMPNIL",
  "CALL", "CALLU", "RETURN", "CLOSURE", "CLOSE",
  "FORPREP", "FORLOOP", "FORCALL",
  "ADDK", "SUBK", "MULK", "DIVK", "IDIVK", "MODK", "POWK",
  "LTK", "LEK", "GTK", "GEK", "EQK", "NEK",
  // Control-flow flattening pseudo-ops: only emitted by encode.mjs after the
  // linear compiler output has been split into dispatched basic blocks.
  "BR", "BRF", "BRT", "BRNIL", "FORPREPX", "FORLOOPX", "FALL",
  // Opaque-predicate branch variants: behave like BRF/BRT/BRNIL after a
  // runtime guard on (__SA + tkey) % 251 == opq.
  "BRFO", "BRTO", "BRNILO",
];

export const OP = Object.fromEntries(OPNAMES.map((n, i) => [n, i]));
