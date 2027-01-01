# LuaWebFramework request parser workload

This workload exercises the actual `request.lua` parser from Marvin's owner project. It uses deterministic in-memory HTTP lines rather than a network server. The module is kept out of TermLib because the upstream repository has no declared license file; provide an authorized local checkout.

The tested upstream source was `Leonisaurov/LuaWebFramework` commit `e27a86ce3f567756479b0024be668ce21ad5ffde`, `request.lua` blob `0a4980d412c72869f1f9df63a07c2dde1840ef94`, SHA-256 `d225059c0fdac77c7f7f33c089ebc79d44564a125dae85640151b06ae296eec9`.

## Run the shared PUC and strict-AOT source

With Lua 5.4.9 and a local TermLib checkout:

```bash
git clone https://github.com/Leonisaurov/LuaWebFramework.git /tmp/LuaWebFramework
git -C /tmp/LuaWebFramework checkout e27a86ce3f567756479b0024be668ce21ad5ffde
lua5.4 compiler/benchmarks/luawebframework/make.lua \
  /tmp/LuaWebFramework/request.lua /tmp/lwf-request-workload.lua
lua5.4 /tmp/lwf-request-workload.lua
LUANC_RUNTIME_DIR="$PWD/compiler/src/luanc/backend/c/runtime" \
  luanc compile /tmp/lwf-request-workload.lua --aot=strict -o /tmp/lwf-request-aot
/tmp/lwf-request-aot
```

The PUC and AOT runs use the exact same generated source and print `n`, a parsed-field checksum, CPU time, and request rate. Repeat each command in fresh processes for sample distributions. Compile/build time is separate from those run-time samples. The tested 50,000-request output checksum was `2188033` on both engines.

The generated-host integration fixture now loads the unchanged module under both interpreter-only and tiered-JIT policies. The JIT policy keeps this effectful source in the interpreter because it is not eligible for native promotion. It checks the actual parsed path and fields, returns the same checksum as the PUC oracle, and records module load time separately from request throughput. Its input lines match the standalone generator above.

After fetching the pinned upstream source, run the PUC oracle and both LuaNC policies through the actual generated-host entry point:

```bash
env -u LUANC_GCSTRESS LUA=lua5.4 CC=cc \
  LUANC_EXPERIMENTAL_IR_INTERP=1 \
  LUANC_RUNTIME_DIR="$PWD/compiler/src/luanc/backend/c/runtime" \
  LUANC_IR_PROJECT_SOURCE=/tmp/LuaWebFramework/request.lua \
  LUANC_IR_PROJECT_REQUESTS=50000 \
  LUANC_IR_WORK=/tmp/luanc-lwf-project-normal \
  lua5.4 compiler/tests/run_ir_load_tests.lua
```

The test prints one actual PUC 5.4.9 checksum/rate sample and the same checksum/rate for interpreter and JIT policies. On the recorded x86-64 local run all three checksums were `2188033`: PUC `133018 requests/s`, interpreter `28640 requests/s`, and JIT policy `33883 requests/s`; the JIT-policy module itself remained unpromoted. Its load times were `15.925 ms` and `19.271 ms` for interpreter/JIT policy. This single run is a smoke/performance observation, not a speed distribution or a JIT speedup claim. The generated-host path also checks the loaded module is a C interpreter closure, the JIT request module did not gain a native target, and loaded scripts did not invoke the external compiler or create a native chunk cache. Repeat fresh runs for meaningful distributions. The owner repository has no declared license file, so `request.lua` is fetched/read from the authorized owner checkout and is not included in TermLib.

## Interleaved runtime comparison

On the same x86-64 workspace, the exact generated workload `/tmp/lwf-current.lua` (SHA-256 `7b7d5c069c8f851c8e20295993f520eaff7a9c5430c914ade2ae069ee1f2615f`) was run in randomized interleaved order (seed `20261231`), seven fresh processes per engine. Commands were `/tmp/luanc-puc549/src/lua /tmp/lwf-current.lua`, `/tmp/luajit-luanc-bench/src/luajit /tmp/lwf-current.lua`, the same LuaJIT command with `-joff`, and `/tmp/lwf-current-aot`. All 28 processes printed checksum `2188033`.

| Runtime | Median process wall time | Median parser CPU time | Median request rate | Observed request-rate range |
| --- | ---: | ---: | ---: | ---: |
| PUC Lua 5.4.9 | 0.401221 s | 0.397301 s | 125,849/s | 114,801–143,959/s |
| LuaJIT 2.1.1795877850, JIT on | 0.230634 s | 0.227188 s | 220,082/s | 96,349–245,692/s |
| LuaJIT 2.1.1795877850, `-joff` | 0.306805 s | 0.301643 s | 165,759/s | 76,522–209,529/s |
| LuaNC strict AOT | 0.720042 s | 0.714487 s | 69,980/s | 50,318–92,601/s |

LuaJIT source checkout was `/tmp/luajit-luanc-bench` at `b82d612fe6d4d9901e63cb9fb9d7ddd201b03180`. The generated request workload and observed outputs matched; this is one host and one parser workload, not a general engine ranking. LuaJIT uses Lua 5.1 semantics, so the checksum demonstrates this fixture's common subset only. The wide sample ranges show substantial process noise. Peak RSS was not measured in this run; no memory claim follows. Existing forced-GC generated-host checks are correctness tests, not performance measurements.

The same profile evidence above still shows this module ineligible for LuaNC native JIT promotion. The LuaNC JIT-policy timing is therefore interpreter execution, not native promotion. The results identify a useful optimization target but do not justify changing eligibility or reporting a JIT speedup.

## Reproducing a strict-AOT CPU profile

`profile.sh` builds the generated request workload with the current checkout's
strict-AOT compiler and `CC=cc LUANC_CFLAGS=-pg`, then runs it once and saves
the executable, stdout and `gprof` report in a new work directory. It refuses
to run unless the supplied interpreter is PUC Lua 5.4.9 and the supplied
upstream `request.lua` has the pinned digest above. It also refuses a dirty
compiler tree and runs generation/build with a whitelisted environment so
ambient `LUANC_*`, `CC`, and linker settings cannot silently alter the run.
The script prints the resolved `cc` path, executable digest, version and
explicit flags. The owner source stays in the caller's local checkout; it is
not copied into this repository.

```bash
compiler/benchmarks/luawebframework/profile.sh \
  /path/to/lua-5.4.9/src/lua \
  /path/to/LuaWebFramework/request.lua \
  /tmp/luanc-lwf-profile-run
```

At `cfec650fd156fa7f47b8ff6d0062c77cd292c05b`, the exact local inputs were
PUC Lua 5.4.9 binary SHA-256
`ea07472e8783cad88d95826a5ab6bdf29a30ca44453f386bf6d4e1dfdbc5765e`, GCC
`cc (Debian 14.2.0-19)`, pinned `request.lua` SHA-256
`d225059c0fdac77c7f7f33c089ebc79d44564a125dae85640151b06ae296eec9`, and
generated workload SHA-256
`7b7d5c069c8f851c8e20295993f520eaff7a9c5430c914ade2ae069ee1f2615f`. The
instrumented executable printed `n=50000 checksum=2188033` and
`req_s=30497.88` in that run. Its sampled self-time leaders were
`lnc_rawset` 11.63%, `lnc_call_into` 9.30%, `lnc_fullgc` 9.30%, `do_match`
6.98%, and `match_class` 4.65%. The `gprof` sample is coarse (10 ms sampling)
and the percentages varied across runs; they are for locating follow-up work,
not a performance claim.

A local ASCII-class dispatch experiment preserved the same checksum and
passed `13_patterns` normally, under `LUANC_GCSTRESS=1`, and under GCC
ASan+UBSan. Two randomized interleaved strict-AOT samples had conflicting
medians: one favored the experiment, the second favored baseline by 12.5%.
The change was discarded; the runtime still uses the original locale-aware
matcher. No parser speedup is claimed from this experiment.
