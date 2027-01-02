# Tagged native CLI compile measurements

This review-only evidence uses a synthetic two-module fixture and a separate
actual compiler self-build. It contains no LuaWebFramework or other private
owner source.

## Source and toolchain

- TermLib source commit: `83452eb9c2c21eca86fc2514e4462cdacbf48a09`
- Stage-2 native CLI was made with:
  `LUA=/tmp/luanc-puc54/lua-5.4.9/src/lua CC=gcc /tmp/luanc-puc54/lua-5.4.9/src/lua compiler/tests/run_selfhost.lua stage2 --keep`
- Stage-2 CLI version: `luanc 0.1.0-alpha.1 (native dynamic abi luanc-dynamic-7)`
- Stage-2 CLI SHA-256: `814787dc99b8fe91674e267ab70c3ac83041e3a4056d71109289a0f8221587d8`
- Reference interpreter: Lua 5.4.9
- C compiler: GCC (Debian 14.2.0-19) 14.2.0

The preceding stage-2 self-host gate reported six checks passed: stage2 and
stage3 byte identity, equal generated C, working compiled program, native CLI
version, byte-identical repeated CLI self-rebuild, and a working program from
the rebuilt CLI.

## Synthetic two-module native fixture

`bench_native_cli.py` generates `fixture/main.lua` and `fixture/dep.lua`, runs
five randomized rounds over cold, warm, main-body edit, dependency-body edit,
and require-interface edit cases, assigns a unique `LUANC_DYNPROFILE` file to
every measured compile, executes each output, and records the executable and
stdout SHA-256. Cache priming for warm and edit cases is outside the measured
compile. Command:

```sh
python3 compiler/benchmarks/native-cli-tagged/bench_native_cli.py \
  --cli /path/to/stage2/luanc_dist1 \
  --runtime "$PWD/compiler/src/luanc/backend/c/runtime" \
  --samples 5 --seed 8345201
```

`summary-synthetic.json` contains all 25 timed rows and profile lines.
Individual raw profiles are in `logs/5sample-synthetic/<scenario>/`. The earlier
20-row run and its 20 raw profiles are retained under `summary-previous-20sample.json`
and `logs/previous-20sample/`.

| Scenario | Median wall | C units compiled | Output |
|---|---:|---:|---|
| Cold | 4,311.249 ms | 6 | `value<TAB>base` |
| Warm unchanged | 127.383 ms | 0 | `value<TAB>base` |
| Main body edit | 243.057 ms | 1 | `body<TAB>base` |
| Required dependency body edit | 212.365 ms | 1 | `value<TAB>dependency` |
| Required module interface edit (main and module changed) | 317.269 ms | 2 | `label<TAB>interface` |

Each scenario's executable and functional stdout hashes were identical across
its five repetitions. The warm case has zero C compile phase records but still
has a link phase: it demonstrates object-cache reuse followed by relinking,
not a whole-artifact hit. The interface case deliberately changes both the
caller and required module; it is not a test of changing only the dependency's
public shape while preserving the caller.

## Actual native compiler self-build

`bench_selfbuild.py` measures `compiler/tools/luanc.lua` with the same native
stage-2 CLI, unique cache/profile paths, and five cold/warm samples. It runs
each produced CLI with `version` and records output and executable hashes.
Command:

```sh
python3 compiler/benchmarks/native-cli-tagged/bench_selfbuild.py \
  --cli /path/to/stage2/luanc_dist1 \
  --runtime "$PWD/compiler/src/luanc/backend/c/runtime" \
  --source "$PWD/compiler/tools/luanc.lua" \
  --samples 5 --seed 8345202
```

`summary-selfbuild.json` and the ten profiles in `logs/5sample-selfbuild/`
contain the per-run evidence.

| Scenario | Median wall | C units compiled | Artifact SHA-256 |
|---|---:|---:|---|
| Cold self-build | 61,861.347 ms | 31 | `a0f33df490ee4e5ed50c1ae8ab88ebb7c70678fb28ece205741c27ff3000f49a` |
| Warm self-build | 6,113.812 ms | 0 | same |

All ten produced CLIs ran `version` successfully and returned the same output
hash. Warm profiles still contain frontend, lower, optimize, backend, and link
records, while the C-unit count is zero. This is an object-cache hit followed
by relinking and compiler analysis, not a whole-artifact no-op. The cold run
compiled 31 C units. The substantial warm residual therefore has measured
frontend/lower/optimization/backend/link work; a source/dependency fingerprint
fast path would need to preserve exact transitive identity and output integrity
before it can skip that work.

The native strict-AOT CLI rejects the LuaMake-style manifest route with
`dynamic code loading is not available in strict AOT mode`. These measurements
use direct static `require` in the native fixture and the direct compiler
self-build target. No cache validation or strict-AOT behavior was weakened.

## Whole-artifact cache integrity blocker

A minimal adversarial probe is preserved in `check_cache_corruption.lua`. It
stores a same-size fake ELF, flips a payload byte while preserving the ELF
magic, and asks `luanc.cache.fetch` to validate it. Exact output was:

```text
same_size=true
elf_magic_preserved=true
cache_fetch_returns_hit=true
```

Therefore, enabling direct-compile whole-artifact hits without first adding a
content-integrity record would accept this corrupted entry. No fast path was
enabled. A follow-up must add integrity metadata with safe atomic publication
and tests for cache corruption, parallel publication, source/options/runtime
identity changes, and output restoration.
