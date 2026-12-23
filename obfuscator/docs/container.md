# Container format (v2)

The emitted chunk always starts with two header globals (names randomized per build):

```lua
local <META_NAME> = "<decimal-escaped byte string>"
local <CHUNKS_NAME> = {
  "<b64 chunk>",
  ...
}
```

## META blob

Typed as a sequence of little-endian varints (`uvar`) and raw bytes. Layout as of container v2:

| Field | Size | Description |
|---|---|---|
| magic | 4 bytes | ASCII `ASTR` (0x41 0x53 0x54 0x52) |
| version | 1 byte | `2` |
| flags | 1 byte | bit0: CFF enabled; bit1: string splitting used; bit2: debug line mapping used |
| buildId | 16 bytes | random per build; exposed in `stats.buildId` (hex) |
| alphabet | 64 bytes | shuffled base64 alphabet |
| order count + order | uvar + uvars | chunk permutation indices |
| keyData | 33 × u16 LE | 11 secrets × 3 arithmetic shares (ia, ib, sa, sb, a1, c1, a2, c2, sca, scc, scs) |
| checksum | uvar | Adler-32 of decoded payload bytes |
| payloadLength | uvar | byte length of decoded payload |
| canonical opcode ids | 77 × uvar | random base-op ids in 0..4095 |
| superop count | uvar | `N` in 0..5 |
| superop kinds | `N` × uvar | selected kind indices in 0..4, unique |
| superop canonical ids | `N` × uvar | unique random ids in 4096..65535 |
| source length + bytes | uvar + raw | `--source` label for mapped errors |
| guardPeriod | uvar | periodic guard re-check interval (50k–2M) |

The runtime rejects the wrong magic, version ≠ 2, invalid guard period, duplicate/unknown opcode or superop ids, superop count > 5, duplicate superop kinds, out-of-range superop ids, or truncated meta.

## Prototypes

After the META-dependent outer decode, the payload begins with a count (uvar). For each prototype a length-prefixed block is decrypted with per-proto streams seeded from `(ia + (idx-1)*40503) % 65536` and `(ib + (idx-1)*22441) % 65536`. Inside a proto block:

1. `params` (uvar), `flags` (u8 bit0 vararg / bit1 flat), `maxReg` (uvar)
2. `mode` (u8): 0 = direct bytecode, 1 = CFF map tokens, 2 = CFF keyed tokens
3. `nOps` (uvar = 77 + N), then `nOps` uvar canonical ids mapping local index → canonical op/superop id
4. `ncode` (uvar), then per instruction:
   - permuted opcode byte
   - three operands, zigzag varint + rolling 16-bit XOR mask
   - line delta varint (0 if `debugLines: false`)
   - in mode 2, token-valued operands are XORed with a per-proto 16-bit `tkey`
5. CFF metadata when mode ≠ 0: optional `tkey` (mode 2), entry token, block count, then `(token, linearIndex)` pairs
6. `opq` (masked operand): opaque-branch predicate constant `xor16(sa, tkey) % 251` when opaque branches are on, else 0
7. constant count + permuted constants, each tagged: 1 integer, 2 float, 3 string, 4 +inf, 5 −inf, 6 NaN, 7 split string (count + list of encrypted chunks), 8 masked integer (operand stream), 9 masked double (hi 32-bit word then lo 32-bit word, each operand-masked; decoded via IEEE-754 reconstruction)
8. upvalue count + upvalue descriptors `(kind 0|1, index uvar)`

String bytes use a third stream derived from the proto stream, seeded `(a0 ^ 0x5a5a)` / `(b0 ^ 0xa5a5)`.

## Payload

Prototype blocks are concatenated, encrypted with the outer stream `(sa, sb)` and S-box, appended as `[count uvar][len uvar + block]*`. Then:

1. outer payload bytes are base64-encoded with the shuffled build alphabet
2. base64 text is split into random-size chunks, each chunk wrapped in random junk characters that the decoder ignores
3. chunks are shuffled by the permutation stored in META

On boot the runtime reassembles chunks, strips junk via the alphabet map, decodes base64, decrypts the outer payload, verifies Adler-32 and length before decoding any proto.

## CFF modes

| Mode | Wire tokens | Resolver |
|---|---|---|
| 0 | none | straight-line opcodes (including original JMP/FORPREP/FORLOOP) |
| 1 | plain tokens (1..65535) | `tmap[token]` |
| 2 | tokens XOR `tkey` on wire | `tmap[token ^ tkey]` after per-proto decode; `tkey` validated 1..65535 |

Mixed mode chooses per proto randomly (20% mode 0, 40% mode 1, 40% mode 2). In modes 1/2, interior instructions of large blocks are randomly promoted to leaders (linked by `FALL`) before blocks are shuffled, increasing the state graph beyond the original branch structure; branch pseudo-ops become `BRFO`/`BRTO`/`BRNILO` when `opaqueBranches` is on.
