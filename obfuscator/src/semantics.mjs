// Semantic analysis: lexical scopes, locals, upvalue capture chains, globals,
// varargs use, loop context and label/goto validation. Independent of the
// compiler so it can serve as an oracle and as the front half of a future IR
// pipeline. Results are attached as non-enumerable `_sem` properties.

function hidden(obj, key, value) {
  Object.defineProperty(obj, key, { value, enumerable: false, configurable: true });
}

class FnCtx {
  constructor(parent, node, vararg) {
    this.parent = parent;
    this.node = node;
    this.vararg = vararg;
    this.scopes = [];
    this.locals = [];        // {id, name, depth, captured}
    this.upvals = [];        // {name, from: [0, localId] | [1, upvalIndex], captured}
    this.upvalByName = new Map();
    this.gotoLabels = new Map();
    this.pendingGotos = [];
    this.loopDepth = 0;
    this.nextId = 1;
  }
}

function isAssignableName(e) {
  return e && e.k === "Name";
}

export function analyze(ast) {
  if (!ast || ast.k !== "Chunk") throw new Error("semantics: expected Chunk AST");
  const globals = new Set();
  let fnCounter = 0;

  function pushScope(f) { f.scopes.push(new Map()); }
  function popScope(f) { f.scopes.pop(); }

  function declareLocal(f, name, extra = {}) {
    const local = { id: f.nextId++, name, depth: f.scopes.length, captured: false, ...extra };
    f.scopes[f.scopes.length - 1].set(name, local);
    f.locals.push(local);
    return local;
  }

  function findLocal(f, name) {
    for (let i = f.scopes.length - 1; i >= 0; i--) {
      const local = f.scopes[i].get(name);
      if (local) return local;
    }
    return null;
  }

  // Resolve `name` through the upvalue chain. Returns
  // {kind:"local", local} | {kind:"upvalue", index} | {kind:"global"}.
  function resolve(f, name, useNode) {
    const local = findLocal(f, name);
    if (local) {
      if (useNode) hidden(useNode, "_sem", { kind: "local", id: local.id, name });
      return { kind: "local", local };
    }
    if (f.parent) {
      const up = f.upvalByName.get(name);
      if (up !== undefined) {
        if (useNode) hidden(useNode, "_sem", { kind: "upvalue", index: up, name });
        return { kind: "upvalue", index: up };
      }
      const res = resolve(f.parent, name, null);
      if (res.kind === "global") {
        if (useNode) hidden(useNode, "_sem", { kind: "global", name });
        globals.add(name);
        return res;
      }
      let from;
      if (res.kind === "local") {
        // Captured: the variable now lives in a closure cell.
        res.local.captured = true;
        from = [0, res.local.id];
      } else {
        f.parent.upvals[res.index].captured = true;
        from = [1, res.index];
      }
      const index = f.upvals.length;
      f.upvals.push({ name, from, captured: false });
      f.upvalByName.set(name, index);
      if (useNode) hidden(useNode, "_sem", { kind: "upvalue", index, name });
      return { kind: "upvalue", index };
    }
    if (useNode) hidden(useNode, "_sem", { kind: "global", name });
    globals.add(name);
    return { kind: "global" };
  }

  function withFunction(node, params, vararg, body, outer) {
    fnCounter++;
    const f = new FnCtx(outer, node, vararg);
    pushScope(f);
    for (const p of params) declareLocal(f, p, { param: true });
    // Explicit `self` for method declarations is recorded as a parameter too.
    for (const st of body) stmt(f, st);
    // Goto targets resolve per function, not per block.
    for (const g of f.pendingGotos) {
      if (!f.gotoLabels.has(g.name)) {
        throw new Error(`semantics: no visible label '${g.name}' for goto at line ${g.line}`);
      }
    }
    popScope(f);
    hidden(node, "_sem", {
      upvals: f.upvals.map((u) => ({ name: u.name, from: u.from, captured: u.captured })),
      locals: f.locals.map((l) => ({ id: l.id, name: l.name, captured: l.captured, param: !!l.param })),
      vararg: f.vararg,
      labels: [...f.gotoLabels.keys()],
    });
    return f;
  }

  function expr(f, e) {
    if (!e) return;
    switch (e.k) {
      case "Nil": case "True": case "False": case "Number": case "String":
        return;
      case "Vararg":
        if (!f.vararg) throw new Error(`semantics: cannot use '...' outside a vararg function (line ${e.line ?? "?"})`);
        return;
      case "Name":
        resolve(f, e.v, e);
        return;
      case "Paren": expr(f, e.e); return;
      case "Un": expr(f, e.e); return;
      case "Bin": expr(f, e.l); expr(f, e.r); return;
      case "Logic": expr(f, e.l); expr(f, e.r); return;
      case "Field": expr(f, e.obj); return;
      case "Index": expr(f, e.obj); expr(f, e.key); return;
      case "Call": expr(f, e.fn); for (const a of e.args) expr(f, a); return;
      case "MethodCall": expr(f, e.obj); for (const a of e.args) expr(f, a); return;
      case "Table":
        for (const fld of e.fields) {
          if (fld.type === "key") expr(f, fld.key);
          expr(f, fld.value);
        }
        return;
      case "Interp":
        for (const p of e.parts) if (p && typeof p === "object") expr(f, p);
        return;
      case "IfExpr":
        for (const c of e.clauses) { expr(f, c.cond); expr(f, c.value); }
        if (e.elseBody) expr(f, e.elseBody);
        return;
      case "Function": {
        withFunction(e, e.params || [], !!e.vararg, e.body || [], f);
        return;
      }
      default:
        throw new Error(`semantics: unknown expression kind '${e.k}'`);
    }
  }

  function exprList(f, list) {
    for (const e of list) expr(f, e);
  }

  function block(f, body) {
    pushScope(f);
    for (const st of body) stmt(f, st);
    popScope(f);
  }

  function assignTarget(f, t) {
    if (t.k === "Name") resolve(f, t.v, t);
    else if (t.k === "Field") expr(f, t.obj);
    else if (t.k === "Index") { expr(f, t.obj); expr(f, t.key); }
    else throw new Error("semantics: invalid assignment target");
  }

  function stmt(f, st) {
    if (!st) return;
    switch (st.k) {
      case "Local":
        // Initializers see the scope before the new locals are declared.
        exprList(f, st.exprs || []);
        for (const n of st.names) declareLocal(f, typeof n === "string" ? n : n.name);
        return;
      case "LocalFunction":
        declareLocal(f, st.name);
        withFunction(st.func, st.func.params || [], !!st.func.vararg, st.func.body || [], f);
        return;
      case "FunctionDecl": {
        assignTarget(f, st.target);
        const params = st.method ? ["self", ...(st.func.params || [])] : (st.func.params || []);
        withFunction(st.func, params, !!st.func.vararg, st.func.body || [], f);
        return;
      }
      case "Assign":
        // Targets are evaluated before the right-hand side.
        for (const t of st.targets) assignTarget(f, t);
        exprList(f, st.exprs);
        return;
      case "Compound":
        assignTarget(f, st.target);
        expr(f, st.expr);
        return;
      case "CallStat":
        expr(f, st.expr);
        return;
      case "Do":
        block(f, st.body);
        return;
      case "If":
        for (const c of st.clauses) { expr(f, c.cond); block(f, c.body); }
        if (st.elseBody) block(f, st.elseBody);
        return;
      case "While":
        expr(f, st.cond);
        f.loopDepth++; block(f, st.body); f.loopDepth--;
        return;
      case "Repeat":
        f.loopDepth++;
        pushScope(f);
        for (const s of st.body) stmt(f, s);
        expr(f, st.cond);
        popScope(f);
        f.loopDepth--;
        return;
      case "ForNum":
        expr(f, st.start); expr(f, st.stop);
        if (st.step) expr(f, st.step);
        f.loopDepth++;
        pushScope(f);
        declareLocal(f, st.name, { loop: true });
        for (const s of st.body) stmt(f, s);
        popScope(f);
        f.loopDepth--;
        return;
      case "ForIn":
        exprList(f, st.exprs);
        f.loopDepth++;
        pushScope(f);
        for (const n of st.names) declareLocal(f, n, { loop: true });
        for (const s of st.body) stmt(f, s);
        popScope(f);
        f.loopDepth--;
        return;
      case "Return":
        exprList(f, st.exprs || []);
        return;
      case "Break":
        if (f.loopDepth === 0) throw new Error(`semantics: break outside loop (line ${st.line ?? "?"})`);
        return;
      case "Continue":
        if (f.loopDepth === 0) throw new Error(`semantics: continue outside loop (line ${st.line ?? "?"})`);
        return;
      case "Label":
        if (f.gotoLabels.has(st.name)) {
          throw new Error(`semantics: duplicate label '${st.name}' (line ${st.line ?? "?"})`);
        }
        f.gotoLabels.set(st.name, st.line ?? 1);
        return;
      case "Goto":
        f.pendingGotos.push({ name: st.name, line: st.line ?? 1 });
        return;
      default:
        throw new Error(`semantics: unknown statement kind '${st.k}'`);
    }
  }

  const root = withFunction(ast, [], true, ast.body || [], null);
  return {
    functions: fnCounter,
    globals: [...globals].sort(),
    rootUpvals: root.upvals,
    rootLocals: root.locals,
  };
}
