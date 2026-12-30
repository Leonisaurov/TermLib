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

The experimental interpreter currently rejects this upstream module at `CONCAT` during source-to-LNCIR1 serialization. The latest test did not run it through interpreter or tiered JIT; no fallback or equivalent throughput is claimed. LuaJIT comparison is still pending because `luajit` was unavailable in the tested workspace. If comparing LuaJIT elsewhere, label it as LuaJIT/Lua 5.1 semantics and verify the exact shared observable workload first.
