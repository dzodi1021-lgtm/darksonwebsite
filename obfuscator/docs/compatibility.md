# Language compatibility

## Hosts

The sealed output is self-contained Lua source and runs unchanged on:

- **Roblox Luau** (official `luau.exe` 0.751 used in tests, and Roblox engines providing `bit32`/`debug`/`getfenv`).
- **Lua 5.4** (wasmoon tests), plus 5.3/5.2 where available. Runtime avoids native bitwise operators and `string.pack`; native 64-bit bitwise ops are used only where `load` provides them.

## Input dialects

`--dialect` selects the accepted language. Default is `auto` (accepts the union and reports the dominant dialect in `stats.dialect`).

| Feature | lua51 | lua54 | luau | Notes |
|---|---|---|---|---|
| Core Lua 5.1 syntax | yes | yes | yes | locals, functions, tables, numeric/generic `for`, varargs, closures |
| `goto` / `::label::` | rejected | yes | rejected | Resolved per function; jump into local scope rejected |
| `<const>` / `<close>` attributes | rejected | accepted (annotation skipped) | rejected | Not enforced at runtime |
| `continue` | rejected | rejected | yes | Loop context validated by semantics pass |
| Compound assignment `+=`, `-=`, … | rejected | rejected | yes | Lowered to read-op-write |
| Type annotations `local x: T`, params, returns | rejected | rejected | yes | Stripped after parse |
| `type` aliases / generics | rejected | rejected | yes | Skipped by parser |
| `::` type assertion | rejected | rejected | yes | Disambiguated from labels by lookahead |
| `if ... then ... else ...` expression | rejected | rejected | yes | Lowered to conditional expression |
| Backtick interpolation | rejected | rejected | yes | Lowered to `tostring` concatenation |

Nuance: `lua54` accepts `goto`/labels/attributes; `luau` rejects `goto` (Luau does not have it). The `auto` checker reports the dominant dialect (`luau` > `lua54` > `lua51`).

## Known semantic differences / limits

- `//` and `%` use Lua floor semantics in the compiler/optimizer; on Lua 5.1 hosts they are runtime arithmetic.
- Bitwise operations: native 64-bit on Lua 5.4 via `load`; `bit32` on Luau; 32-bit arithmetic fallback elsewhere.
- Numeric constants are serialized as decimal text (or masked IEEE-754 words when `maskConstants` is on); integers above 2^53 lose precision like Lua doubles.
- Luau format specifiers inside interpolated strings (`{x:.2f}`) are not supported; `\{`/`\}` escapes work.
- `error(msg, level)` maps levels through the shadow frame stack; foreign host frames above the chunk are counted generically.
- `goto` cannot jump into the scope of a local (compile-time error); jumping out closes captured cells.

## Dialect errors

Unsupported syntax produces a located error before compilation, e.g.:

```
dialect lua51: 'goto' at line 1 is not supported
dialect lua54: 'type-annotation' at line 1 is not supported
```

Semantic errors are prefixed `semantics:` (`break outside loop`, `continue outside loop`, `cannot use '...' outside a vararg function`, `no visible label`, `duplicate label`).
