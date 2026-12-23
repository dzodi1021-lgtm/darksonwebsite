# Architecture

## Pipeline (current implementation)

```
source
  → lexer (src/lexer.mjs)
  → parser (src/parser.mjs)            ── records dialect-relevant syntax features
  → dialect check (src/dialects.mjs)   ── auto | lua51 | lua54 | luau
  → semantic analysis (src/semantics.mjs)
  → compiler (src/compiler.mjs)        ── register VM bytecode
  → build-time verifier (src/verify.mjs)
  → optimizer (src/optimize.mjs)       ── optional CFG dataflow / DCE / inlining
  → verifier again
  → seal / protection (src/encode.mjs) ── superop fusion, CFF, opaque branches,
                                          masked constants, encryption, container v2
  → runtime (src/runtime/*.lua assembled + renamed)
```

`src/index.mjs` is the orchestrator and public API. `src/config.mjs` resolves every option and rejects unknown keys or invalid values before any work happens.

## Modules

| Module | Role |
|---|---|
| `ops.mjs` | 77 opcodes: 0–66 compiler bytecode, 67–76 CFF pseudo-ops (77 base ids) |
| `lexer.mjs` | Byte-oriented Lua/Luau tokenizer with line numbers |
| `parser.mjs` | Recursive-descent AST parser; Luau syntax lowered or annotated; non-enumerable `_features` list for dialect validation |
| `dialects.mjs` | Feature sets `lua51` ⊂ `lua54`, `luau`; `auto` reports dominant dialect; unsupported feature → located error |
| `semantics.mjs` | Independent pass: scopes, locals, upvalue capture chains, globals, vararg legality, loop depth (`break`/`continue`), per-function label/goto resolution. Results attached as hidden `_sem` |
| `compiler.mjs` | AST to register machine; closures use heap cells when captured; upvalue descriptors; line tracking; goto scope validation |
| `verify.mjs` | Static invariant checker on the finalized proto tree: operand kinds per opcode (register/constant/upvalue/child proto/relative jump), upvalue descriptor bounds, line table length, register/constant bounds, SELF/FORCALL structure |
| `optimize.mjs` | CFG forward constant-propagation dataflow + folding across blocks, liveness-based pure-write DCE, leaf-function inlining, jump threading, unreachable elimination and compaction; children first, 12-round fixed point |
| `encode.mjs` | Superopcode selection/fusion, per-proto serialization, opcode/constant permutation, CFF flattening with mid-block splitting and opaque branches, masked constant tags, cipher layers, container v2 meta header, runtime mangling |
| `runtime/*.lua` | 10 ordered fragments; assembled before mangling |

## Optimizer detail (`src/optimize.mjs`)

- **Constant propagation**: forward dataflow over the bytecode CFG; values of `LOADK`/`LOADBOOL`/`LOADNIL`/`MOVE`/`NOT` flow through blocks that contain no side-effecting opcode and are killed at any instruction that can call a metamethod, closure or error handler.
- **Folding**: arithmetic (`ADD`…`POW`, `*K` forms), `UNM`, `NOT`, comparisons (register and constant forms) and constant conditional branches fold when operands are proven primitives; results are interned into the constant pool or `LOADBOOL`.
- **DCE**: backward liveness over the CFG removes pure writes whose destination register is dead; cell-mode prototypes (captured locals) treat every side-effecting instruction as reading/writing all registers and stay conservative.
- **Inlining**: a local function bound by one `CLOSURE` in a prototype, with no upvalues, no nested prototypes, no varargs, ≤80 instructions, ≤40 registers, fixed-arity calls/returns and a supported opcode set, is inlined at up to 16 fixed-shape `CALL` sites per parent (≤220 added instructions per parent) into registers allocated above the caller's `maxReg` (limit 250). Calls to captured or mutated closures are never inlined (reaching-closure analysis).
- **Jump threading / compaction**: unconditional `JMP` chains are followed (bounded); unreachable instructions, pure-op removal, `JMP`-to-next elimination and relative-offset recomputation complete the loop.

## Runtime fragments

| Fragment | Contents |
|---|---|
| `01-preamble.lua` | Captured globals, original-environment table, globals declaration |
| `02-meta.lua` | Container v2 header decode, alphabet/order/key-share/checksum/canonical opcode loading, superop table validation |
| `03-xor.lua` | Arithmetic XOR8/XOR16 tables (Luau-safe, Lua 5.4-safe) |
| `04-ciphers.lua` | Rebuild 8 build secrets from 3 arithmetic shares |
| `05-sbox.lua` | Per-build S-box and inverse |
| `06-stream.lua` | Dual 16-bit LCG cipher with byte feedback |
| `07-adler.lua` | Adler-32 integrity check |
| `08-guard.lua` | Bitwise ops, comparison helpers, thread frame stack, `__guard` (debug/hook/metatable/core-primitive checks + per-build flavour), error mapping/interception |
| `09-loader.lua` | Base64 decode, blob cipher, payload integrity, prototype decode + validation (opcode table 77+N, superop ids, constant tags 8/9, opaque predicate), CFF token graph validation, `__install` |
| `10-exec.lua` | Cell interpreter, flat interpreter, fixed-arity wrappers, coroutine wrappers, top-level run |

## Interpreter model

Each prototype runs in one of two interpreters chosen at seal time (`flat` flag derived from whether any local is captured):

- **Flat** (`__execFlat`): registers hold plain Lua values in a 1-based array; fastest path, used when no closure can alias locals.
- **Cell** (`__execCell`): registers hold `{value}` cells so closures share mutable locals.

Both interpreters execute CFF dispatcher ops (`BR`, `BRF`, `BRT`, `BRNIL`, `BRFO`, `BRTO`, `BRNILO`, `FORPREPX`, `FORLOOPX`, `FALL`), superopcodes (canonical ids > 4095 dispatched through the per-build `__SUP` kind map) and non-flattened original opcodes (`cff: "none"`). Frame records `{proto, pc}` are pushed to a coroutine-keyed shadow stack for line mapping.

## Gap / technical debt

- The optimizer runs directly on the bytecode CFG after register allocation in the compiler; there is not yet a separate linear-scan register allocator or independent high-level IR/SSA layer. `LOADINT`/`LOADFLOAT`/`TAILCALL`/`THROW`/`CHECK`/`NOP` opcodes from the target architecture are not implemented; constants continue to live in the constant pool.
- Inlining is deliberately conservative: recursive calls, methods, upvalue-capturing closures and multi-result call shapes are left untouched; no cross-function constant propagation or loop-invariant code motion yet.
- Dialect validation is syntactic feature-presence checking, not a complete per-version semantics checker (e.g. it does not reject every Lua 5.4-only library call in `lua51` mode).
- Runtime verification is load-time structural validation plus periodic guard checks; there is no per-instruction runtime bounds check inside the hot loop (kept out for speed; static verifier guarantees internal bytecode).
