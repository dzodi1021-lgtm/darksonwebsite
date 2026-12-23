# Configuration reference

## API

```js
import { obfuscate } from "./src/index.mjs";

const { code, stats } = obfuscate(source, {
  preset: "balanced",      // fast | balanced | max
  seed: 1337,              // omit for random; same seed => byte-identical output
  source: "main.lua",      // label used in mapped errors
  dialect: "auto",         // auto | lua51 | lua54 | luau
  optimize: true,          // bytecode optimizer passes
  cff: "map",              // none | map | encoded | mixed
  debugLines: true,        // keep delta line map for mapped errors
  stringSplit: false,      // split long string constants into encrypted chunks
  verifier: "strict",      // shallow | strict (strict re-verifies after optimize)
  decoys: 1,               // decoy blocks per proto; -1 = random 1..3; 0 none
  guardPeriod: null,       // 50000..2000000 or null for random per build
  superops: true,          // fuse adjacent pairs into per-build superopcodes
  superopCount: null,      // null = random 2..5 kinds; 0..5 explicit
  opaqueBranches: true,    // CFF branches use guarded opaque variants
  maskConstants: true,     // emit int/double constants as masked wire tags
});
```

Unknown keys, wrong types, out-of-range values, `decoys > 0` with `cff: "none"`, `superops: false` with a positive `superopCount`, and invalid preset/dialect/cff names throw `config: ...` errors. `superopCount: 0` normalizes to `superops: false`; `superops: false` normalizes `superopCount` to `0`.

## CLI

```
node src/cli.mjs <input.lua> [-o output.lua] [options]
  --seed N
  --source NAME
  --preset fast|balanced|max
  --dialect auto|lua51|lua54|luau
  --cff none|map|encoded|mixed
  --decoys N
  --guard-period N
  --verifier shallow|strict
  --no-optimize / --optimize
  --no-debug-lines
  --split-strings
  --superop-count N        (0..5; 0 disables fusion)
  --no-superops / --superops
  --no-opaque-branches / --opaque-branches
  --no-mask-constants / --mask-constants
  --config FILE.json
  -h, --help
```

`--config` loads a JSON object using the same option names; explicit CLI flags override values from the file.

## stats fields

`obfuscate` returns `stats` with: `protos`, `payloadBytes`, `blobChars`, `codeChars`, `opcodes`, `superops`, `superopKinds`, `fused`, `opaqueBranches`, `maskConstants`, `chunks`, `containerVersion`, `buildId`, `cff`, `stringSplit`, `debugLines`, `preset`, `dialect`, `features`, `functions`, `globals`, `instructionsBefore`, `instructionsAfter`, `verifiedProtos`.

`superops` is the number of superopcode kinds selected for the build; `superopKinds` names them; `fused` is the number of instruction pairs collapsed across all prototypes.

## Profiles

| Knob | fast | balanced | max |
|---|---|---|---|
| optimize | on | on | on |
| cff | none | map | mixed |
| debugLines | on | on | on |
| stringSplit | off | off | on |
| verifier | shallow | strict | strict |
| decoys | 0 | random 1..3 | 3 |
| guardPeriod | 1,500,000 | random 250k..1M | random 250k..1M |
| superops | on (2 kinds) | on (random 2..5) | on (5 kinds) |
| opaqueBranches | off | on | on |
| maskConstants | off | on | on |
