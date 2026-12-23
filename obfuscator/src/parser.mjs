// Recursive-descent Lua/Luau parser → plain-object AST.

import { lex, LuaError } from "./lexer.mjs";

const BIN_PRIO = {
  or: [1, 1],
  and: [2, 2],
  "<": [3, 3], ">": [3, 3], "<=": [3, 3], ">=": [3, 3], "~=": [3, 3], "==": [3, 3],
  "|": [4, 4],
  "~": [5, 5],
  "&": [6, 6],
  "<<": [7, 7], ">>": [7, 7],
  "..": [9, 8],
  "+": [10, 10], "-": [10, 10],
  "*": [11, 11], "/": [11, 11], "//": [11, 11], "%": [11, 11],
  "^": [14, 13],
};
const RIGHT = 13;
const UNARY = 12;

const BLOCK_END = new Set(["end", "else", "elseif", "until"]);

// Tokens that can begin a type expression; used only to bound skipping.
const TYPE_STMT_START = new Set([
  "local", "return", "if", "while", "for", "repeat", "do", "function", "break",
  "end", "else", "elseif", "until",
]);

export function parse(source) {
  const toks = lex(source);
  let p = 0;
  // Dialect-relevant syntax sightings (feature name + line), checked by
  // dialects.mjs against the requested language target.
  const features = [];
  const note = (feature, line) => features.push({ feature, line: line || peek().line });
  const peek = (off = 0) => toks[Math.min(p + off, toks.length - 1)];
  const next = () => toks[p++];
  const at = (t, v) => {
    const k = toks[p];
    return k.t === t && (v === undefined || k.v === v);
  };
  const atOp = (v) => at("op", v);
  const atKw = (v) => at("kw", v);
  const accept = (t, v) => (at(t, v) ? next() : null);
  const acceptOp = (v) => (atOp(v) ? next() : null);
  const acceptKw = (v) => (atKw(v) ? next() : null);
  const fail = (msg, tok = peek()) => {
    throw new LuaError(`${msg} (got '${tok.v}')`, tok.line);
  };
  const expect = (t, v) => {
    if (!at(t, v)) fail(`'${v}' expected`);
    return next();
  };
  const expectOp = (v) => expect("op", v);
  const expectKw = (v) => expect("kw", v);

  // ── type annotations (Luau) ──────────────────────────────────────────────
  // We don't type-check, so types are skipped. Brackets are balanced and the
  // scan stops at the first depth-0 token that can legally follow a type.
  function skipType(stops, newlineStops = false) {
    let depth = 0;
    let last = peek();
    while (true) {
      const t = peek();
      if (t.t === "eof") return;
      // A return type is followed by a statement keyword (`return`, `local`,
      // `end`, ...). Stop on it even when the body starts on the same line.
      const startsStatement =
        newlineStops &&
        depth === 0 &&
        t.t === "kw" &&
        (t.v === "end" || t.v === "return" || t.v === "local" || t.v === "if" || t.v === "for" || t.v === "while" || t.v === "repeat" || t.v === "function" || t.v === "do" || t.v === "break");
      if (depth === 0 && (stops.has(t.v) || startsStatement)) return;
      next();
      last = t;
      if (t.t !== "op") continue;
      if (t.v === "(" || t.v === "{" || t.v === "[" || t.v === "<") depth++;
      else if (t.v === ")" || t.v === "}" || t.v === "]" || t.v === ">") {
        if (depth === 0) return;
        depth--;
      } else if (t.v === ">>") {
        if (depth < 2) return;
        depth -= 2;
      }
    }
  }

  function looksLikeTypeAlias() {
    // `type Name...` or `export type Name...`
    const k0 = peek();
    if (k0.t !== "name") return false;
    if (k0.v === "type" && peek(1).t === "name" && peek(1).v !== "function") return true;
    if (k0.v === "export" && peek(1).t === "name" && peek(1).v === "type" && peek(2).t === "name") {
      return true;
    }
    return false;
  }

  function skipTypeAlias() {
    note("type-alias", peek().line);
    if (peek().v === "export") next();
    next(); // type
    if (at("name")) next(); // alias name
    if (atOp("<")) skipAngleGroup();
    if (acceptOp("=")) {
      // Type body: stop at a keyword at depth 0 (the next statement) or at a
      // token that cannot belong to a type.
      let depth = 0;
      let lastLine = peek().line;
      while (true) {
        const t = peek();
        if (t.t === "eof") return;
        if (depth === 0) {
          if (t.t === "kw") return;
          if (
            t.t === "op" &&
            !["{", "}", "(", ")", "[", "]", "<", ">", ">>", "|", "&", "?", ".", ",", "->", ":", "..."].includes(t.v)
          ) {
            return;
          }
          if (t.line > lastLine && t.t === "name") return;
        }
        next();
        lastLine = t.line;
        if (t.t !== "op") continue;
        if (t.v === "{" || t.v === "(" || t.v === "[" || t.v === "<") depth++;
        else if (t.v === "}" || t.v === ")" || t.v === "]" || t.v === ">") depth = Math.max(0, depth - 1);
        else if (t.v === ">>") depth = Math.max(0, depth - 2);
      }
    }
  }

  // ── expressions ──────────────────────────────────────────────────────────
  function parseFunction() {
    // Callers that already consumed the `function` keyword leave us on `<` or `(`.
    const fnLine = (p > 0 ? toks[p - 1].line : peek().line) || peek().line;
    if (atKw("function")) next();
    // generic parameters: function f<T, U>(...)
    if (atOp("<")) { note("generics"); skipAngleGroup(); }
    expectOp("(");
    const params = [];
    let vararg = false;
    if (!atOp(")")) {
      for (;;) {
        if (acceptOp("...")) {
          vararg = true;
          if (acceptOp(":")) { note("type-annotation"); skipType(new Set([")", ","]), false); }
          break;
        }
        const name = expect("name").v;
        params.push(name);
        if (acceptOp(":")) { note("type-annotation"); skipType(new Set([",", ")" ])); }
        if (!acceptOp(",")) break;
      }
    }
    expectOp(")");
    if (acceptOp(":")) { note("type-annotation"); skipType(new Set(["end"]), true); }
    const body = parseBlock();
    expectKw("end");
    return { k: "Function", params, vararg, body, line: fnLine };
  }

  function skipAngleGroup() {
    expectOp("<");
    let depth = 1;
    while (depth > 0) {
      const t = next();
      if (t.t === "eof") fail("unterminated generic list", t);
      if (t.v === "<") depth++;
      else if (t.v === ">") depth--;
      else if (t.v === ">>") depth = Math.max(0, depth - 2);
    }
  }

  function parseTable() {
    expectOp("{");
    const fields = [];
    while (!atOp("}")) {
      if (atOp("[")) {
        next();
        const key = parseExp(0);
        expectOp("]");
        expectOp("=");
        fields.push({ type: "key", key, value: parseExp(0) });
      } else if (at("name") && peek(1).t === "op" && peek(1).v === "=") {
        const name = next().v;
        next();
        fields.push({ type: "named", name, value: parseExp(0) });
      } else {
        fields.push({ type: "array", value: parseExp(0) });
      }
      if (!acceptOp(",") && !acceptOp(";")) break;
    }
    expectOp("}");
    return { k: "Table", fields };
  }

  function parseArgs() {
    if (atOp("(")) {
      next();
      const args = atOp(")") ? [] : parseExpList();
      expectOp(")");
      return args;
    }
    if (atOp("{")) return [parseTable()];
    if (at("str")) return [{ k: "String", v: next().v }];
    if (at("istart")) return [parseInterp()];
    fail("function arguments expected");
  }

  /** Skip the type half of a Luau `expr :: Type` assertion. */
  function skipTypeAssertion() {
    let depth = 0;
    let lastLine = peek().line;
    while (true) {
      const t = peek();
      if (t.t === "eof") return;
      if (depth === 0) {
        if (t.t === "kw") return;
        if (t.t === "op" && !(t.v === "." || t.v === "?" || t.v === "|" || t.v === "&" || t.v === "<" || t.v === "(" || t.v === "{" || t.v === "[" || t.v === "->")) {
          return;
        }
        if (t.line > lastLine && t.t === "name") return; // a new statement on the next line
      }
      next();
      lastLine = t.line;
      if (t.t !== "op") continue;
      if (t.v === "<" || t.v === "(" || t.v === "{" || t.v === "[") depth++;
      else if (t.v === "}" || t.v === "]" || t.v === ")") {
        if (depth === 0) return;
        depth--;
      } else if (t.v === ">") {
        if (depth === 0) return;
        depth--;
      } else if (t.v === ">>") {
        depth = Math.max(0, depth - 2);
      }
    }
  }

  function parseInterp() {
    const first = next();
    const parts = [first.v];
    let more = true;
    while (more) {
      parts.push(parseExp(0));
      const mark = expect("imark");
      parts.push(mark.v);
      more = mark.more;
    }
    return { k: "Interp", parts };
  }

  function parseSuffixed() {
    let e;
    if (at("name")) e = { k: "Name", v: next().v };
    else if (at("istart")) e = parseInterp();
    else if (atOp("(")) {
      next();
      const inner = parseExp(0);
      expectOp(")");
      e = { k: "Paren", e: inner };
    } else fail("unexpected symbol");

    for (;;) {
      // `x :: T` is a type assertion; `::label::` is a goto label and must
      // not be swallowed by the type skipper.
      if (atOp("::") && !(peek(1).t === "name" && peek(2).t === "op" && peek(2).v === "::")) {
        note("type-assertion", peek().line);
        next();
        skipTypeAssertion();
        continue;
      }
      if (atOp(".")) {
        next();
        e = { k: "Field", obj: e, name: expect("name").v };
      } else if (atOp("[")) {
        next();
        const key = parseExp(0);
        expectOp("]");
        e = { k: "Index", obj: e, key };
      } else if (atOp(":")) {
        next();
        const name = expect("name").v;
        const args = parseArgs();
        e = { k: "MethodCall", obj: e, name, args };
      } else if (atOp("(") || atOp("{") || at("str") || at("istart")) {
        const args = parseArgs();
        e = { k: "Call", fn: e, args };
      } else return e;
    }
  }

  function parseSimple() {
    const t = peek();
    if (t.t === "num") { next(); return { k: "Number", v: t.v }; }
    if (t.t === "str") { next(); return { k: "String", v: t.v }; }
    if (t.t === "kw") {
      switch (t.v) {
        case "nil": next(); return { k: "Nil" };
        case "true": next(); return { k: "True" };
        case "false": next(); return { k: "False" };
        case "function": return parseFunction();
        case "if": return parseIfExpr();
        default: fail("unexpected keyword");
      }
    }
    if (atOp("...")) { next(); return { k: "Vararg" }; }
    if (atOp("{")) return parseTable();
    return parseSuffixed();
  }

  function parseIfExpr() {
    note("if-expr");
    expectKw("if");
    const clauses = [{ cond: parseExp(0) }];
    expectKw("then");
    clauses[0].value = parseExp(0);
    while (acceptKw("elseif")) {
      const cond = parseExp(0);
      expectKw("then");
      clauses.push({ cond, value: parseExp(0) });
    }
    let elseBody = null;
    if (acceptKw("else")) elseBody = parseExp(0);
    return { k: "IfExpr", clauses, elseBody };
  }

  function parseUnary() {
    if (at("op") && (peek().v === "-" || peek().v === "#" || peek().v === "~")) {
      const op = next().v;
      // In Lua, a unary operator binds looser than ^, so -x^2 is -(x^2).
      return { k: "Un", op, e: parseSub(UNARY) };
    }
    if (atKw("not")) {
      next();
      return { k: "Un", op: "not", e: parseSub(UNARY) };
    }
    return parseSimple();
  }

  function parseSub(limit) {
    let left = parseUnary();
    for (;;) {
      const t = peek();
      if (t.t !== "op" && t.t !== "kw") break;
      const prio = BIN_PRIO[t.v];
      if (!prio || prio[0] <= limit) break;
      next();
      const right = parseSub(prio[1]);
      if (t.v === "and" || t.v === "or") left = { k: "Logic", op: t.v, l: left, r: right };
      else left = { k: "Bin", op: t.v, l: left, r: right };
    }
    return left;
  }

  function parseExp(limit = 0) {
    return parseSub(limit);
  }

  function parseExpList() {
    const list = [parseExp(0)];
    while (acceptOp(",")) list.push(parseExp(0));
    return list;
  }

  // ── statements ───────────────────────────────────────────────────────────
  function parseReturn() {
    const tok = expectKw("return");
    const exprs = atOp(";") || at("eof") || (at("kw") && BLOCK_END.has(peek().v)) ? [] : parseExpList();
    acceptOp(";");
    return { k: "Return", exprs, line: tok.line };
  }

  function isAssignable(e) {
    return e.k === "Name" || e.k === "Index" || e.k === "Field";
  }

  const COMPOUND = new Set(["+=", "-=", "*=", "/=", "//=", "%=", "^=", "..=", "&=", "|="]);

  function parseExprStat() {
    const start = p;
    const first = parseSuffixed();
    if (first.k === "Call" || first.k === "MethodCall") {
      if (!atOp("=") && !atOp(",")) return { k: "CallStat", expr: first, line: first.line };
    }
    if (at("op") && COMPOUND.has(peek().v)) {
      if (!isAssignable(first)) fail("cannot assign to this expression");
      const op = next().v;
      return { k: "Compound", target: first, op: op.slice(0, -1), expr: parseExp(0) };
    }
    const targets = [first];
    while (acceptOp(",")) targets.push(parseSuffixed());
    for (const t of targets) if (!isAssignable(t)) fail("cannot assign to this expression");
    expectOp("=");
    const exprs = parseExpList();
    return { k: "Assign", targets, exprs };
  }

  function parseStatement() {
    const firstLine = peek().line;
    const st = parseStatementInner();
    if (st && st.line === undefined) st.line = firstLine;
    return st;
  }

  function parseStatementInner() {
    const tok = peek();
    if (tok.t === "op" && tok.v === ";") { next(); return null; }
    if (tok.t === "op" && tok.v === "::") {
      note("label", tok.line);
      next();
      const name = expect("name").v;
      expectOp("::");
      return { k: "Label", name };
    }
    if (tok.t === "kw") {
      switch (tok.v) {
        case "local": {
          next();
          if (acceptKw("function")) {
            const name = expect("name").v;
            const func = parseFunction(); // keyword already consumed
            return { k: "LocalFunction", name, func };
          }
          const names = [];
          for (;;) {
            const name = expect("name").v;
            if (atOp("<")) { note("attribute"); skipAngleGroup(); } // <const> / <close>
            if (acceptOp(":")) { note("type-annotation"); skipType(new Set(["=", ",", ";"])); }
            names.push(name);
            if (!acceptOp(",")) break;
          }
          let exprs = [];
          if (acceptOp("=")) exprs = parseExpList();
          return { k: "Local", names, exprs };
        }
        case "function": {
          next();
          const name = parseFuncName();
          const func = parseFunction();
          return { k: "FunctionDecl", target: name.target, method: name.method, func };
        }
        case "if": {
          next();
          const clauses = [];
          let cond = parseExp(0);
          expectKw("then");
          clauses.push({ cond, body: parseBlock() });
          while (acceptKw("elseif")) {
            cond = parseExp(0);
            expectKw("then");
            clauses.push({ cond, body: parseBlock() });
          }
          let elseBody = null;
          if (acceptKw("else")) elseBody = parseBlock();
          expectKw("end");
          return { k: "If", clauses, elseBody };
        }
        case "while": {
          next();
          const cond = parseExp(0);
          expectKw("do");
          const body = parseBlock();
          expectKw("end");
          return { k: "While", cond, body };
        }
        case "do": {
          next();
          const body = parseBlock();
          expectKw("end");
          return { k: "Do", body };
        }
        case "repeat": {
          next();
          const body = parseBlock();
          expectKw("until");
          const cond = parseExp(0);
          return { k: "Repeat", body, cond };
        }
        case "for": {
          next();
          const first = expect("name").v;
          if (acceptOp(":")) { note("type-annotation"); skipType(new Set(["=", ",", "in"])); }
          if (acceptOp("=")) {
            const start = parseExp(0);
            expectOp(",");
            const stop = parseExp(0);
            let step = null;
            if (acceptOp(",")) step = parseExp(0);
            expectKw("do");
            const body = parseBlock();
            expectKw("end");
            return { k: "ForNum", name: first, start, stop, step, body };
          }
          const names = [first];
          while (acceptOp(",")) {
            names.push(expect("name").v);
            if (acceptOp(":")) { note("type-annotation"); skipType(new Set([",", "in"])); }
          }
          expectKw("in");
          const exprs = parseExpList();
          expectKw("do");
          const body = parseBlock();
          expectKw("end");
          return { k: "ForIn", names, exprs, body };
        }
        case "break": next(); return { k: "Break" };
        case "return": return parseReturn();
        default: fail("unexpected keyword");
      }
    }
    if (tok.t === "name") {
      if (looksLikeTypeAlias()) {
        skipTypeAlias();
        return null;
      }
      if (tok.v === "continue" && isContinueStatement()) {
        next();
        return { k: "Continue" };
      }
      if (tok.v === "goto" && peek(1).t === "name") {
        note("goto", tok.line);
        next();
        return { k: "Goto", name: next().v };
      }
    }
    return parseExprStat();
  }

  function isContinueStatement() {
    // `continue` is contextual in Luau: it is only a statement when it is not
    // followed by something that would extend it into an expression.
    const n = peek(1);
    if (n.t === "eof") return true;
    if (n.t === "op") {
      return !(
        n.v === "=" || n.v === "," || n.v === "." || n.v === "[" || n.v === "(" ||
        n.v === ":" || n.v === "{" || n.v === "+=" || n.v === "-=" || n.v === "*=" ||
        n.v === "/=" || n.v === "//=" || n.v === "%=" || n.v === "^=" || n.v === "..="
      );
    }
    if (n.t === "str") return false; // continue "x"() call sugar, extremely unlikely
    if (n.t === "kw" && (n.v === "and" || n.v === "or")) return false;
    return true;
  }

  function parseFuncName() {
    let e = { k: "Name", v: expect("name").v };
    while (atOp(".")) {
      next();
      e = { k: "Field", obj: e, name: expect("name").v };
    }
    let method = null;
    if (acceptOp(":")) {
      method = expect("name").v;
      e = { k: "Field", obj: e, name: method };
    }
    return { target: e, method };
  }

  function parseBlock() {
    const body = [];
    while (!at("eof") && !(at("kw") && BLOCK_END.has(peek().v))) {
      if (atKw("return")) {
        body.push(parseReturn());
        // `return` must end the block; allow stray semicolons after it.
        while (acceptOp(";"));
        break;
      }
      const st = parseStatement();
      if (st) body.push(st);
    }
    return body;
  }

  const body = [];
  while (!at("eof")) {
    if (atKw("return")) {
      body.push(parseReturn());
      while (acceptOp(";"));
      if (!at("eof")) fail("unexpected statement after return");
      break;
    }
    if (at("op") && peek().v === ";") { next(); continue; }
    const st = parseStatement();
    if (st) body.push(st);
  }
  const chunk = { k: "Chunk", body };
  // Non-enumerable so JSON/equality checks on the AST stay unchanged.
  Object.defineProperty(chunk, "_features", { value: features, enumerable: false });
  return chunk;
}
