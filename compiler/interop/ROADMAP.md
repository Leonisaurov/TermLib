# LuaNC Interop roadmap

Integration note: I5 was migrated onto DYNABI 6 and integrated into
`integration/g10-luanc` at `6aac559` (runtime signature
`e15efcb726b4e995`, header `ce4f032c1d64eb6c`).

Priorities are ordered; the number of rounds never stops the work, but each
phase is only claimed when its evidence exists.

## I1 - Native SDK (this branch, experimental)

Done in this branch:

- Public versioned SDK (`lnc.h`, `lnc_aux.h`) with an opaque state.
- Full/light userdata, metatables, user values, finalizers, GC interaction.
- Stack-based C API adapter over the LuaNC runtime (no second Lua).
- Source-compatibility shims (`lua.h`, `lauxlib.h`, `lualib.h`, `luaconf.h`).
- Authentic LuaFileSystem 1.9.0 and LPeg 1.1.0 running their own test suites
  natively.
- Declarative AOT binding generator (libm example).
- Native package format with manifest, ABI/toolchain identity and SHA-256.
- Independent CI workflow, portability matrix and integration contract.
- One API state per runtime thread (`lua_newthread`/`lua_resume`/`lua_yield`,
  `lua_pushthread`/`lua_tothread`); the main-state resume shape LÖVE's boot
  uses is reproduced exactly.

Status of the I1 open items:

- Continuations: a C function resumes in place after a yield (stackful
  coroutines), so its `lua_KFunction` is never called - a documented
  semantic difference, not a missing call (`CAPI_MATRIX.md`).
- Debug information: part (`luaL_where` empty, `luaL_traceback` without a
  stack); tracked below.
- Shared native modules: the native package format carries ABI and
  runtime-signature identity (`DISTRIBUTION.md`).
- More authentic modules: LuaFileSystem and LPeg run their own suites;
  LuaSocket and friends are I4 work.
- Binary compatibility with PUC `.so` modules: research line L3, still
  out of scope (a precompiled PUC module is not claimed to run).

## I2 - Distribution and ecosystem

- `luanc-native.lock` for LuaMake.
- Cross-toolchain packages (platform/arch in the manifest).
- Package repository layout and signature verification.
- LuaRocks bridge: a rockspec can emit a native package.

## I3 - Performance and hardening

- Reduce the adapter's copies (direct stack windows where safe).
- Differential benchmarks against PUC for the same C module.
- Fuzzing of the C API surface (random stack operations, refs, metatables).
- Sanitizer + GC stress in every CI run.

## L - LÖVE Native (experimental phase)

Goal: run LÖVE games with the authentic engine and AOT-compiled game code,
without a Lua interpreter, LuaJIT, bytecode or dynamically executed source.
Full research and design: `LOVE_NATIVE.md`.

| Phase | Scope | Evidence required |
| --- | --- | --- |
| **L0** | Host embedding: create/close a state from C, open libraries, load a native module | `tests/host_test.c` (done) |
| **L1** | Minimal window game with the authentic engine: window, graphics, input, update loop | done: `examples/love_native` runs under Xvfb/llvmpipe in CI (input driven with xdotool, screenshot and log checked, no interpreter in the binary) |
| **L2** | Images, fonts, audio, filesystem | done: `examples/love_native2` with images, quads, fonts, canvas, shader, camera, audio, physics, mouse, resize and persistence, plus the same game under conventional LÖVE as reference |
| **L3** | Physics, shaders, video, threads | done: physics and shaders in L2; `love.thread` (`examples/love_native3`, three consecutive processes + restart, conventional LÖVE agrees); Theora video decoded and read back (`examples/love_video`, native and reference) |
| **L4** | Full ecosystem and portability | per-coroutine API state, socket/enet/https modules, Windows/macOS/Android game execution |

L1 and L2 are complete and green in CI; the AOT registry is per state, so
engine thread states can run the same compiled game code (L4).  All heavy
builds and graphical tests run in GitHub Actions.

Definition of done for L1 (met): `examples/love_native/main.lua` runs in a
real window, draws the moving ball and FPS text, reacts to Escape, and the CI
screenshot proves the native `love.update`/`love.draw` functions executed -
with `ldd`/`nm`/`strings` evidence that no Lua interpreter, LuaJIT or
bytecode is present.

## I4 - Platform (current mission)

| Phase | Scope | State |
| --- | --- | --- |
| I4.0 | Reconcile with LuaNC, Quality Lab and the integration branch; refresh the records | done: merged LuaNC `c57a815` |
| I4.1 | Interop semantics: AOT registry reusable by many states, state lifecycle, debug information | AOT registry per state done (`run_multistate.lua`); continuations documented |
| I4.2 | LÖVE L3/L4: threads and channels, restart, video, streaming audio, gamepads, advanced canvas/shader, network | L3 verified (3 consecutive processes + restart, conventional LÖVE agrees); Theora video verified (native + reference); streaming audio covered by L2; gamepads need a device |
| I4.3 | Real module ecosystem: LuaSocket, LuaSec, serialization, math, a C++ library with callbacks; LPeg `re` | LPeg complete (`re`), LuaSocket 3.1.0, serpent, lume 262/262, C++ callbacks done; LuaSec remains |
| I4.4 | Real LÖVE projects corpus, conventional vs native | first corpus done and documented (`corpus/README.md`): locas-ants runs, arkanoid compiles, bab-be-u needs LuaJIT ffi |
| I4.5 | Developer experience: project templates, incremental builds, diagnostics, packaging | `love_native_cli` init/check/registry; build/run/package are LuaMake's rules (`LUAMAKE_LOVE.md`) |
| I4.6 | SDK in the LuaNC distribution: headers, libraries, generators, ABI versioning | installable prefix + `VERSION` (SDK/ABI), install/relocate tests 8/8 |
| I4.7 | Game portability: Linux x86-64/ARM64, Windows, macOS, Android | Linux x86-64 verified; the rest compile-only (SIMD-less builds green) |
| I4.8 | Performance: separated loads, repetitions, dispersion | SDK bench (13 cases, median+spread) and LÖVE thread/channel/coroutine bench documented in `BENCHMARKS.md` |

## I5 - Platform for third parties (current mission)

| Phase | Scope | State |
| --- | --- | --- |
| I5.0 | Consolidation and convergence | merged LuaNC `fc7481b` (DYNABI 4); merge findings fixed (upvalue names per unit, one metatable for all numbers); stale docs refreshed |
| I5.1 | Real LuaMake integration | implemented: `init --template love-native`, `build`/`run`/`package` (also through `set_framework("love")`), installed and relocated SDK, incremental behaviour verified; CI confirmation pending |
| I5.2 | Existing LÖVE projects | corpus extended and classified (`corpus/README.md`); locas-ants re-runs green after the lazy pools |
| I5.3 | Interop and ecosystem | FFI strategy documented (`FFI_STRATEGY.md`); LuaSec, real KFunction continuations, shared native modules and LuaRocks remain |
| I5.4 | AOT state performance | lazy constant pools (D-016): thread create+join 684 -> 349 us/op median; multistate 2/2 |
| I5.5 | Multimedia and devices | repeated video playback, a streamed-audio clock and a graphics-resource lifecycle verified; gamepads via SDL's virtual device (a test hook, not hardware); A/V sync needs an output |
| I5.6 | Native game portability | Linux x86-64, Windows x86-64 (distribution verified end to end in CI), Linux ARM64 (native runner: L1-L3, stress, video, joystick, audit) and macOS arm64 (engine build, AOT L1 run and Mach-O audit; input covered on Linux/Windows) verified; the Android APK prototype is next |
| I5.7 | Distribution | portable package: executable, engine library, assets, licenses, `run.sh`; runs outside the development tree |
| I5.8 | Independent validation | campaign requested from Quality Lab on a pinned checkpoint (`QUALITY_CAMPAIGN_REQUEST.md`) |
