# Handoff - LuaNC Interop (I1 -> I2)

Branch `feat/luanc-interop`, worktree `../TermLib-interop`.  I1 was based on
`origin/feat/lua-native-compiler` at `34a754e` (G5 checkpoint); in I2 the
branch is reconciled with the published G6 checkpoint `82073ee`
(merge `02dd8f0`, conflict in `driver.lua` resolved keeping both policies:
runtime-preloaded modules and dynamic-mode requires).

## I2 state

- **Published**: the branch is on `origin` and the `luanc-interop.yml`
  workflow runs on it (`workflow_dispatch` + pushes).
- **Runtime GC defects** (`RUNTIME_GC_REPORT.md`): three heap-use-after-free
  bugs reproduced with `LUANC_GCSTRESS=1` + ASan, root-caused and fixed
  (unrooted temporaries in `lnc_openlibs` and in the SDK state holder,
  `lnc_call` collecting a C-array base), plus a `lnc_pcall` result
  aliasing bug found by the new reentrancy test.
- **C API**: coroutine/thread functions (`lua_newthread`, `lua_resume`,
  `lua_yield(k)`, `lua_pushthread`, `lua_tothread`, `lua_atpanic`,
  `lua_getctx`) with one API state per runtime thread; `luaL_loadbufferx`
  consults an AOT registry and otherwise rejects with the strict-AOT
  diagnostic.  `apitest` covers thread yield/resume, C -> Lua -> C and a
  retained callback at `GCSTRESS=1` under ASan/UBSan.
- **LÖVE Native** (`love/README.md`, `love/patches/0001-luanc-native.patch`):
  the first base is the released **LÖVE 11.5** (`6eb8d54`) built with
  distribution SDL2.  The I1 research pinned 12.0-dev + Megasource, but
  Megasource's Linux build is not self-contained (libogg's generated
  `config_types.h`, libmodplug's missing `<stdint.h>`), so the 12.0 path stays
  the medium-term target.  The patch links the SDK, installs the AOT
  registry, resolves embedded snippets by name and accepts an AOT main
  module.  `tools/love_aot.lua` compiles the embedded engine snippets
  (14 in 11.5) plus the game into one registry, `love/aot_smoke.sh` proves
  every snippet resolves and an unknown chunk is rejected (ASan/UBSan,
  GCSTRESS=1, verified locally for 11.5 and 12.0), and
  `love/audit_love_native.sh` checks the produced binary.  **L1 runs end to
  end locally** (LÖVE 11.5 + SDK, Xvfb + llvmpipe, openbox): 511 frames,
  paddle 270.0 -> 363.5 after three Right keys, a collision, a rejected
  uncompiled module (`poison=rejected`, strict AOT), a real 640x480
  framebuffer capture and an independent X11 screenshot, clean Escape exit,
  audit passed.  The captures and the log are
  kept in `love/evidence/` (local artifacts; CI artifacts are ephemeral).
  The same script is in CI and waits for the (heavily queued) runner.
- **Native package format** now writes a deterministic ustar archive itself
  (portable: macOS BSD tar has no `--sort`), verified by extraction.

### Open findings

- **ARM64 LPeg failure**: on macOS arm64 and aarch64 QEMU the authentic LPeg
  suite aborts at `test_core.lua:484` (`attempt to call a nil value`); the
  same tree passes on Linux x86-64.  Platform-correlated (both failures are
  ARM64), not yet root-caused.  It is not attributed to the GC fixes.
- LÖVE L1 limits are listed in `love/README.md` (one state for the AOT
  registry, no run-time compilation, continuation resumption).

## Delivered in I1

1. **Architecture** (`DESIGN.md`): three compatibility levels, research
   summary, alternatives with costs/risks, the adapter design.
2. **Native SDK** (`include/luanc/lnc.h`, `lnc_aux.h`): versioned public ABI,
   opaque `lua_State`, values, stack, strings/buffers, tables, C functions,
   closures/upvalues, protected errors, references, registry, userdata,
   module registration, GC-aware rooting.
3. **Userdata/resources** (I1.2): full and light userdata, metatables, user
   values, finalizers registered through the metatable, GC marking,
   resurrection, weak tables, state close. Runtime extension is guarded by
   `LNC_INTEROP` (`INTEGRATION.md` §2).
4. **Lua C API compatibility** (I1.3): stack-based adapter over the runtime
   plus the auxiliary library; `CAPI_MATRIX.md` records every function.
5. **Authentic modules** (I1.4): LuaFileSystem 1.9.0 (`146ab45`, MIT) runs
   its own `tests/test.lua` to `Ok!` on the LuaNC runtime, and LPeg 1.1.0
   (`759d3d7`, MIT) passes its own suite (truncated only before the `re`
   module section, which exceeds the compiler register limit).  Sources are
   unmodified; the only adaptations are documented in their provenance.
6. **Direct C interop** (I1.5): declarative AOT binding generator
   (`tools/bindgen.lua`) with a working libm example; no run-time parsing and
   no libffi dependency.
7. **Distribution** (I1.6): native package format and tool
   (`tools/nativepack.lua`) with ABI, toolchain identity, platform,
   dependencies and SHA-256 integrity (`DISTRIBUTION.md`).
8. **Portability/CI** (I1.7): `PORTABILITY.md` and
   `.github/workflows/luanc-interop.yml` (Linux gcc/clang, ASan+UBSan with GC
   stress, aarch64 under QEMU, macOS, Android NDK compile-only, MinGW
   compile-only).
9. **Audit**: `tools/interop_audit.lua` proves no Lua interpreter/LuaJIT/
   bytecode in an interop executable and that the AOT functions are machine
   code.
10. **LÖVE Native** (`LOVE_NATIVE.md`, `ROADMAP.md` §L): pinned research of
    LÖVE 12.0-dev `ad0304f` and Megasource `14937cd`, module/CMake/dependency
    inventory, Lua 5.1 compatibility design, AOT game-loading design, and
    milestones L0-L4 starting from a minimal window game
    (`examples/love_native/main.lua`).  Host embedding (L0) is already
    demonstrated by `tests/host_test.c`.

## Evidence (commands and results)

Run on this machine (Linux x86-64, gcc 14, Lua 5.4.7 host):

- `lua5.4 compiler/interop/tests/run_interop_tests.lua` -> **15 passed, 0
  failed**: SDK example, API self-test, authentic LuaFileSystem suite,
  authentic LPeg suite, host embedding, declarative bindings, GC stress and
  the native package format (including corruption detection).
- LuaFileSystem's own suite prints `LuaFileSystem 1.9.0` ... `Ok!` and exits
  0; also under `-fsanitize=address,undefined` with `LUANC_GCSTRESS=50` and
  `500` (CI job `sanitizers` runs exactly that).
- The complete interop runner under `-fsanitize=address,undefined`
  (`ASAN_OPTIONS=detect_leaks=1`, `UBSAN_OPTIONS=halt_on_error=1`): **15
  passed, 0 failed** - every example, both authentic suites and the host
  embedding are sanitizer-clean.
- `lua5.4 compiler/tests/run_tests.lua` -> **93 passed, 0 failed** (no
  regression in the compiler).
- `lua5.4 compiler/tests/run_differential.lua` -> **24 passed, 0 failed** (no
  regression in the native runtime).
- `lua5.4 compiler/interop/tools/interop_audit.lua` -> **interop audit
  passed**: no Lua library in `ldd`, no undefined Lua symbols, no PUC VM or
  LuaJIT symbols, no bytecode signature, compiled functions in `objdump`,
  correct output from an empty environment.

## Runtime integration status

`INTEGRATION.md` is the contract. The runtime extension is small and
guarded by `LNC_INTEROP`; the default compiler build is unchanged (the two
suites above run without the macro). It has **not** been merged into the
runtime branch: the runtime owner must accept it.

### Open finding (pre-existing, not from this branch)

`LUANC_GCSTRESS=1` with an ASan build of a plain `hello.lua` (no interop)
reports a heap-use-after-free in `lnc_propagate` while marking a closure's
upvalue during `lnc_openlibs`. Reproduce on the base branch:

```
LUANC_CFLAGS="-g -fsanitize=address" lua5.4 compiler/tools/luanc.lua compile compiler/examples/hello.lua -o hello-asan
LUANC_GCSTRESS=1 ./hello-asan
```

Interop validation therefore uses `LUANC_GCSTRESS=50..1000`. This should be
fixed by the runtime owner; it is tracked here so it is not mistaken for an
interop regression.

## Files

Interop (all under `compiler/interop/`): `README.md`, `DESIGN.md`,
`INTEGRATION.md`, `CAPI_MATRIX.md`, `DISTRIBUTION.md`, `PORTABILITY.md`,
`ROADMAP.md`, `LOVE_NATIVE.md`, `HANDOFF.md`, `include/`, `src/`, `tools/`,
`tests/`, `examples/`, `vendor/luafilesystem/`.

Shared files touched (all guarded/inert without an `interop` manifest):

- `compiler/src/luanc/backend/c/runtime/luanc_rt.h` and `luanc_rt.c`
  (`#ifdef LNC_INTEROP` blocks only).
- `compiler/src/luanc/backend/c/emit.lua` (optional include + call).
- `compiler/src/luanc/backend/c/build.lua` (interop objects and flags).
- `compiler/src/luanc/backend/c/init.lua` (route interop to separate
  compilation).
- `compiler/src/luanc/driver.lua` (manifest `interop` table, native modules
  in the require graph, artifact cache key).
- `.github/workflows/luanc-interop.yml` (new).

## Next actions (ordered)

1. Runtime owner reviews `INTEGRATION.md` and runs both suites with and
   without `-DLNC_INTEROP`.
2. Fix the pre-existing GC-stress bug above, then run `LUANC_GCSTRESS=1` in
   CI.
3. Add per-coroutine API state (`lua_newthread`/`lua_resume`/`lua_yield`)
   and `lua_KFunction` continuations - required by LÖVE L4.
4. Grow the matrix with more authentic modules (LuaSocket, a small game library) and record
   each in `CAPI_MATRIX.md`.
5. Shared native modules with ABI + runtime signature checks.
6. LÖVE Native L1: build the authentic engine against the SDK and replace
   the boot path (`LOVE_NATIVE.md` §4-5).
7. Ship the SDK in the compiler distribution (`tools/dist.lua`) once the
   runtime owner accepts the contract.

## Known limitations found by authentic modules

- LPeg's `re.lua` module exceeds the compiler's current register limit
  (`MAX_SLOTS`), so the LPeg suite is truncated before its `re` section;
  every assertion before that point is unmodified and passes.
- LPeg's suite runs in dynamic mode because one assertion compiles a chunk
  at run time; that path needs a native CLI as `LUANC_BIN` (the test runner
  builds one).
- The LPeg run opts out of LeakSanitizer because it spawns that short-lived
  CLI; memory errors are still checked.

## Open questions for the runtime owner

- Accept the three new tags/GC type under `LNC_INTEROP`, or expose a generic
  "foreign GC object" hook instead?
- Should `lua_State` become per-coroutine before LÖVE, or can L1-L3 live
  with one API state per runtime state?
- Should the `FILE*` bridge stay in the SDK (documented) or should io
  handles become real userdata in the runtime?
