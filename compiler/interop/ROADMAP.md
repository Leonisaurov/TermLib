# LuaNC Interop roadmap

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

Open in I1:

- Continuations for `lua_callk`/`lua_pcallk` (they run to completion).
- Debug information (function names, `luaL_where`, `luaL_traceback`).
- Shared native modules with ABI + runtime signature checks.
- More authentic modules (LuaSocket, a small game library).
- Binary compatibility with PUC `.so` modules (research line L3).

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
| **L1** | Minimal window game with the authentic engine: window, graphics, input, update loop | CI build + Xvfb/llvmpipe screenshot and input test - implemented and green locally (`love/ci_love_native.sh`), CI run pending |
| **L2** | Images, fonts, audio, filesystem | done: `examples/love_native2` with images, quads, fonts, canvas, shader, camera, audio, physics, mouse, resize and persistence |
| **L3** | Physics, shaders, video | box2d/shader/theora tests |
| **L4** | Threads and full ecosystem | per-coroutine API state, `love.thread`, socket/enet/https |

L1 is the current target.  `liblove` now configures and builds against the
SDK in CI (Megasource + the patch set in `love/`), the AOT registry
precompiles the thirteen embedded Lua snippets plus the game, and the
engine's boot runs on the same runtime.  What remains is the graphical run:
window, rendering, input, captures.  All heavy builds and graphical tests
run in GitHub Actions.

Definition of done for L1: `examples/love_native/main.lua` runs in a real
window, draws the moving ball and FPS text, reacts to Escape, and the CI
screenshot proves the native `love.update`/`love.draw` functions executed -
with `ldd`/`nm`/`strings` evidence that no Lua interpreter, LuaJIT or
bytecode is present.
