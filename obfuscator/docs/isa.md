# Bytecode ISA

77 opcodes. Each instruction is `[op, a, b, c]`. Registers are 0-based; `K[i]` is a constant-pool entry; `U[i]` is an upvalue.

## Core (0–66)

| # | Op | a | b | c | Semantics |
|---|---|---|---|---|---|
| 0 | `MOVE` | dst | src | — | `R[a] = R[b]` |
| 1 | `LOADK` | dst | k | — | `R[a] = K[b]` |
| 2 | `LOADNIL` | dst | count | — | `R[a..a+b-1] = nil` |
| 3 | `LOADBOOL` | dst | 0/1 | — | `R[a] = (b != 0)` |
| 4 | `VARARG` | base | count | — | copy `count` varargs into `R[a..]`; `-1` = all |
| 5 | `GETGLOBAL` | dst | k | — | `R[a] = _ENV[K[b]]` |
| 6 | `SETGLOBAL` | src | k | — | `_ENV[K[b]] = R[a]` |
| 7 | `GETUPVAL` | dst | u | — | `R[a] = U[b]` |
| 8 | `SETUPVAL` | src | u | — | `U[b] = R[a]` |
| 9 | `GETTABLE` | dst | tbl | key | `R[a] = R[b][R[c]]` |
| 10 | `SETTABLE` | tbl | key | val | `R[a][R[b]] = R[c]` |
| 11 | `GETFIELD` | dst | tbl | k | `R[a] = R[b][K[c]]` |
| 12 | `SETFIELD` | val | tbl | k | `R[b][K[c]] = R[a]` |
| 13 | `SETINT` | tbl | int | val | `R[a][b] = R[c]` |
| 14 | `SELF` | dst | dst+1 | k | `R[b] = R[a]; R[a] = R[b][K[c]]` (method call base) |
| 15 | `NEWTABLE` | dst | — | — | `R[a] = {}` |
| 16 | `SETLIST` | tbl | count | — | append `R[a+1..a+b]` to table `R[a]` |
| 17 | `APPENDMULTI` | tbl | base | creator | append multi-return values from `R[base]` into `R[a]`; `c` = result count (0 = unbounded) |
| 18 | `APPEND1` | tbl | val | — | append `R[b]` to `R[a]` |
| 19–25 | `ADD SUB MUL DIV IDIV MOD POW` | dst | lhs | rhs | arithmetic (`//` floored, `%` floored) |
| 26 | `CONCAT` | dst | first | last | `R[a] = R[b] .. ... .. R[c]` |
| 27 | `UNM` | dst | src | — | `-R[b]` |
| 28 | `NOT` | dst | src | — | `not R[b]` |
| 29 | `LEN` | dst | src | — | `#R[b]` |
| 30 | `BNOT` | dst | src | — | `~R[b]` |
| 31–35 | `BAND BOR BXOR SHL SHR` | dst | lhs | rhs | bitwise |
| 36–41 | `EQ NE LT LE GT GE` | dst | lhs | rhs | comparison → boolean in `R[a]` |
| 42 | `JMP` | offset | — | — | `pc = pc + 1 + a` (legacy, non-flattened) |
| 43 | `JMPF` | offset | cond | — | jump if `not R[b]` |
| 44 | `JMPT` | offset | cond | — | jump if `R[b]` |
| 45 | `JMPNIL` | offset | cond | — | jump if `R[b] == nil` |
| 46 | `CALL` | base | nargs | nres | call `R[a]` with `R[a+1..]`; `c` packed as `(nres+1)*256 + (nargs+1)`; `-1` encodings = multi-result |
| 47 | `CALLU` | base | upval | pack | call `U[upval]` directly, same packing as `CALL` |
| 48 | `RETURN` | base | count | — | return `R[a..a+b-1]` |
| 49 | `CLOSURE` | dst | child | — | create closure for `protos[b]` in `R[a]` |
| 50 | `CLOSE` | first | — | — | close upvalue cells for registers `>= first` |
| 51 | `FORPREP` | offset | base | — | numeric `for` init; `R[base..base+3] = init, limit, step, var` |
| 52 | `FORLOOP` | offset | base | — | increment/step/test, jump back to body |
| 53 | `FORCALL` | base | nres | — | generic `for` iterator call |
| 54–60 | `ADDK SUBK MULK DIVK IDIVK MODK POWK` | dst | lhs | k | arithmetic with constant `K[c]` |
| 61–66 | `LTK LEK GTK GEK EQK NEK` | dst | lhs | k | compare with constant `K[c]` |

## Control-flow flattening pseudo-ops (67–76)

These run only in CFF mode; the seal pass lowers all branches and loops to state transitions.

| # | Op | a | b | c | Semantics |
|---|---|---|---|---|---|
| 67 | `BR` | token | — | — | `pc = tmap[a]` |
| 68 | `BRF` | condReg | fallToken | targetToken | `pc = tmap[not R[a] ? b : c]` |
| 69 | `BRT` | condReg | fallToken | targetToken | `pc = tmap[R[a] ? b : c]` |
| 70 | `BRNIL` | condReg | fallToken | targetToken | `pc = tmap[R[a] == nil ? b : c]` |
| 71 | `FORPREPX` | base | bodyToken | skipToken | numeric `for` prep with token targets |
| 72 | `FORLOOPX` | base | exitToken | bodyToken | numeric `for` step with token targets |
| 73 | `FALL` | token | — | — | explicit state fallthrough |
| 74 | `BRFO` | condReg | fallToken | targetToken | guarded opaque branch-if-false: checks `xor16(SA, tkey) % 251 == opq` then as `BRF` |
| 75 | `BRTO` | condReg | fallToken | targetToken | guarded opaque branch-if-true (as `BRT`) |
| 76 | `BRNILO` | condReg | fallToken | targetToken | guarded opaque branch-if-nil (as `BRNIL`) |

`BRFO`/`BRTO`/`BRNILO` are emitted instead of `BRF`/`BRT`/`BRNIL` when `opaqueBranches` is enabled and the proto is flattened (mode ≠ 0); their predicate constant `opq` is stored in the proto metadata. If the predicate does not hold at runtime the VM raises a corruption error.

## Superopcodes (per-build, internal ids `100 + kind`)

Selected per build (2–5 kinds by default, randomized order; canonical wire ids drawn from `4096..65535`), fused over adjacent instruction pairs before flattening, and dispatched in both interpreters via the decoded `__SUP` map.

| kind | Name | Fused pair | Wire operands `[a, b, c]` | Semantics |
|---|---|---|---|---|
| 0 | `GETGFIELD` | `GETGLOBAL a,k1` + `GETFIELD a,a,k2` | `a, k1, k2` | `R[a] = _ENV[K[k1]][K[k2]]` |
| 1 | `UFIELD` | `GETUPVAL a,u` + `GETFIELD a,a,k` | `a, u, k` | `R[a] = U[u][K[k]]` |
| 2 | `NEWTABK` | `NEWTABLE a` + `LOADK b,k` | `a, b, k` | `R[a] = {}; R[b] = K[k]` |
| 3 | `SETINTK` | `LOADK r,k` + `SETINT t,i,r` | `t, i*1024+r, k` | `R[r] = K[k]; R[t][i] = K[k]` |
| 4 | `CALLM` | `SELF a,a+1,k` + `CALL a,1,0\|1` | `a, k, 0\|1` | `o = R[a]; m = o[K[k]]; R[a]=m; R[a+1]=o; if c==0 then m(o) else R[a]=m(o)` |

## Encoding

- Opcode byte: `perm[localIndex]` over `77 + N` entries (`N` = selected superop count); local index → canonical op/id via per-proto `opmap`.
- Operands: zigzag varint, rolling 16-bit XOR mask (LCG parameters are per build).
- Tokens (mode 2): token operands XOR per-proto 16-bit `tkey` on the wire; decoded once at load. Superop constant slots use the same pool remap as their constituent ops.
- Line delta: zigzag varint per instruction (0 when `debugLines: false`).
- `CLOSURE` child index serialized as global proto id − 1.
- Constants: permuted pool, tags 1 int / 2 float / 3 string / 4 +inf / 5 −inf / 6 NaN / 7 split string / 8 masked integer / 9 masked double (IEEE-754 bits split into hi/lo 32-bit words, each masked with the operand stream).
