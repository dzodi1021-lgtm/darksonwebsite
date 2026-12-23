# Astra Obfuscator

Lua / Luau bytecode-VM obfuscator, Luraph-style. Source is parsed, compiled to a custom register-machine bytecode, optimized, sealed into a v2 container (control-flow flattening, per-build ciphers, per-build superopcodes, opaque branches, masked constants, encrypted/split constants) and embedded in a self-contained Lua runtime. Output runs unchanged on **Roblox Luau** and **standard Lua 5.4** (5.3/5.2 too - the runtime avoids native bitwise operators and `string.pack`).

## Usage

```powershell
cd obfuscator
node src/cli.mjs ..\src\scripts\main.lua -o main.obf.lua
node src/cli.mjs input.lua -o output.lua --seed 1337 --preset max
node src/cli.mjs input.lua --config build.json --dialect luau --split-strings
node src/cli.mjs input.lua --no-superops --no-opaque-branches --no-mask-constants
```

Options (see `docs/config.md`):

- `-o, --out <file>` - output path (default: `<input>.obf.lua` next to the input)
- `--seed <n>` - deterministic seed; same seed + same options + same input => byte-identical output
- `--source <name>` - source label used in mapped runtime errors/tracebacks (default: input filename)
- `--preset fast|balanced|max` - protection profile (default `balanced`)
- `--dialect auto|lua51|lua54|luau` - accepted input language (default `auto`)
- `--cff none|map|encoded|mixed` - control-flow flattening mode
- `--decoys <n>` - decoy blocks per prototype (`-1` random 1..3, `0` none)
- `--guard-period <n>` - periodic guard interval, 50000..2000000 (default random per build)
- `--verifier shallow|strict` - strict re-verifies after optimization (default strict)
- `--no-optimize` - disable optimizer passes
- `--no-debug-lines` - omit line mapping
- `--split-strings` - split long string constants into encrypted chunks
- `--superop-count <n>` - superopcode kinds to fuse, 0..5 (0 disables; default random 2..5)
- `--no-superops` / `--superops` - disable/enable superopcode fusion
- `--no-opaque-branches` / `--opaque-branches` - disable/enable guarded opaque branch pseudo-ops
- `--no-mask-constants` / `--mask-constants` - disable/enable masked integer/double constant tags
- `--config <file.json>` - JSON object with the same option names (CLI flags override)
- `-h, --help`

Default output is `<input>.obf.lua`. `AstraObfuscator.exe` is the standalone Windows build of the same pipeline (no Node install needed); with no arguments it opens a file picker and writes `<input>.obf.lua` beside the input. Set `ASTRA_NO_MSG=1` to suppress the completion dialog.

## Tests

```powershell
npm test           # all five suites
npm run unit       # compiler/optimizer/config/container/superop unit checks
npm run fuzz       # differential fuzz + container mutation fuzz
npm run bench      # wall-time comparison vs native Luau
```

Current totals on this machine: Luau differential 129/129, Lua 5.4 (wasmoon) 30/30, security 28/28, unit 131/131, fuzz 87/87.

## Pipeline

```
lexer → parser → dialect check → semantics → compiler → verifier
      → optimizer → verifier → seal (superops, CFF, opaque branches,
        masked constants, ciphers, container v2) → runtime (10 fragments, mangled)
```

- **Compiler**: register-machine bytecode with closures/upvalues, multi-return calls, numeric/generic `for`, Luau syntax lowering, compile-time `goto` scope validation.
- **Optimizer**: CFG forward constant propagation and folding across blocks, liveness-based dead-code elimination of pure writes, leaf-function inlining (no upvalues/varargs/nested protos, ≤80 instructions, ≤40 registers, capped sites/growth), jump threading, unreachable elimination and compaction.
- **Seal**: per-build random selection of 2–5 superopcode kinds with canonical wire ids in `4096..65535`, fused before flattening; per-proto CFF mode (none/map/encoded, mixed picks randomly); mid-block leader splitting; opaque branch variants guarded by `xor16(SA, tkey) % 251 == opq`; masked integer/double constant tags 8/9; per-proto and outer stream ciphers + S-box; shuffled base64 alphabet; split encrypted string constants; randomized decoy blocks; random runtime identifier mangling; 11 secrets as 3 arithmetic shares.
- **Runtime**: 10 ordered Lua fragments (`src/runtime/01-preamble.lua` … `10-exec.lua`) assembled before mangling; flat interpreter for prototypes without captured locals and cell interpreter for captured ones; both implement the full 77-opcode ISA, CFF pseudo-ops, opaque branches and superopcodes. Per-coroutine shadow frame stack maps errors back to source lines.
- **Guard**: refuses debug hooks, wrapped/foreign `pcall`/`xpcall`/`error`/`assert`/`debug`/`coroutine`/library primitives, string metatable replacement; verifies core-primitive identity; runs a per-build flavour probe set; periodic re-check at a randomized/configured interval.

## Compatibility

Input dialects: Lua 5.1, Lua 5.4 and Luau via `--dialect` (`auto` detects and reports). Unsupported syntax is rejected with a located `dialect <name>: '<feature>' at line N is not supported` error before compilation. Hosts: Roblox Luau (official `luau.exe` 0.751 in tests), Lua 5.4 (wasmoon tests), Lua 5.3/5.2 where available. Runtime is Lua 5.1-host syntax-safe: arithmetic-only bitwise/XOR, no `goto`, no native bitwise operators, no `string.pack`, no `//`. See `docs/compatibility.md`.

## Project layout

```
src/
  ops.mjs          opcode table (77 base ids incl. opaque branch variants)
  lexer.mjs        tokenizer with line tracking
  parser.mjs       AST parser, dialect feature recording
  dialects.mjs     lua51/lua54/luau feature sets and validation
  semantics.mjs    scopes, upvalues, globals, loop/label/goto analysis
  compiler.mjs     AST → register VM bytecode
  verify.mjs       static bytecode verifier
  optimize.mjs     CFG dataflow, folding, DCE, inlining, threading, compaction
  encode.mjs       superops, CFF, opaque branches, masked constants, ciphers, container v2, mangler
  config.mjs       option resolution, presets, validation
  index.mjs        public API orchestration
  cli.mjs          command-line interface
  exe-main.cjs     standalone exe entry point (bundled by build-exe.mjs)
  runtime/         10 Lua runtime fragments
docs/              architecture, isa, container, config, protection, threat-model, compatibility, benchmarks
test/              differential, lua54, security, unit, fuzz, bench harnesses
build-exe.mjs      builds AstraObfuscator.exe (Node SEA bundle)
```

## Documentation

- `docs/architecture.md` — pipeline, modules, optimizer detail, runtime fragments, interpreter model, gap/debt
- `docs/isa.md` — 77-opcode ISA, CFF pseudo-ops, superopcodes, wire encoding and constant tags
- `docs/container.md` — container v2 META layout (incl. superop table), proto blocks, payload, CFF modes
- `docs/config.md` — API options, CLI flags, stats fields, profiles
- `docs/protection.md` — protection layers, optimizer passes, presets, measured benchmarks
- `docs/threat-model.md` — adversaries, load-time validation, non-goals
- `docs/compatibility.md` — dialects, hosts, semantic differences, dialect errors
- `docs/benchmarks.md` — benchmark method, latest numbers, cost model

## Known gaps / technical debt

- Optimizer runs on the bytecode CFG after register allocation; no independent SSA IR or linear-scan register allocator yet. No loop-invariant code motion or cross-function constant propagation.
- Inlining is deliberately conservative: recursive functions, methods, upvalue-capturing closures and multi-result call shapes are not inlined.
- Superop fusion only matches the 5 catalogue pairs in `encode.mjs`; no chained 3-op fusions or per-opcode superop frequency feedback yet.
- Opaque branch predicate is a single per-proto arithmetic identity (same `opq` per proto); no per-branch keys yet.
- Container integrity is Adler-32 + structural validation + keyed ciphers, not a MAC; an adversary with the runtime and enough time can decrypt.
- Embedded interpreters in pure Lua always share the ceiling of any in-process VM: a host with debug-library access can inspect live state while the program runs. The guard raises the cost (refuses debug hooks and wrapped primitives) and the runtime re-checks periodically, but it is tamper-detection, not a hardware enclave.
- `luau.exe` is bundled only for the test suite; the obfuscator itself is pure Node ESM with no runtime dependencies.
