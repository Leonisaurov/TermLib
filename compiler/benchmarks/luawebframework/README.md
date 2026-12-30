# LuaWebFramework request parser workload

This workload exercises the actual `request.lua` parser from Marvin's owner project. It uses deterministic in-memory HTTP lines rather than a network server. The module is kept out of TermLib because the upstream repository has no declared license file; provide an authorized local checkout.

The tested upstream source was `Leonisaurov/LuaWebFramework` commit `e27a86ce3f567756479b0024be668ce21ad5ffde`, `request.lua` blob `0a4980d412c72869f1f9df63a07c2dde1840ef94`, SHA-256 `c92b3b5724bfe74904b260810db238d56bd9a74d462cf8bbf95974e6eada7754`.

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

LuaJIT comparison is still pending because `luajit` was unavailable in the tested workspace. If comparing it elsewhere, label its Lua 5.1 semantics and verify the same observable request workload first. Peak RSS and workload-specific GC counts have not been collected.
