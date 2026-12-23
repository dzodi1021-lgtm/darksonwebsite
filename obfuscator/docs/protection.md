# Protection layers and profiles

## What the sealed output contains

- **Per-build secrets** (11): proto stream keys, outer stream keys, LCG parameters, S-box parameters. Each emitted as 3 arithmetic shares reconstructed only at boot.
- **Three cipher layers**: outer payload stream, per-prototype stream, string stream; S-box substitution with previous-ciphertext feedback; operands masked with rolling 16-bit stream.
- **Per-prototype permutation**: local opcode byte map, canonical opcode ids, constant pool order.
- **Per-build superopcodes**: 2–5 fused two-instruction handlers chosen at random per build (`GETGFIELD`, `UFIELD`, `NEWTABK`, `SETINTK`, `CALLM`), assigned random canonical wire ids in `4096..65535` and dispatched through the decoded `__SUP` kind map in both interpreters. Adjacent pairs are fused before flattening; `stats.superopKinds` and `stats.fused` report the selection.
- **Control-flow flattening (CFF)**: basic blocks shuffled and dispatched through per-proto state tokens; branch/loop/fallthrough pseudo-ops; random decoy blocks with valid-looking bodies and exit edges; interior instructions randomly promoted to leaders (linked by `FALL`) to enlarge the state graph.
- **Dispatch modes**: plain token map, XOR-keyed tokens, mixed per proto; mode 0 leaves the proto direct.
- **Opaque branches**: in flattened protos, branch pseudo-ops are emitted as `BRFO`/`BRTO`/`BRNILO`, which verify a per-proto opaque predicate `xor16(SA, tkey) % 251 == opq` before taking the branch; a corrupted predicate raises a runtime error. Toggle with `opaqueBranches`.
- **Masked constants**: integer constants (|v| ≤ 2^52−1) and IEEE-754 doubles are emitted as wire tags 8/9 masked through the operand stream (doubles split into hi/lo 32-bit words) instead of decimal text. Toggle with `maskConstants`.
- **String splitting**: long string constants (≥8 bytes) can be split into 3–7 byte chunks, each encrypted separately and concatenated at load.
- **Debug line mapping**: per-instruction delta line table; shadow frame stack per coroutine; mapped errors from `pcall`/`xpcall`/`error`/`assert`/`coroutine.resume`/`wrap`, plus `debug.info` based source detection.
- **Integrity**: Adler-32 + payload length at boot; full structural validation of opcode maps (77+N entries), superop count/kinds/ids, code bytes, line map, constant tags, upvalue descriptors, CFF token graph and entry token; fail-closed on any violation.
- **Guard**: rejects debug hooks, foreign globals/wraps of `pcall`, `xpcall`, `error`, `assert`, `debug`, `string`, `table`, `math`, `coroutine`, `type`, string metatable `__index` replacement, and checks core-primitive identity; a per-build flavour selector (`xor16(SA, 13457) % 4`) additionally exercises one library probe set per guard run. Periodic re-check at a randomized/configured interval during dispatch.
- **Mangling**: runtime `__*` identifiers renamed per build; comments stripped; short runtime string literals emitted as decimal escapes; container literal decimal-escaped.

## Presets

| Preset | optimize | cff | stringSplit | verifier | decoys | guardPeriod | superops | opaqueBranches | maskConstants |
|---|---|---|---|---|---|---|---|---|---|
| `fast` | on | `none` | off | shallow | 0 | 1,500,000 | on (2 kinds) | off | off |
| `balanced` (default) | on | `map` | off | strict | randomized 1..3 | randomized 250k..1M | on (random 2..5) | on | on |
| `max` | on | `mixed` | on | strict | 3 | randomized 250k..1M | on (5 kinds) | on | on |

Every knob can be overridden individually (CLI, JSON config, API) as long as the combination is valid; unknown keys and invalid combinations are errors, never silently ignored.

## Optimizer passes

Run per prototype, children first, up to 12 fixed-point rounds:

1. **CFG forward constant propagation / folding** — values of `LOADK`/`LOADBOOL`/`LOADNIL`/`MOVE`/`NOT` flow across blocks that contain no side-effecting opcode and are killed at any instruction that can call a metamethod, closure or error handler; folds `UNM`, `NOT`, arithmetic, comparisons and constant branches into `LOADK`/`LOADBOOL`.
2. **Liveness-based DCE** — removes pure writes (`MOVE`/`LOADK`/`LOADNIL`/`LOADBOOL`/`NOT`) whose destination register is dead; cell-mode prototypes stay conservative.
3. **Leaf-function inlining** — single-definition local functions with no upvalues, nested protos, varargs, ≤80 instructions, ≤40 registers and fixed-arity call/return shapes are inlined at up to 16 fixed-shape call sites per parent (≤220 added instructions), with fresh registers allocated above the caller's `maxReg`. Captured/mutated closures are never inlined.
4. **Jump threading** — unconditional jumps through jump chains (bounded).
5. **Reachability compaction** — removes unreachable instructions and jumps to the next instruction; recomputes relative offsets.

Measured effect: on small functions inlining + folding + DCE shrink instruction counts sharply (e.g. a two-call helper test 15 → 5 instructions); the benchmark workloads are unchanged by design (optimizer is conservative and never folds across calls/metamethods).

## Measured benchmarks (Luau 0.751 CLI, seed 99, min of 3 runs, wall time incl. startup)

| Workload | Native | Obfuscated | Ratio |
|---|---|---|---|
| loop (200k iterations) | 28 ms | 221 ms | 7.9× |
| fib(24) | 32 ms | 470 ms | 14.7× |
| table build/scan 50k | 22 ms | 164 ms | 7.5× |
| string concat 2000 | 22 ms | 36 ms | 1.6× |

Single-machine numbers on Windows; process startup dominates the native side, so ratios are pessimistic; use `npm run bench` for fresh values.
