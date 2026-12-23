# Threat model and limits

## Adversaries

- **A0 — Script thief / static reader**: copies or greps the output to recover constants, strings, logic or runtime API names. Defeated by cipher layers, per-proto permutations, per-build superopcodes, CFF with opaque branches, masked numeric constants, escaped literals and identifier mangling.
- **A1 — Casual patcher**: edits a character in the output to skip checks or alter behaviour. Detected by Adler-32/length check, structural validation, opaque-branch predicate checks and guard; mutations fail closed.
- **A2 — Runtime hooker**: replaces `debug.*`, `pcall`, `xpcall`, `error`, `assert`, `string.*`, `table.*`, `math.*`, `coroutine.*`, `type`, the string metatable, or discovers source via debug library. Guard refuses debug hooks, foreign wrappers and metatable replacement, verifies core-primitive identity, runs a per-build flavour probe set, and re-checks periodically; mapped errors still work when stock host primitives are in use.
- **A3 — In-process debugger / memory dumper**: has full access to the host VM. Pure-Lua VM cannot prevent reading live state once loaded. The runtime keeps key material in locals and retains only `__SA` for opaque-branch/guard predicates, keeps protos inside the chunk closure, and validates instructions at load, but this is tamper-detection, not a hardware enclave.

## What is validated at load

- Container magic `ASTR`, version 2, flags range, 16-byte build id consumed.
- Base64 alphabet map has 64 entries; chunk order indices in range.
- Outer cipher decryption, Adler-32 and declared length must match.
- Opcode table has exactly `77 + N` unique valid ids (N = superop count, 0..5).
- Superop table: N in 0..5, unique kinds in 0..4, unique canonical ids in 0..65535, no overlap with base opcode ids.
- Per-proto mode in 0..2; opcode bytes map to known canonical ids; operand streams decode within frame bounds.
- CFF token map: block count within code size, tokens > 0 and unique, indices 1..ncode, entry token present, every branch/fallthrough target token present.
- Opaque branch predicate: `opq` matches `xor16(SA, tkey) % 251` at runtime; mismatch raises `corrupt opaque branch`.
- Constant tags: 1/2 numeric, 3 string, 4/5 infinities, 6 NaN, 7 split string with sane part count, 8 masked integer, 9 masked double (hi/lo 32-bit words).
- Upvalue descriptors reference valid parent registers/upvalues (compile-time verifier) and valid indices at load.
- Line numbers remain 1..1e8.

## Non-goals

- No anti-debugging against C-level debuggers that read process memory outside the Lua state.
- No protection against a user who controls the host and can replace the entire VM.
- No cryptographic authentication (MAC/signature) of the payload; integrity uses Adler-32 + structural validation and keyed S-box/LCG ciphers. An adversary with the runtime and enough time can decrypt; the goal is cost, not secrecy.
- Dialect checking is not a full language-version compliance checker.
