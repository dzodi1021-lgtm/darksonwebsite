# Benchmarks

Run `npm run bench` (or `node test/bench.mjs`) on Windows with the bundled `luau.exe`.

Method: each case runs native Luau source and the sealed output (default profile `balanced`, seed 99) three times via the CLI and keeps the fastest run; numbers include process startup and are noisy in the tens of milliseconds.

Latest run:

| Workload | Native | Sealed | Ratio |
|---|---|---|---|
| loop (200k iterations, arithmetic) | 28 ms | 221 ms | 7.9× |
| fib(24) recursive | 32 ms | 470 ms | 14.7× |
| table build + scan (50k + 50k) | 22 ms | 164 ms | 7.5× |
| string concat (2000) | 22 ms | 36 ms | 1.6× |

Startup dominates the native side (≈20 ms per process), so the true in-VM ratios are lower on longer workloads and the short cases read high. Earlier single-run results on the same machine ranged loop 2.7–3.1×, fib 8.7–14.1×, table 2.1–3.1×, strings 0.8–2.9×.

## Cost model

- Interpreter dispatch: one token-map lookup and a linear `elseif` chain over hot opcodes per instruction, plus a `BR` state hop at block boundaries (flattened code has more dispatched instructions than linear code).
- Superopcodes collapse common two-instruction pairs into one dispatch; opaque branch variants add one arithmetic predicate check per branch in flattened protos.
- Flat path (`__execFlat`) keeps plain values in registers; cell path (`__execCell`) uses one table per register for prototypes with captured locals.
- Constant-operand opcodes (`ADDK`, `LTK`, …) and direct-into-register compilation cut instruction count; the optimizer folds constants across blocks, removes dead pure writes, inlines small leaf functions, threads jumps and removes dead branches.
- `--no-debug-lines` drops the per-instruction line delta and mapped-error stack work if profiling shows it matters.

## Optimizer effect

`stats.instructionsBefore` / `instructionsAfter` report emitted instruction counts around the optimizer. Small helpers shrink sharply when inlined (e.g. two-call helper test 15 → 5 instructions); the loop/fib/table/strings benchmark workloads are unchanged by design (optimizer is conservative and never folds across calls/metamethods, and superop fusion is disabled on their instruction shapes). On field/table-heavy code with all 5 superop kinds forced, `stats.fused` reaches 6 fused pairs in the parity fixture (`test/unit.mjs`, `RICH`).

## Not measured yet

- Per-phase timing breakdown inside `obfuscate()` (parse / compile / verify / optimize / seal) — `Date.now()` around the stages is cheap to add when tuning large scripts.
- Roblox client microbenchmarks; all numbers here are official Luau CLI.
- Isolated cost of `opaqueBranches` and `maskConstants` on a long-running workload.
